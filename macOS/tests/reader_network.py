"""Run the WebKit reader's network controls against a local image server."""
import base64
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import subprocess
import threading

PNG = base64.b64decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGN4mm4EAAOzAX84CMP0AAAAAElFTkSuQmCC'
)
requests = []


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        requests.append(self.path)
        if self.path == '/positive':
            kind, body = 'text/html', b'<!doctype html><img src="/positive.png">'
        else:
            kind, body = 'image/png', PNG
        self.send_response(200)
        self.send_header('Content-Type', kind)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


if __name__ == '__main__':
    root = Path(__file__).resolve().parents[1]
    with ThreadingHTTPServer(('127.0.0.1', 0), Handler) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        origin = f'http://127.0.0.1:{server.server_port}'
        env = {**os.environ, 'LUMEN_QA_CANARY': origin + '/blocked.png',
               'LUMEN_QA_POSITIVE': origin + '/positive'}
        completed = subprocess.run(['./build.sh', '--test', '--formatted-only'], cwd=root, env=env)
    if '/blocked.png' in requests:
        raise SystemExit('Negative control failed: restricted reader reached the image server.')
    if '/positive.png' not in requests:
        raise SystemExit('Positive control failed: unrestricted WebKit did not reach the image server.')
    completed.check_returncode()
    print('Loopback controls verified: unrestricted image requested, restricted image never requested.')
