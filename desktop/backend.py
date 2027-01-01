"""Synchronous, serial native-action adapter for the portable Buddha Mail desktop UI."""
import base64
import copy
import imaplib
import ipaddress
import json
import os
import re
import socket
import sys
import urllib.error
import urllib.request
from urllib.parse import urlparse
from documents import DocumentError, MAX_SEND, PinnedFiles, display_name, preview_type, read_local

try:
    import engine
except ImportError:  # Development from the repository root.
    sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "macOS", "src"))
    import engine


class BackendError(Exception):
    """Friendly error safe to show in the UI."""


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def _remote_image(address):
    """Fetch one public HTTPS image without cookies, redirects, or unbounded data."""
    if not isinstance(address, str) or len(address.encode("utf-8")) > 6000:
        return ""
    try:
        parsed = urlparse(address)
        host = parsed.hostname or ""
        if (parsed.scheme.lower() != "https" or parsed.username or parsed.password or
                (parsed.port not in (None, 443)) or not host or host.endswith(".") or
                host.lower() == "localhost" or host.lower().endswith((".local", ".localhost", ".internal", ".lan", ".home.arpa"))):
            return ""
        if ":" in host:
            return ""
        # Reject private, loopback, link-local, reserved and mixed public/private DNS answers.
        answers = socket.getaddrinfo(host, 443, type=socket.SOCK_STREAM)
        if not answers or any(not ipaddress.ip_address(answer[4][0]).is_global for answer in answers):
            return ""
        request = urllib.request.Request(address, headers={"Accept": "image/png,image/jpeg,image/gif,image/webp"})
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), _NoRedirect())
        with opener.open(request, timeout=8) as response:
            if response.status != 200:
                return ""
            mime = response.headers.get("Content-Type", "").split(";", 1)[0].strip().lower()
            if mime not in {"image/png", "image/jpeg", "image/gif", "image/webp"}:
                return ""
            length = response.headers.get("Content-Length")
            if length and int(length) > 768 * 1024:
                return ""
            data = response.read(768 * 1024 + 1)
            if len(data) > 768 * 1024:
                return ""
        valid = ((mime == "image/png" and data.startswith(b"\x89PNG\r\n\x1a\n")) or
                 (mime == "image/jpeg" and data.startswith(b"\xff\xd8\xff")) or
                 (mime == "image/gif" and data.startswith((b"GIF87a", b"GIF89a"))) or
                 (mime == "image/webp" and data.startswith(b"RIFF") and data[8:12] == b"WEBP"))
        return "data:" + mime + ";base64," + base64.b64encode(data).decode("ascii") if valid else ""
    except (ValueError, OSError, urllib.error.URLError, urllib.error.HTTPError):
        return ""


