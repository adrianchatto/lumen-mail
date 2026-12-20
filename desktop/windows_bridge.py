"""Private stdin/stdout message channel to the native Windows host."""
import base64
import json
import sys
from backend import Backend
from vault import Vault, TestVault


def write(value):
    print(json.dumps(value, ensure_ascii=True, separators=(',', ':')), flush=True)


def native(op, **kwargs):
    write({'native': op, **kwargs})
    answer = json.loads(sys.stdin.readline())
    if 'error' in answer:
        raise RuntimeError(answer['error'])
    return answer['value']


class Windows:
    def confirm(self, title, detail):
        return native('confirm', title=title, detail=detail)

    def open_url(self, url):
        return native('link', url=url)

    def pick_files(self, pin=False):
        return native('pick', pin=pin)

    def preview_file(self, filename, mime, data):
        return native('preview', filename=filename, mime=mime, data=base64.b64encode(data).decode('ascii'))

    def save_file(self, filename, data):
        return native('save', filename=filename, data=base64.b64encode(data).decode('ascii'))


def main():
    check = '--check-setup' in sys.argv
    app = None
    for line in sys.stdin:
        try:
            if app is None:
                app = Backend(TestVault() if check else Vault(), Windows())
            message = json.loads(line)
            if check and message['action'] != 'boot':
                raise RuntimeError('Setup checks only read empty data.')
            write({'result': app.handle(message)})
        except Exception as exc:
            write({'error': str(exc)})


if __name__ == '__main__':
    main()
