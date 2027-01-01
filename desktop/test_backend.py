"""Offline tests for the shared desktop action adapter."""
import base64
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from vault import Vault as RealVault
from documents import DocumentError, display_name, preview_type
from unittest.mock import patch

import backend


class Vault:
    def __init__(self, value=None):
        self.value = value or {}
        self.saved = []
        self.blobs = {}

    def write_pin(self, account, ident, data):
        self.blobs[(account, ident)] = data

    def read_pin(self, account, ident):
        return self.blobs[(account, ident)]

    def remove_pin(self, account, ident):
        del self.blobs[(account, ident)]

    def load(self, *, read_only=False):
        return self.value

    def save(self, value):
        self.value = value.copy()
        self.saved.append(value.copy())


class Native:
    def __init__(self):
        self.confirmed = True
        self.picked = []
        self.opened = []
        self.previews = []
        self.confirmations = []
        self.saved = []

    def confirm(self, title, detail):
        self.confirmations.append(title)
        return self.confirmed

    def open_url(self, url):
        self.opened.append(url)
        return True

    def preview_file(self, name, mime, data):
        self.previews.append((name, mime, data))
        return True

    def pick_files(self, pin=False):
        return self.picked

    def save_file(self, name, data):
        self.saved.append((name, data))
        return True