class Backend:
    def __init__(self, vault, native, *, sender_only=False):
        self.vault = vault
        self.native = native
        self._files = {}
        self._attached_pins = {}
        self.sender_only = sender_only
        saved = (vault.load(read_only=True) if sender_only else vault.load()) or {}
        self._saved = saved if isinstance(saved, dict) else {}

    def _user(self):
        state = self._saved.get("state") or {}
        return state.get("user") or ""

    def _password(self):
        return self._saved.get("password") or ""

    def _mail(self, payload, mode=None):
        if not self._user() or not self._password():
            raise BackendError("Connect to iCloud Mail to continue.")
        request = dict(payload)
        request.update(user=self._user(), password=self._password(),
                       imapUsernameMode=mode or self._saved.get("usernameMode", "full"))
        try:
            result = engine.request(request)
        except engine.SenderSyncProblem as exc:
            return {"senderSyncFailure":exc.stage}
        except engine.ConnectionProblem:
            raise
        except engine.Problem as exc:
            raise BackendError(str(exc)) from exc
        return result

    def _persist(self, snapshot):
        self.vault.save(snapshot)
        self._saved = snapshot

    def handle(self, p):
        try:
            return self._dispatch(p)
        except DocumentError as error:
            raise BackendError(str(error)) from error
        except engine.ConnectionProblem as error:
            # The shared UI pauses repeated sign-in attempts based on this code.
            return {"connectionFailure": error.code, "phase": error.phase, "message": str(error)}

    def _review_matches(self, state):
        # 1.4.0 reviews had no owner field and belong to this profile's primary login.
        review = state.get("domainReview")
        return (isinstance(review, dict) and state.get("user", "") == self._user()
                and review.get("account", self._user()) == self._user())

    def _sync_domains(self, payload):
        # Authenticate only with the profile. Do not forward aliases, mail, local
        # paths or credentials supplied by the WebView to the account's journal.
        if not self._user() or payload.get("account") != self._user():
            raise BackendError("Sender decisions belong to a different account. Reopen Buddha Mail.")
        records = payload.get("records")
        fields = {"host", "decision", "ms", "id"}
        if not isinstance(records, list) or any(not isinstance(r, dict) or set(r) != fields for r in records):
            raise BackendError("Unable to sync these sender decisions.")
        try:
            return self._mail({"action": "domainSync", "records": records})
        except (imaplib.IMAP4.error, OSError) as error:
            raise engine.imap_problem(error, "mailbox") from None

    def _pins(self):
        return PinnedFiles(self.vault, self._saved, self._persist)

    def _show_file(self, operation, name, data):
        if operation == "preview":
            return bool(self.native.preview_file(name, preview_type(name, data), data))
        if operation == "save":
            return bool(self.native.save_file(name, data))
        raise BackendError("Unknown file operation.")

    def _pinned_request(self, p):
        pins = self._pins()
        op = p.get("op")
        if op == "list":
            return pins.files
        if op == "pick":
            if not pins.owner:
                raise BackendError("Connect an iCloud account before pinning files.")
            paths = self.native.pick_files(pin=True) or []
            return pins.add((read_local(path) for path in paths), "local")
        item = pins.lookup(p.get("id"))
        if op == "unpin":
            return pins.unpin(item)
        if op == "attach":
            if item["size"] > MAX_SEND:
                raise BackendError("Attachments must total 14 MB or less.")
            token = os.urandom(16).hex()
            self._attached_pins[token] = item["id"]
            return {"id": token, "name": item["name"]}
        return self._show_file(op, item["name"], pins.data(item))

    def _dispatch(self, p):
        if not isinstance(p, dict) or not isinstance(p.get("action"), str):
            raise BackendError("Invalid request.")
        action = p["action"]
        if self.sender_only and action != "domainSync":
            raise BackendError("Only sender sync is available.")
        allowed = {"boot", "save", "connect", "disconnect", "pending", "organizer",
                   "zenPreferences", "link", "attach", "send", "page", "batch", "read", "star",
                   "open", "file", "move", "accountLink", "tryUsername", "pinnedFiles", "domainSync", "mailImages"}
        if action not in allowed:
            raise BackendError("Unknown request.")
        if action == "boot":
            result = copy.deepcopy(self._saved.get("state") or {})
            if not self._user() or not self._review_matches(result):
                result.pop("domainReview", None)
            result["connected"] = bool(self._password())
            result["usernameMode"] = self._saved.get("usernameMode", "full")
            return result
        if action == "domainSync":
            return self._sync_domains(p)
        if action == "mailImages":
            urls = p.get("urls")
            if not isinstance(urls, list) or len(urls) > 40:
                raise BackendError("Remote images could not be loaded.")
            return [_remote_image(url) for url in urls]
        if action == "accountLink":
            url = "https://account.apple.com/" if p.get("apple") is True else "https://www.icloud.com/mail/"
            return bool(self.native.open_url(url))
        if action == "tryUsername":
            mode = p.get("mode")
            if mode not in ("full", "short"):
                raise BackendError("Invalid username format.")
            page = self._mail({"action": "page", "box": "Inbox", "limit": 50}, mode)
            self._persist(dict(self._saved, usernameMode=mode))
            return dict(page, usernameMode=mode)
        if action == "save":
            state = p.get("state")
            if not isinstance(state, dict):
                raise BackendError("Unable to save.")
            if "domainReview" in state and not self._review_matches(state):
                raise BackendError("Could not save sender decisions for a different account.")
            state = copy.deepcopy(state)
            state["user"] = self._user()
            state.pop("password", None)
            state.pop("connected", None)
            aliases = state.get("aliases") or []
            if not isinstance(aliases,list) or len(aliases)>20 or any(not isinstance(v,str) or len(v)>254 or
                not re.fullmatch(r"[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,63}",v) for v in aliases):
                raise BackendError("Check your sending addresses in Settings.")
            self._persist(dict(self._saved, state=state))
            return True
        if action == "connect":
            address, password = p.get("address"), p.get("password")
            mode = p.get("usernameMode", self._saved.get("usernameMode", "full"))
            if mode not in ("full", "short"):
                raise BackendError("Choose a valid iCloud username format.")
            if not isinstance(address, str) or not re.fullmatch(r"[^@\s]+@(icloud|mac|me)\.com", address, re.I):
                raise BackendError("Enter a valid iCloud Mail address.")
            address = address.lower()
            if self._user() and self._user().lower() != address:
                raise BackendError("Reconnect this profile with the same iCloud account.")
            if not isinstance(password, str) or not re.fullmatch(r"[A-Za-z0-9]{4}(?:-?[A-Za-z0-9]{4}){3}", password):
                raise BackendError("Enter a valid iCloud app-specific password.")
            try:
                page = engine.request({"action": "page", "box": "Inbox", "limit": 50,
                                       "user": address, "password": password, "imapUsernameMode": mode})
            except engine.ConnectionProblem:
                raise
            except engine.Problem as exc:
                raise BackendError(str(exc)) from exc
            state = copy.deepcopy(self._saved.get("state") or {})
            if not self._user() or not self._review_matches(state):
                state.pop("domainReview", None)
            state["user"] = address
            state["connected"] = True
            self._persist(dict(self._saved, state=state, password=password, usernameMode=mode))
            return {"user": address, "page": page, "usernameMode": mode}
        if action == "disconnect":
            state = copy.deepcopy(self._saved.get("state") or {})
            state["connected"] = False
            snapshot = dict(self._saved, state=state)
            snapshot.pop("password", None)
            self._persist(snapshot)
            return True
        if action == "pending":
            return True
        if action == "organizer":
            raise BackendError("Apple organizer integration requires macOS.")
        if action == "link":
            url = p.get("url", "")
            parsed = urlparse(url)
            if parsed.scheme.lower() not in ("https", "http") or not parsed.hostname or parsed.username or parsed.password:
                raise BackendError("Unsafe link blocked.")
            if not self.native.confirm("Open link?", url[:250]):
                return False
            return bool(self.native.open_url(url))
        if action == "pinnedFiles":
            return self._pinned_request(p)
        if action == "attach":
            picked = self.native.pick_files() or []
            result = []
            for path in picked:
                if not isinstance(path, str) or not os.path.isfile(path):
                    continue
                file_id = os.urandom(16).hex()
                self._files[file_id] = path
                result.append({"name": os.path.basename(path), "id": file_id})
            return result
        if action == "send":
            state = self._saved.get("state") or {}
            chosen = p.get("fromAddress", self._user())
            approved = [self._user()] + list(state.get("aliases") or [])
            sender = next((a for a in approved if isinstance(a, str) and a.casefold() == str(chosen).casefold()), None)
            if sender is None:
                raise BackendError("Choose a sending address from Settings.")
            ids = p.get("ids", [])
            if not isinstance(ids, list) or not all(isinstance(i, str) for i in ids):
                raise BackendError("Reattach your files before sending.")
            paths, attached, total = [], [], 0
            pins = self._pins()
            for token in ids:
                if token in self._files:
                    paths.append(self._files[token])
                elif token in self._attached_pins:
                    item = pins.lookup(self._attached_pins[token])
                    total += item["size"]
                    if total > MAX_SEND:
                        raise BackendError("Attachments must total 14 MB or less.")
                    attached.append({"name": item["name"], "data": base64.b64encode(pins.data(item)).decode("ascii")})
                else:
                    raise BackendError("Reattach your files before sending.")
            # Only native picker and pin tokens authorize files. The shared composer handles
            # forgotten-attachment warnings before this call, without a second send prompt.
            request = dict(p, fromAddress=sender, paths=paths, pinnedAttachments=attached)
            request.pop("ids", None)
            return self._mail(request)
        if action == "file":
            mode = p.get("mode", "save")
            if mode not in ("preview", "save", "pin"):
                raise BackendError("Unknown file operation.")
            data = self._mail(dict(p, action="file"))
            try:
                blob = base64.b64decode(data["data"], validate=True)
            except (KeyError, TypeError, ValueError) as exc:
                raise BackendError("The attachment could not be decoded.") from exc
            name = display_name(data.get("name"))
            if mode == "pin":
                return self._pins().add([(name, blob)], "mail")
            return self._show_file(mode, name, blob)
        return self._mail(p)


def sender_request(vault, request):
    """Check the persisted active login for each request, without saving local data."""
    if not isinstance(request, dict) or request.get("action") != "domainSync":
        return {"senderSyncFailure": "server"}
    try:
        client = Backend(vault, None, sender_only=True)
    except Exception:
        return {"senderSyncFailure": "open"}
    if not client._user() or not client._password() or request.get("account") != client._user():
        return {"senderSyncFailure": "auth"}
    try:
        result = client.handle(request)
    except Exception:
        return {"senderSyncFailure": "server"}
    code = result.get("connectionFailure") if isinstance(result, dict) else None
    if code:
        stage = {
            "auth-rejected": "auth",
            "password-expired": "auth",
            "imap-throttled": "throttled",
            "imap-connect-failed": "network",
            "imap-session-lost": "network",
        }.get(code, "server")
        return {"senderSyncFailure": stage}
    return result


if __name__ == "__main__" and sys.argv[1:] == ["--sender-sync"]:
    from vault import Vault
    try:
        result = sender_request(Vault(), json.loads(sys.stdin.readline()))
    except Exception:
        result = {"senderSyncFailure": "server"}
    print(json.dumps({"result": result}, ensure_ascii=True), flush=True)
