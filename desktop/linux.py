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
from gi.repository import Gio, GLib, Gtk, WebKit2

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
            focus = self.window.get_focus()
            try:
                result.append(callback())
            except Exception as error:
                result.append(error)
            finally:
                if focus is not None and focus.get_mapped():
                    focus.grab_focus()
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

    def _save_file(self, filename, data, parent=None):
        dialog = Gtk.FileChooserDialog(title='Save attachment', transient_for=parent or self.window,
                                       modal=True, action=Gtk.FileChooserAction.SAVE)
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

    def preview_file(self, filename, mime, data):
        return self.on_main(lambda: self._preview_file(filename, mime, data))

    def _preview_file(self, filename, mime, data):
        # Render in a modal window without navigation, HTML, external handlers or disk files.
        dialog = Gtk.Dialog(title='Preview — ' + filename, transient_for=self.window,
                            modal=True, destroy_with_parent=True)
        try:
            dialog.set_default_size(min(900, self.window.get_allocated_width()),
                                    min(780, self.window.get_allocated_height()))
            dialog.add_button('Close', Gtk.ResponseType.CLOSE)
            box = dialog.get_content_area()
            scroll = Gtk.ScrolledWindow()
            scroll.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC)
            if mime == 'application/pdf':
                self._pdf(box, scroll, data)
            elif mime in ('image/png', 'image/jpeg'):
                from gi.repository import GdkPixbuf
                loader = GdkPixbuf.PixbufLoader.new_with_mime_type(mime)
                def fit_image(decoder, width, height):
                    factor = min(1.0, 850 / max(1, width), 680 / max(1, height))
                    decoder.set_size(max(1, int(width * factor)), max(1, int(height * factor)))
                loader.connect('size-prepared', fit_image)
                loader.write(data)
                loader.close()
                pixbuf = loader.get_pixbuf()
                if not pixbuf:
                    raise RuntimeError('This image could not be decoded.')
                scroll.add(Gtk.Image.new_from_pixbuf(pixbuf.apply_embedded_orientation()))
            elif mime == 'text/plain':
                view = Gtk.TextView(editable=False, cursor_visible=False, wrap_mode=Gtk.WrapMode.WORD_CHAR)
                view.set_left_margin(16)
                view.set_right_margin(16)
                view.get_buffer().set_text(data.decode('utf-8-sig'))
                scroll.add(view)
            else:
                raise RuntimeError('Unsupported preview format.')
            box.pack_start(scroll, True, True, 0)
            dialog.show_all()
            dialog.run()
            return True
        except (GLib.Error, RuntimeError) as error:
            if mime != 'application/pdf':
                raise RuntimeError('Unable to preview this file. Try Save As instead.') from error
            detail = str(error) if isinstance(error, RuntimeError) else 'This PDF could not be opened in the preview.'
        finally:
            dialog.destroy()
        return self._pdf_fallback(filename, data, detail)

    def _pdf_fallback(self, filename, data, detail):
        dialog = Gtk.MessageDialog(transient_for=self.window, modal=True, destroy_with_parent=True,
                                   message_type=Gtk.MessageType.INFO, buttons=Gtk.ButtonsType.NONE,
                                   text='PDF preview unavailable')
        dialog.format_secondary_text(detail)
        dialog.add_button('Close', Gtk.ResponseType.CLOSE)
        dialog.add_button('Save As…', Gtk.ResponseType.ACCEPT)
        dialog.set_default_response(Gtk.ResponseType.CLOSE)
        try:
            while dialog.run() == Gtk.ResponseType.ACCEPT:
                if self._save_file(filename, data, dialog):
                    return True
            return False
        finally:
            dialog.destroy()

    @staticmethod
    def _pdf(box, scroll, data):
        try:
            gi.require_version('Poppler', '0.18')
            gi.require_foreign('cairo')
            from gi.repository import Poppler
        except (ImportError, ValueError) as error:
            raise RuntimeError('Install gir1.2-poppler-0.18 and python3-gi-cairo to preview PDFs. You can save this attachment now.') from error
        document = Poppler.Document.new_from_bytes(GLib.Bytes.new(data), None)
        count = document.get_n_pages()
        if count < 1:
            raise RuntimeError('This PDF has no pages to display.')
        controls = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        controls.set_border_width(8)
        page_number = Gtk.SpinButton.new_with_range(1, count, 1)
        page_number.set_numeric(True)
        previous, following = Gtk.Button(label='Previous'), Gtk.Button(label='Next')
        smaller, larger = Gtk.Button(label='Zoom out'), Gtk.Button(label='Zoom in')
        for widget in (previous, page_number, Gtk.Label(label='of ' + str(count)), following, smaller, larger):
            controls.pack_start(widget, False, False, 0)
        box.pack_start(controls, False, False, 0)
        canvas = Gtk.DrawingArea()
        scroll.add(canvas)
        zoom = 1.0
        page = None
        scale = 1.0

        def display(*_):
            nonlocal page, scale
            number = page_number.get_value_as_int()
            page = document.get_page(number - 1)
            width, height = page.get_size()
            if not 0 < width < 100000 or not 0 < height < 100000:
                raise RuntimeError('Invalid PDF page size.')
            scale = min(zoom * 760 / width, 6000 / max(width, height))
            canvas.set_size_request(max(1, int(width * scale)), max(1, int(height * scale)))
            previous.set_sensitive(number > 1)
            following.set_sensitive(number < count)
            smaller.set_sensitive(zoom > .5)
            larger.set_sensitive(zoom < 3)
            scroll.get_vadjustment().set_value(0)
            canvas.queue_draw()

        def magnify(factor):
            nonlocal zoom
            zoom = min(3, max(.5, zoom * factor))
            display()

        def draw(widget, cr):
            cr.set_source_rgb(1, 1, 1)
            cr.paint()
            cr.translate(max(0, (widget.get_allocated_width() - page.get_size()[0] * scale) / 2), 0)
            cr.scale(scale, scale)
            page.render(cr)
            return True

        previous.connect('clicked', lambda _: page_number.set_value(page_number.get_value() - 1))
        following.connect('clicked', lambda _: page_number.set_value(page_number.get_value() + 1))
        smaller.connect('clicked', lambda _: magnify(.8))
        larger.connect('clicked', lambda _: magnify(1.25))
        page_number.connect('value-changed', display)
        canvas.connect('draw', draw)
        display()

    def pick_files(self, pin=False):
        return self.on_main(lambda: self._pick_files(pin))

    def _pick_files(self, pin):
        dialog = Gtk.FileChooserDialog(title='Pin files' if pin else 'Attach files', transient_for=self.window,
                                       modal=True, action=Gtk.FileChooserAction.OPEN)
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
        self.sender_worker = None
        self.auth_changes = 0
        self.closed = False
        self.client = None
        self.check = '--check-setup' in sys.argv
        self.checked = False
        self.writes = 0
        self.window.add(self.view)
        self.window.connect('delete-event', self.close_guard)
        self.window.connect('destroy', self.stop_workers)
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

    def stop_sender(self):
        worker, self.sender_worker = self.sender_worker, None
        if worker is not None:
            worker.force_exit()

    def stop_workers(self, *_):
        self.closed = True
        self.stop_sender()
        self.worker.shutdown(wait=False, cancel_futures=True)

    def send_reply(self, reply):
        if not self.closed and self.view.get_uri() == (HERE / 'ui' / 'index.html').as_uri():
            data = json.dumps(reply, ensure_ascii=True)
            self.view.run_javascript('window.lumenReply(' + data + ')', None, None, None)

    def receive_sender(self, request_id, request):
        failure = {'id': request_id, 'result': {'senderSyncFailure': 'network'}}
        if self.check or self.auth_changes or self.sender_worker is not None:
            self.send_reply(failure)
            return
        try:
            flags = Gio.SubprocessFlags.STDIN_PIPE | Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_SILENCE
            worker = Gio.Subprocess.new([sys.executable, '-B', '-X', 'utf8', str(HERE / 'backend.py'), '--sender-sync'], flags)
            self.sender_worker = worker
        except GLib.Error:
            self.send_reply(failure)
            return

        def complete(_process, operation, *_):
            reply = failure
            try:
                _, data, _ = worker.communicate_utf8_finish(operation)
                if self.sender_worker is worker and worker.get_successful():
                    reply = {'id': request_id, 'result': json.loads(data)['result']}
            except (GLib.Error, KeyError, TypeError, ValueError):
                pass
            finally:
                if self.sender_worker is worker:
                    self.sender_worker = None
            self.send_reply(reply)

        worker.communicate_utf8_async(json.dumps(request, ensure_ascii=True) + '\n', None, complete)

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
        if action == 'domainSync':
            self.receive_sender(request_id, request)
            return
        auth_change = action in ('connect', 'disconnect', 'tryUsername')
        if auth_change:
            self.auth_changes += 1
            self.stop_sender()
        if action == 'pending':
            self.pending = bool(request.get('active'))
        writing = action in ('file','pinnedFiles','tryUsername','batch','connect','disconnect','save','send','move','read','star')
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
            GLib.idle_add(complete, reply)

        def complete(reply):
            if writing:
                self.writes -= 1
            if auth_change:
                self.auth_changes -= 1
            self.send_reply(reply)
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