class BackendTests(unittest.TestCase):
    def setUp(self):
        self.vault, self.native = Vault(), Native()
        self.subject = backend.Backend(self.vault, self.native)
        self.engine = patch.object(backend.engine, "request", return_value={"ok": True})
        self.request = self.engine.start()
        self.addCleanup(self.engine.stop)

    def connected(self):
        self.vault.value = {"state": {"user": "person@icloud.com", "aliases": ["alias@example.com"]},
                            "password": "abcd-efgh-ijkl-mnop"}
        self.subject = backend.Backend(self.vault, self.native)

    def test_connect_saves_credentials_but_boot_hides_password(self):
        connected = self.subject.handle({"action": "connect", "address": "person@icloud.com",
                                         "password": "abcd-efgh-ijkl-mnop"})
        self.assertEqual(connected, {"user": "person@icloud.com", "page": {"ok": True}, "usernameMode": "full"})
        self.assertEqual(self.request.call_args.args[0]["box"], "Inbox")
        self.assertNotIn("password", self.subject.handle({"action": "boot"}))

    def test_connect_rejects_bad_credentials_without_network(self):
        with self.assertRaises(backend.BackendError):
            self.subject.handle({"action": "connect", "address": "bad", "password": "secret"})
        self.request.assert_not_called()

    def test_connect_preserves_username_mode_and_password_until_retry_succeeds(self):
        self.connected()
        self.subject.handle({"action": "tryUsername", "mode": "short"})
        self.vault.saved.clear()
        connect = {"action": "connect", "address": "person@icloud.com", "password": "qrst-uvwx-yzab-cdef"}
        self.request.side_effect = backend.engine.ConnectionProblem("auth-rejected", "login")
        rejected = self.subject.handle(dict(connect, usernameMode="full"))
        self.assertEqual(rejected["connectionFailure"], "auth-rejected")
        self.assertEqual(self.vault.saved, [])
        self.assertEqual(self.vault.value["password"], "abcd-efgh-ijkl-mnop")
        self.request.side_effect = None
        result = self.subject.handle(connect)
        self.assertEqual(self.request.call_args.args[0]["imapUsernameMode"], "short")
        self.assertEqual(result["usernameMode"], "short")
        self.assertEqual(self.vault.value["password"], connect["password"])
        with self.assertRaises(backend.BackendError):
            self.subject.handle(dict(connect, usernameMode="unknown"))
        self.assertEqual(self.subject.handle({"action": "boot"})["usernameMode"], "short")

    def test_account_link_only_uses_fixed_apple_pages(self):
        self.subject.handle({"action": "accountLink", "apple": True, "url": "https://example.com/"})
        self.subject.handle({"action": "accountLink", "apple": False})
        self.assertEqual(self.native.opened, ["https://account.apple.com/", "https://www.icloud.com/mail/"])

    def test_remote_images_accept_safe_public_image_and_reject_private_dns(self):
        png = b"\x89PNG\r\n\x1a\n" + b"image"

        class Response:
            status = 200
            headers = {"Content-Type": "image/png", "Content-Length": str(len(png))}
            def __enter__(self): return self
            def __exit__(self, *args): pass
            def read(self, limit): return png

        class Opener:
            def open(self, request, timeout):
                self.request = request
                self.timeout = timeout
                return Response()

        opener = Opener()
        with patch.object(backend.socket, "getaddrinfo", return_value=[(None, None, None, None, ("93.184.216.34", 443))]), \
             patch.object(backend.urllib.request, "build_opener", return_value=opener):
            result = backend._remote_image("https://cdn.example.org/pixel.png")
        self.assertEqual(result, "data:image/png;base64," + base64.b64encode(png).decode())
        self.assertEqual(opener.timeout, 8)
        with patch.object(backend.socket, "getaddrinfo", return_value=[(None, None, None, None, ("192.168.1.2", 443))]), \
             patch.object(backend.urllib.request, "build_opener") as build:
            self.assertEqual(backend._remote_image("https://cdn.example.org/pixel.png"), "")
            build.assert_not_called()

    def test_remote_images_reject_non_image_and_redirects(self):
        class Response:
            status = 200
            headers = {"Content-Type": "text/html"}
            def __enter__(self): return self
            def __exit__(self, *args): pass
            def read(self, limit): return b"<html>"

        class Opener:
            def open(self, request, timeout): return Response()

        with patch.object(backend.socket, "getaddrinfo", return_value=[(None, None, None, None, ("93.184.216.34", 443))]), \
             patch.object(backend.urllib.request, "build_opener", return_value=Opener()):
            self.assertEqual(backend._remote_image("https://cdn.example.org/pixel.png"), "")
        self.assertEqual(backend._remote_image("http://cdn.example.org/pixel.png"), "")

    def test_connection_failure_does_not_replace_profile(self):
        self.connected()
        self.request.side_effect = backend.engine.ConnectionProblem("auth-rejected", "login")
        response = self.subject.handle({"action": "tryUsername", "mode": "short"})
        self.assertEqual(response["connectionFailure"], "auth-rejected")
        self.assertEqual(response["phase"], "login")
        self.assertEqual(self.vault.saved, [])
        self.assertNotIn("password", response)

    def test_username_preference_follows_successful_page_only(self):
        self.connected()
        self.request.return_value = {"rows": []}
        page = self.subject.handle({"action": "tryUsername", "mode": "short"})
        self.assertEqual(page["usernameMode"], "short")
        self.assertEqual(self.request.call_args.args[0]["imapUsernameMode"], "short")
        self.assertEqual(self.subject.handle({"action": "boot"})["usernameMode"], "short")
        self.subject.handle({"action": "page", "box": "Inbox", "imapUsernameMode": "full"})
        self.assertEqual(self.request.call_args.args[0]["imapUsernameMode"], "short")
        with self.assertRaises(backend.BackendError):
            self.subject.handle({"action": "tryUsername", "mode": "unknown"})

    def test_mail_dispatch_adds_credentials_and_never_returns_password(self):
        self.connected()
        self.request.return_value = {"rows": []}
        self.subject.handle({"action": "page", "box": "Inbox"})
        sent = self.request.call_args.args[0]
        self.assertEqual(sent["password"], "abcd-efgh-ijkl-mnop")

    def test_domain_sync_uses_only_primary_login_and_review_records(self):
        self.connected()
        self.vault.value["usernameMode"] = "short"
        self.subject = backend.Backend(self.vault, self.native)
        record = {"host": "studio.test", "decision": "allowed", "ms": 1, "id": "0" * 32}
        request = {"action": "domainSync", "account": "person@icloud.com", "records": [record]}
        for account in (None, "other@icloud.com", "alias@example.com", "person"):
            with self.assertRaises(backend.BackendError):
                self.subject.handle(dict(request, account=account))
        for records in (None, "bad", [dict(record, password="not a record")], [{}]):
            with self.assertRaises(backend.BackendError):
                self.subject.handle(dict(request, records=records))
        self.request.assert_not_called()
        self.request.return_value = {"records": [record]}
        result = self.subject.handle(dict(request, user="other@icloud.com", password="forged",
                                          imapUsernameMode="full", rows=[{"body": "sample mail"}]))
        self.assertEqual(result, {"records": [record]})
        self.request.assert_called_once_with({"action": "domainSync", "user": "person@icloud.com",
                                             "password": self.vault.value["password"],
                                             "imapUsernameMode": "short", "records": [record]})
        self.subject.handle({"action": "disconnect"})
        self.request.reset_mock()
        with self.assertRaises(backend.BackendError):
            self.subject.handle(request)
        self.request.assert_not_called()

    def test_domain_cache_preserves_legacy_approvals_and_rejects_foreign_owner(self):
        self.connected()
        state = self.vault.value["state"]
        # Existing profiles had no account field on the review itself.
        state["domainReview"] = {"decisions": {"studio.test": "allowed", "next.test": "pending"}}
        self.subject = backend.Backend(self.vault, self.native)
        self.assertEqual(self.subject.handle({"action": "boot"})["domainReview"], state["domainReview"])
        foreign = dict(state["domainReview"], account="other@icloud.com")
        for invalid in (dict(state, user="other@icloud.com"), dict(state, domainReview=foreign)):
            with self.assertRaises(backend.BackendError):
                self.subject.handle({"action": "save", "state": invalid})
        self.assertEqual(self.vault.saved, [])
        self.vault.value["state"]["domainReview"] = foreign
        self.subject = backend.Backend(self.vault, self.native)
        self.assertNotIn("domainReview", self.subject.handle({"action": "boot"}))
        self.request.assert_not_called()

    def test_offline_domain_decision_survives_restart_and_reconnect(self):
        self.connected()
        account = "person@icloud.com"
        record = {"host": "studio.test", "decision": "pending", "ms": 1800000000000, "id": "a" * 32}
        review = {"account": account, "decisions": {"studio.test": "pending"}, "records": {"studio.test": record}}
        self.subject.handle({"action": "save", "state": {"user": account, "domainReview": review}})
        sync = {"action": "domainSync", "account": account, "records": [record]}
        self.request.side_effect = backend.engine.ConnectionProblem("imap-unavailable", "connect")
        self.assertEqual(self.subject.handle(sync)["connectionFailure"], "imap-unavailable")
        self.subject = backend.Backend(self.vault, self.native)
        self.assertEqual(self.subject.handle({"action": "boot"})["domainReview"], review)
        self.subject.handle({"action": "disconnect"})
        self.request.side_effect = None
        self.request.return_value = {"rows": []}
        credentials = {"action": "connect", "address": account, "password": "aaaa-bbbb-cccc-dddd"}
        with self.assertRaises(backend.BackendError):
            self.subject.handle(dict(credentials, address="other@icloud.com"))
        self.subject.handle(credentials)
        self.assertEqual(self.subject.handle({"action": "boot"})["domainReview"], review)
        self.request.return_value = {"records": [record]}
        self.assertEqual(self.subject.handle(sync), {"records": [record]})
        self.assertEqual(self.request.call_args.args[0]["password"], credentials["password"])

    def test_send_requires_approved_sender_without_generic_confirmation(self):
        self.connected()
        with self.assertRaises(backend.BackendError):
            self.subject.handle({"action": "send", "fromAddress": "evil@example.com"})
        self.native.confirmed = False
        self.assertTrue(self.subject.handle({"action": "send", "fromAddress": "alias@example.com",
                                             "pinnedAttachments": [{"name": "forged", "data": "YQ=="}]})["ok"])
        self.assertEqual(self.native.confirmations, [])
        self.assertEqual(self.request.call_args.args[0]["pinnedAttachments"], [])
        self.assertEqual(self.request.call_args.args[0]["fromAddress"], "alias@example.com")

    def test_send_resolves_ids_and_ignores_paths(self):
        self.connected()
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "note.txt")
            with open(path, "w", encoding="utf8") as f:
                f.write("test")
            self.native.picked = [path]
            attached = self.subject.handle({"action": "attach"})
            self.subject.handle({"action": "send", "fromAddress": "person@icloud.com",
                                 "ids": [attached[0]["id"]], "paths": ["/bad/path"]})
            self.assertEqual(self.request.call_args.args[0]["paths"], [path])
            with self.assertRaises(backend.BackendError):
                self.subject.handle({"action": "send", "ids": ["forged-id"], "paths": [path]})

    def test_file_decodes_and_saves(self):
        self.connected()
        self.request.return_value = {"name": "a.txt", "data": base64.b64encode(b"abc").decode()}
        self.assertTrue(self.subject.handle({"action": "file", "box": "Inbox", "uid": 1, "valid": "2"}))
        self.assertEqual(self.native.saved, [("a.txt", b"abc")])

    def pin(self, op, ident=None):
        return self.subject.handle({"action": "pinnedFiles", "op": op, "id": ident})

    def test_mail_pin_preview_reattach_offline_save_and_unpin(self):
        self.connected()
        pdf = b"%PDF-1.4\n1 0 obj\nendobj\n%%EOF\n"
        self.request.return_value = {"name": "../invoice.pdf", "data": base64.b64encode(pdf).decode()}
        ref = {"action": "file", "box": "Inbox", "uid": 5, "valid": "7", "index": 0}
        self.assertTrue(self.subject.handle(dict(ref, mode="preview")))
        self.assertEqual(self.native.previews, [("invoice.pdf", "application/pdf", pdf)])
        item, = self.subject.handle(dict(ref, mode="pin"))
        self.assertEqual(set(item), {"id", "name", "size", "source"})
        self.assertEqual(item["source"], "mail")
        self.assertNotIn("filePins", self.subject.handle({"action": "boot"}))
        self.subject.handle({"action": "save", "state": {"filePins": [], "user": "other@icloud.com"}})
        self.subject = backend.Backend(self.vault, self.native)
        pin = item["id"]
        self.assertEqual(self.pin("list"), [item])
        with self.assertRaises(backend.BackendError):
            self.subject.handle({"action": "send", "ids": [pin]})
        token = self.pin("attach", pin)
        self.assertNotEqual(pin, token["id"])
        self.request.return_value = {"ok": True}
        self.subject.handle({"action": "send", "ids": [token["id"]], "to": "demo@example.test"})
        outgoing = self.request.call_args.args[0]
        self.assertEqual(outgoing["paths"], [])
        message, _ = backend.engine.compose("person@icloud.com", outgoing)
        self.assertEqual(next(message.iter_attachments()).get_payload(decode=True), pdf)
        self.assertEqual(self.native.confirmations, [])
        self.subject.handle({"action": "disconnect"})
        self.request.reset_mock()
        self.pin("preview", pin)
        self.assertTrue(self.pin("save", pin))
        self.assertEqual(self.native.saved, [("invoice.pdf", pdf)])
        self.request.assert_not_called()
        self.assertEqual(self.pin("unpin", pin), [])
        self.assertEqual(self.vault.blobs, {})
        with self.assertRaises(backend.BackendError):
            self.subject.handle({"action": "send", "ids": [token["id"]]})

    def test_local_pins_snapshot_no_path_and_isolate_accounts(self):
        self.assertEqual(self.pin("list"), [])
        with self.assertRaises(backend.BackendError):
            self.pin("pick")
        self.connected()
        with tempfile.TemporaryDirectory() as folder:
            name = Path(folder) / "draft.txt"
            name.write_bytes(b"original")
            self.native.picked = [str(name)]
            item, = self.pin("pick")
            name.write_bytes(b"changed")
            self.assertNotIn(folder, str(self.vault.value))
        self.assertTrue(self.pin("preview", item["id"]))
        self.assertEqual(self.native.previews, [("draft.txt", "text/plain", b"original")])
        self.vault.value["state"]["user"] = "different@icloud.com"
        self.assertEqual(self.pin("list"), [])
        with self.assertRaises(backend.BackendError):
            self.pin("save", item["id"])

    def test_reject_unsafe_preview_and_malformed_payloads(self):
        self.connected()
        for name, data in (("bad.exe", b"MZ..."), ("bad.html", b"<script>"), ("bad.pdf", b"#! /bin/sh"),
                           ("bad.svg", b"<svg/>"), ("bad.jpg", b"not an image"), ("bad.txt", b"a\x00b")):
            self.request.return_value = {"name": name, "data": base64.b64encode(data).decode()}
            with self.assertRaises(backend.BackendError):
                self.subject.handle({"action": "file", "mode": "preview"})
        self.assertFalse(self.native.previews)
        self.assertFalse(self.native.opened)
        self.assertEqual(display_name(r"C:\folder\CON.txt"), "_CON.txt")
        self.assertEqual(display_name("../nested/file.pdf"), "file.pdf")
        with self.assertRaises(DocumentError):
            preview_type("malformed.pdf", b"%PDF-1.7")

    def test_pin_failure_rolls_back_previous_files(self):
        self.connected()
        with tempfile.TemporaryDirectory() as folder, patch("documents.MAX_TOTAL", 5):
            file = Path(folder) / "a.md"
            file.write_bytes(b"four")
            self.native.picked = [str(file), str(file)]
            with self.assertRaises(backend.BackendError):
                self.pin("pick")
            self.assertEqual(self.vault.blobs, {})
            self.assertEqual(self.pin("list"), [])
            self.native.picked = [str(file)]
            with patch.object(self.vault, "save", side_effect=OSError("full")):
                with self.assertRaises(OSError):
                    self.pin("pick")
            self.assertEqual(self.vault.blobs, {})
            self.assertEqual(self.pin("list"), [])

    def test_pin_limits_and_unpin_failure_keep_existing_pins(self):
        self.connected()
        self.request.return_value = {"name": "brief.md", "data": base64.b64encode(b"Brief").decode()}
        mail_pin = {"action": "file", "mode": "pin"}
        item, = self.subject.handle(mail_pin)
        with patch("documents.MAX_COUNT", 1), self.assertRaises(backend.BackendError):
            self.subject.handle(mail_pin)
        with patch("documents.MAX_FILE", 4), self.assertRaises(backend.BackendError):
            self.subject.handle(mail_pin)
        with patch("backend.MAX_SEND", 4), self.assertRaises(backend.BackendError):
            self.pin("attach", item["id"])
        token = self.pin("attach", item["id"])["id"]
        with patch("backend.MAX_SEND", 9), self.assertRaises(backend.BackendError):
            self.subject.handle({"action": "send", "ids": [token, token]})
        with patch.object(self.vault, "remove_pin", side_effect=OSError("locked")), self.assertRaises(OSError):
            self.pin("unpin", item["id"])
        self.assertEqual(self.pin("list"), [item])
        self.assertTrue(self.pin("preview", item["id"]))

    def test_previews_require_matching_type_and_reasonable_dimensions(self):
        import struct
        png = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a78kAAAAASUVORK5CYII=")
        self.assertEqual(preview_type("IMAGE.PNG", png), "image/png")
        self.assertEqual(preview_type("list.csv", b"a,b"), "text/plain")
        for name, data in (("image.jpeg", png), ("image.png", png[:16] + struct.pack(">II", 60000, 60000) + png[24:]),
                           ("report.txt", b"x" * (2 * 1024 * 1024 + 1))):
            with self.assertRaises(DocumentError):
                preview_type(name, data)

    def test_sealed_disk_pin_confidentiality_and_binding(self):
        import sys
        vault = RealVault()
        if sys.platform != "win32":
            try:
                from cryptography.fernet import Fernet
            except ImportError:
                self.skipTest("Fernet unavailable in this Python environment")
            vault.fernet = Fernet(Fernet.generate_key())
        with tempfile.TemporaryDirectory() as folder:
            vault.file = Path(folder) / "test.sealed"
            owner, pin, other = "a@example.test", "a" * 32, "b" * 32
            data = b"Private pin content"
            vault.write_pin(owner, pin, data)
            path, _ = vault._pin_location(owner, pin)
            self.assertNotIn(data, path.read_bytes())
            self.assertEqual(vault.read_pin(owner, pin), data)
            different, _ = vault._pin_location(owner, other)
            different.write_bytes(path.read_bytes())
            with self.assertRaises(RuntimeError):
                vault.read_pin(owner, other)
            with self.assertRaises(RuntimeError):
                vault.read_pin("b@example.test", pin)
            with self.assertRaises(RuntimeError):
                vault.remove_pin(owner, "../unsafe")
            vault.remove_pin(owner, pin)
            self.assertFalse(path.exists())

    def test_links_are_safe_and_confirmed(self):
        self.native.confirmed = False
        self.assertFalse(self.subject.handle({"action": "link", "url": "https://example.com"}))
        self.assertEqual(self.native.opened, [])
        self.native.confirmed = True
        self.assertTrue(self.subject.handle({"action": "link", "url": "https://example.com"}))
        with self.assertRaises(backend.BackendError):
            self.subject.handle({"action": "link", "url": "javascript:alert(1)"})

    def test_disconnect_and_unsupported_actions(self):
        self.connected()
        self.assertTrue(self.subject.handle({"action": "disconnect"}))
        self.assertNotIn("password", self.vault.value)
        with self.assertRaises(backend.BackendError):
            self.subject.handle({"action": "organizer"})
        with self.assertRaises(backend.BackendError):
            self.subject.handle({"action": "exec"})


