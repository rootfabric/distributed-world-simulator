"""Read-only local monitor for the Signal multiplayer bench."""

import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import threading
import time
import webbrowser
from urllib.parse import urlsplit

from tools.live2.world_probe import LOOPBACK, Monitor, query

ROOT = Path(__file__).resolve().parent
STATIC = ROOT / "tools/live2/dashboard"
FILES = {
    "/": ("index.html", "text/html"),
    "/servers.js": ("servers.js", "text/javascript"),
    "/app.js": ("app.js", "text/javascript"),
    "/style.css": ("style.css", "text/css"),
    "/map.svg": ("map.svg", "image/svg+xml"),
}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        path = urlsplit(self.path).path
        if self.headers.get("Host") not in (
            f"{LOOPBACK}:{self.server.server_port}",
            f"localhost:{self.server.server_port}",
        ):
            return self.send_error(403)
        if path == "/api/worlds":
            content, mime = self.server.latest, "application/json"
        elif path in FILES:
            name, mime = FILES[path]
            try:
                content = (STATIC / name).read_bytes()
            except OSError:
                return self.send_error(404)
        else:
            return self.send_error(404)
        self.send_response(200)
        self.send_header("Content-Type", mime + "; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header(
            "Content-Security-Policy",
            "default-src 'self'; frame-ancestors 'none'; object-src 'none'; base-uri 'none'",
        )
        self.send_header("Content-Length", str(len(content)))
        self.end_headers()
        try:
            self.wfile.write(content)
        except (ConnectionError, TimeoutError):
            pass

    def log_message(self, *args):
        pass


def collect(server, stop):
    monitor = Monitor()
    while not stop.is_set():
        start = time.monotonic()
        try:
            worlds = monitor.update(query(ROOT / "artifacts"), time.monotonic())
            server.latest = json.dumps(
                {"sample": time.time(), "worlds": worlds}, allow_nan=False
            ).encode()
        except (OSError, ValueError, TypeError, KeyError) as exc:
            print("Ошибка опроса", type(exc).__name__, flush=True)
        stop.wait(max(0.05, 0.5 - (time.monotonic() - start)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--open", action="store_true")
    args = parser.parse_args()
    with ThreadingHTTPServer((LOOPBACK, args.port), Handler) as server:
        server.latest = b'{"sample":0,"worlds":[]}'
        stop = threading.Event()
        thread = threading.Thread(target=collect, args=(server, stop), daemon=True)
        thread.start()
        url = f"http://{LOOPBACK}:{server.server_port}/"
        print("DASHBOARD_READY", url, flush=True)
        if args.open:
            webbrowser.open(url)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
        finally:
            stop.set()
            thread.join(timeout=1)
