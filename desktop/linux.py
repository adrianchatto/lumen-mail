#!/usr/bin/python3
"""GTK/WebKit shell for Buddha Mail."""
import json
import os
import sys
import threading
from concurrent.futures import ThreadPoolExecutor
from backend import Backend
from vault import Vault, TestVault
import urllib.parse
from pathlib import Path

import gi
gi.require_version('Gtk', '3.0')
gi.require_version('WebKit2', '4.1')
from gi.repository import GLib, Gtk, WebKit2

HERE = Path(__file__).resolve().parent


class Native:
    def __init__(self, window):
        self.window = window

    def on_main(self, callback):
        if threading.current_thread() is threading.main_thread():
            return callback()
        done = threading.Event()
        result = []
        def invoke():
            try:
                result.append(callback())
            except Exception as error:
                result.append(error)
            finally:
                done.set()
            return False
        GLib.idle_add(invoke)
        done.wait()
        if isinstance(result[0], Exception):
            raise result[0]
        return result[0]

    def confirm(self, title, detail):
        return self.on_main(lambda: self._confirm(title, detail))

    def _confirm(self, title, detail):
        dialog = Gtk.MessageDialog(transient_for=self.window, modal=True, message_type=Gtk.MessageType.WARNING, buttons=Gtk.ButtonsType.NONE, text=title)
        dialog.format_secondary_text(detail)
        dialog.add_button('Cancel', Gtk.ResponseType.CANCEL)
        dialog.add_button('Continue', Gtk.ResponseType.ACCEPT)
        result = dialog.run() == Gtk.ResponseType.ACCEPT
        dialog.destroy()
        return result

    def open_url(self, url):
        from gi.repository import Gio
        parsed = urllib.parse.urlparse(url)
        if parsed.scheme not in ('https', 'http', 'mailto'):
            return False
        try:
            Gio.AppInfo.launch_default_for_uri(url, None)
            return True
        except Exception:
            return False

    def save_file(self, filename, data):
        return self.on_main(lambda: self._save_file(filename, data))

    def _save_file(self, filename, data):
        dialog = Gtk.FileChooserDialog(title='Save attachment', transient_for=self.window, action=Gtk.FileChooserAction.SAVE)
        dialog.add_buttons('Cancel', Gtk.ResponseType.CANCEL, 'Save', Gtk.ResponseType.ACCEPT)
        dialog.set_do_overwrite_confirmation(True)
        dialog.set_current_name(os.path.basename(filename) or 'attachment')
        ok = dialog.run() == Gtk.ResponseType.ACCEPT
        path = dialog.get_filename() if ok else None
        dialog.destroy()
        if not path:
            return False
        with open(path, 'wb') as output:
            output.write(data)
        return True

    def pick_files(self):
        return self.on_main(self._pick_files)

    def _pick_files(self):
        dialog = Gtk.FileChooserDialog(title='Attach files', transient_for=self.window, action=Gtk.FileChooserAction.OPEN)
        dialog.set_select_multiple(True)
        dialog.add_buttons('Cancel', Gtk.ResponseType.CANCEL, 'Open', Gtk.ResponseType.ACCEPT)
        paths = dialog.get_filenames() if dialog.run() == Gtk.ResponseType.ACCEPT else []
        dialog.destroy()
        return paths


class App:
    def __init__(self):
        self.window = Gtk.Window(title='Buddha Mail')
        self.window.set_default_size(1200, 820)
        self.window.set_size_request(760, 520)
        self.view = WebKit2.WebView.new_with_context(WebKit2.WebContext.new_ephemeral())
        self.window.set_icon_from_file(str(HERE / 'icon.png'))
        self.worker = ThreadPoolExecutor(max_workers=1)
        self.client = None
        self.check = '--check-setup' in sys.argv
        self.checked = False
        self.writes = 0
        self.window.add(self.view)
        self.window.connect('delete-event', self.close_guard)
        self.native = Native(self.window)
        self.pending = False
        self.context = self.view.get_context()

        self.manager = self.view.get_user_content_manager()
        self.manager.register_script_message_handler('lumen')
        self.manager.connect('script-message-received::lumen', self.receive)
        self.view.connect('decide-policy', self.navigation)
        self.view.load_uri((HERE / 'ui' / 'index.html').as_uri())

    def close_guard(self, *_):
        if self.pending or self.writes:
            self.view.run_javascript("window.flushMoves?.();toast('Finishing changes. Close again once saved.')",None,None,None)
            return True
        return False

    def navigation(self, _view, decision, kind):
        if kind == WebKit2.PolicyDecisionType.NEW_WINDOW_ACTION:
            decision.ignore()
            return True
        if kind == WebKit2.PolicyDecisionType.NAVIGATION_ACTION:
            action = decision.get_navigation_action()
            request = action.get_request()
            uri = request.get_uri()
            if uri != (HERE / 'ui' / 'index.html').as_uri():
                decision.ignore()
                return True
        return False

    def receive(self, _manager, message):
        raw = message.get_js_value().to_string()
        try:
            envelope = json.loads(raw)
            request_id, request = envelope['id'], envelope['request']
        except Exception:
            return
        if self.view.get_uri() != (HERE / 'ui' / 'index.html').as_uri():
            return
        action = request['action']
        if action == 'checkReady':
            if self.check:
                self.checked = True
                Gtk.main_quit()
            return
        if action == 'pending':
            self.pending = bool(request.get('active'))
        writing = action in ('tryUsername','batch','connect','disconnect','save','send','move','read','star')
        if writing:
            self.writes += 1

        def work():
            try:
                if self.client is None:
                    self.client = Backend(TestVault() if self.check else Vault(), self.native)
                if self.check and action != 'boot':
                    raise RuntimeError('Setup checks only read empty data.')
                reply = {'id': request_id, 'result': self.client.handle(request)}
            except Exception as error:
                reply = {'id': request_id, 'error': str(error)}
            GLib.idle_add(complete, json.dumps(reply, ensure_ascii=True))

        def complete(data):
            if writing:
                self.writes -= 1
            script = 'window.lumenReply(' + data + ')'
            self.view.run_javascript(script, None, None, None)
            return False

        self.worker.submit(work)


def main():
    import fcntl
    runtime = Path(os.environ.get('XDG_RUNTIME_DIR', str(Path.home()/'.cache')))
    runtime.mkdir(exist_ok=True, parents=True)
    # The previous client uses the same profile. Preserve the cross-version lock.
    lock = (runtime / ('lumen-setup.lock' if '--check-setup' in sys.argv else 'lumen-mail.lock')).open('a')
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        print('Buddha Mail is already open.')
        return 1
    GLib.set_application_name('Buddha Mail')
    GLib.set_prgname('buddha-mail')
    app = App()
    app.window.connect('destroy', Gtk.main_quit)
    app.window.show_all()
    if app.check:
        GLib.timeout_add_seconds(25, Gtk.main_quit)
    Gtk.main()
    if app.check:
        if not app.checked:
            print('Buddha Mail setup timed out.')
            return 1
        print('Linux launcher, WebKit and the empty mailbox passed.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