class SenderOnlyWorkerTests(unittest.TestCase):
    account = "sample@icloud.com"
    request = {"action": "domainSync", "account": account, "records": []}

    def test_dedicated_worker_checks_the_current_vault_without_writing(self):
        initial = {"state": {"user": self.account}, "password": "fixture-password"}
        vault = Vault(initial)
        with patch.object(vault, "load", wraps=vault.load) as load, \
                patch.object(backend.engine, "request", return_value={"records": []}) as call:
            self.assertEqual(backend.sender_request(vault, dict(self.request, password="forged")), {"records": []})
            self.assertEqual(call.call_args.args[0]["password"], initial["password"])
            self.assertEqual(call.call_args.args[0]["user"], self.account)
            load.assert_called_once_with(read_only=True)
            call.reset_mock()
            for invalid in (dict(self.request, account="other@icloud.com"), {"action": "save"}):
                self.assertIn("senderSyncFailure", backend.sender_request(vault, invalid))
            self.assertEqual(backend.sender_request(vault, {"action": "disconnect"}), {"senderSyncFailure": "server"})
            self.assertEqual(vault.saved, [])
            call.assert_not_called()

    def test_dedicated_worker_does_not_reuse_disconnected_or_old_credentials(self):
        vault = Vault({"state": {"user": self.account}, "password": "prior-password"})
        mail = backend.Backend(vault, Native())
        with patch.object(backend.engine, "request", return_value={"records": []}) as call:
            self.assertEqual(backend.sender_request(vault, self.request), {"records": []})
            self.assertTrue(mail.handle({"action": "disconnect"}))
            call.reset_mock()
            self.assertEqual(backend.sender_request(vault, self.request), {"senderSyncFailure": "auth"})
            call.assert_not_called()
            mail.handle({"action": "connect", "address": self.account, "password": "ffff-aaaa-cccc-eeee"})
            mail.handle({"action": "tryUsername", "mode": "short"})
            total_writes = len(vault.saved)
            self.assertEqual(backend.sender_request(vault, self.request), {"records": []})
            self.assertEqual(call.call_args.args[0]["password"], "ffff-aaaa-cccc-eeee")
            self.assertEqual(call.call_args.args[0]["imapUsernameMode"], "short")
            self.assertEqual(len(vault.saved), total_writes)

    def test_worker_process_rejects_other_actions_and_missing_profile(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = dict(os.environ, XDG_DATA_HOME=tmp, LOCALAPPDATA=tmp)
            script = Path(__file__).with_name("backend.py")
            command = [sys.executable, "-B", str(script), "--sender-sync"]
            for request, stage in (({"action": "boot"}, "server"), (self.request, "auth")):
                process = subprocess.run(command, input=json.dumps(request) + "\n", text=True,
                                         capture_output=True, check=True, timeout=10, env=env)
                self.assertEqual(json.loads(process.stdout), {"result": {"senderSyncFailure": stage}})
                self.assertEqual(process.stderr, "")
            self.assertEqual(list(Path(tmp).iterdir()), [])

    def test_sender_worker_reports_a_sanitized_login_error(self):
        vault = Vault({"state": {"user": self.account}, "password": "fixture-password"})
        with patch.object(backend.engine, "request",
                          side_effect=backend.engine.ConnectionProblem("auth-rejected", "login")):
            self.assertEqual(backend.sender_request(vault, self.request), {"senderSyncFailure": "auth"})


class ArchiveSearchTests(unittest.TestCase):
    def test_portable_page_searches_icloud_archive_without_changing_mail(self):
        class Mailbox:
            def list(_):
                return "OK", [br'(\Archive) "/" "Cloud Archive"']

            def select(_, name, readonly):
                self.assertEqual(name, '"Cloud Archive"')
                self.assertTrue(readonly)
                return "OK", [b"700"]

            def response(_, name):
                self.assertEqual(name, "UIDVALIDITY")
                return name, [b"85"]

            def uid(_, operation, *args):
                if operation == "SEARCH":
                    self.assertEqual(args, (None, "UNDELETED", "TEXT", '"Invoice"'))
                    return "OK", [b"12"]
                self.assertEqual(operation, "FETCH")
                self.assertEqual(args, ("12", "(UID FLAGS RFC822.SIZE BODY.PEEK[]<0.65536>)"))
                raw = b"From: Billing <billing@example.com>\r\nSubject: December payment\r\n\r\nInvoice 8 was paid."
                flags = rb"1 (UID 12 FLAGS (\Seen) RFC822.SIZE " + str(len(raw)).encode() + b")"
                return "OK", [(flags, raw)]

            def logout(_):
                pass

        vault = Vault({"state": {"user": "person@icloud.com", "rows": []}, "password": "fixture"})
        client = backend.Backend(vault, Native())
        with patch.object(backend.engine, "login", return_value=Mailbox()):
            page = client.handle({"action": "page", "box": "Archive", "query": "Invoice", "limit": 50})

        self.assertEqual(page["matched"], 1)
        self.assertEqual(page["valid"], "85")
        self.assertEqual([(row["box"], row["uid"], row["subject"], row["read"]) for row in page["rows"]],
                         [("Archive", 12, "December payment", True)])
        self.assertEqual(vault.saved, [])


class DomainSyncTests(unittest.TestCase):
    def test_portable_clients_exchange_decisions_without_touching_inbox(self):
        # Only the IMAP server is simulated. Exercise both adapters' shared
        # request, serialization, merge, offline cache and reconnect paths.
        account = "person@icloud.com"
        journal = []
        offline = False

        class Mailbox:
            def select(_, name, readonly):
                self.assertEqual(name, '"Buddha Mail Decisions"')
                self.assertIsInstance(readonly,bool)
                if offline:
                    raise OSError("synthetic link failure")
                return "OK", [str(len(journal)).encode()]

            def uid(_, op, *args):
                if op == "SEARCH":
                    self.assertEqual(args, (None, "ALL"))
                    return "OK", [b" ".join(str(i + 1).encode() for i in range(len(journal)))]
                self.assertEqual(op, "FETCH")
                self.assertIn("BODY.PEEK", args[1])
                return "OK", [((uid + r" (UID " + uid + r" FLAGS (\Draft \Seen)").encode(), journal[int(uid)-1])
                              for uid in args[0].split(",")]

            def append(_, name, flags, date, raw):
                self.assertEqual(name, '"Buddha Mail Decisions"')
                self.assertIn(r"\Draft", flags)
                journal.append(raw)
                return "OK", [b"saved"]

            def logout(_):
                pass

        def device(owner):
            return Vault({"state": {"user": owner}, "password": "abcd-efgh-ijkl-mnop"})

        def exchange(vault, *records):
            client = backend.Backend(vault, Native())
            return client.handle({"action": "domainSync", "account": vault.value["state"]["user"],
                                  "records": list(records)})

        windows, linux = device(account), device(account)
        approved = dict(host="studio.test", decision="allowed", ms=1, id="0" * 32)
        declined = dict(approved, decision="declined", ms=1700000000000, id="1" * 32)
        again = dict(declined, decision="pending", ms=1700000000010, id="2" * 32)
        with patch.object(backend.engine, "login", return_value=Mailbox()):
            exchange(windows, approved)
            self.assertEqual(exchange(linux)["records"], [approved])
            exchange(linux, declined)
            self.assertEqual(exchange(windows, approved)["records"], [declined])
            offline = True
            client = backend.Backend(windows, Native())
            review = {"account": account, "records": {"studio.test": again}, "decisions": {"studio.test": "pending"}}
            client.handle({"action": "save", "state": {"user": account, "domainReview": review}})
            self.assertEqual(exchange(windows, again)["connectionFailure"], "imap-session-lost")
            self.assertEqual(len(journal), 2)
            offline = False
            restored = backend.Backend(windows, Native()).handle({"action": "boot"})
            exchange(windows, *restored["domainReview"]["records"].values())
            self.assertEqual(exchange(linux, declined)["records"], [again])
            # Even a copied journal is ignored by a different account.
            self.assertEqual(exchange(device("other@icloud.com"))["records"], [])
            self.assertEqual(len(journal), 3)


if __name__ == "__main__":
    unittest.main()
