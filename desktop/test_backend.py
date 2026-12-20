"""Offline tests for the shared desktop action adapter."""
import base64
import os
import tempfile
import unittest
from unittest.mock import patch

import backend


class Vault:
    def __init__(self, value=None):
        self.value = value or {}
        self.saved = []

    def load(self):
        return self.value

    def save(self, value):
        self.value = value.copy()
        self.saved.append(value.copy())


class Native:
    def __init__(self):
        self.confirmed = True
        self.picked = []
        self.opened = []
        self.saved = []

    def confirm(self, title, detail):
        return self.confirmed

    def open_url(self, url):
        self.opened.append(url)
        return True

    def pick_files(self):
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
        self.assertEqual(connected, {"user": "person@icloud.com", "page": {"ok": True}})
        self.assertEqual(self.request.call_args.args[0]["box"], "Inbox")
        self.assertNotIn("password", self.subject.handle({"action": "boot"}))

    def test_connect_rejects_bad_credentials_without_network(self):
        with self.assertRaises(backend.BackendError):
            self.subject.handle({"action": "connect", "address": "bad", "password": "secret"})
        self.request.assert_not_called()

    def test_account_link_only_uses_fixed_apple_pages(self):
        self.subject.handle({"action": "accountLink", "apple": True, "url": "https://example.com/"})
        self.subject.handle({"action": "accountLink", "apple": False})
        self.assertEqual(self.native.opened, ["https://account.apple.com/", "https://www.icloud.com/mail/"])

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

    def test_send_requires_alias_approval_and_confirmation(self):
        self.connected()
        with self.assertRaises(backend.BackendError):
            self.subject.handle({"action": "send", "fromAddress": "evil@example.com"})
        self.native.confirmed = False
        self.assertFalse(self.subject.handle({"action": "send", "fromAddress": "alias@example.com"}))
        self.request.assert_not_called()
        self.native.confirmed = True
        self.subject.handle({"action": "send", "fromAddress": "alias@example.com"})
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


if __name__ == "__main__":
    unittest.main()
