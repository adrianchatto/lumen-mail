"""Synchronous, serial native-action adapter for the portable Buddha Mail desktop UI."""
import base64
import copy
import os
import re
from urllib.parse import urlparse

try:
    import engine
except ImportError:  # Development from the repository root.
    import sys
    sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "macOS", "src"))
    import engine


class BackendError(Exception):
    """Friendly error safe to show in the UI."""


class Backend:
    def __init__(self, vault, native):
        self.vault = vault
        self.native = native
        self._files = {}
        saved = vault.load() or {}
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
        except engine.ConnectionProblem as error:
            # The shared UI pauses repeated sign-in attempts based on this code.
            return {"connectionFailure": error.code, "phase": error.phase, "message": str(error)}

    def _dispatch(self, p):
        if not isinstance(p, dict) or not isinstance(p.get("action"), str):
            raise BackendError("Invalid request.")
        action = p["action"]
        allowed = {"boot", "save", "connect", "disconnect", "pending", "organizer",
                   "link", "attach", "send", "page", "batch", "read", "star",
                   "open", "file", "move", "accountLink", "tryUsername"}
        if action not in allowed:
            raise BackendError("Unknown request.")
        if action == "boot":
            result = copy.deepcopy(self._saved.get("state") or {})
            result["connected"] = bool(self._password())
            result["usernameMode"] = self._saved.get("usernameMode", "full")
            return result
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
            if not isinstance(address, str) or not re.fullmatch(r"[^@\s]+@(icloud|mac|me)\.com", address, re.I):
                raise BackendError("Enter a valid iCloud Mail address.")
            address = address.lower()
            if self._user() and self._user().lower() != address:
                raise BackendError("Reconnect this profile with the same iCloud account.")
            if not isinstance(password, str) or not re.fullmatch(r"[A-Za-z0-9]{4}(?:-?[A-Za-z0-9]{4}){3}", password):
                raise BackendError("Enter a valid iCloud app-specific password.")
            try:
                page = engine.request({"action": "page", "box": "Inbox", "limit": 50,
                                       "user": address, "password": password})
            except engine.ConnectionProblem:
                raise
            except engine.Problem as exc:
                raise BackendError(str(exc)) from exc
            state = copy.deepcopy(self._saved.get("state") or {})
            state["user"] = address
            state["connected"] = True
            self._persist({"state": state, "password": password})
            return {"user": address, "page": page}
        if action == "disconnect":
            state = copy.deepcopy(self._saved.get("state") or {})
            state["connected"] = False
            self._persist({"state": state})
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
            ids = p.get("ids") or []
            if not isinstance(ids, list) or any(i not in self._files for i in ids):
                raise BackendError("Reattach your files before sending.")
            paths = [self._files[i] for i in ids]
            detail = "From {}\nTo {}\nSubject: {}\nAttachments: {}".format(
                sender, ", ".join(str(p.get(k, "")) for k in ("to", "cc", "bcc") if p.get(k)),
                p.get("subject", ""), len(paths))
            if not self.native.confirm("Send this message?", detail):
                return False
            request = dict(p, fromAddress=sender, paths=paths)
            request.pop("ids", None)
            return self._mail(dict(request, action="send"))
        if action == "file":
            data = self._mail(dict(p, action="file"))
            try:
                blob = base64.b64decode(data["data"], validate=True)
            except Exception as exc:
                raise BackendError("The attachment could not be decoded.") from exc
            return bool(self.native.save_file(data.get("name") or "Attachment", blob))
        return self._mail(p)
