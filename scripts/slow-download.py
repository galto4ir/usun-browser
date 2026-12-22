#!/usr/bin/env python3
"""A local server for the download-cancel smoke scenario: slow-download.py PORT

/page.html   a page to start the downloads from
/slow*.bin   40 MB, sent at about 400 KB/s: still running when it is cancelled
/short.bin   2 MB at 1 MB/s: finishes, on the second try: its first tab closes
/broken.bin  promises 40 MB and hangs up after 400 KB: fails
"""
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CHUNK = b"\0" * 40_000


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/page.html":
            body = b"<!doctype html><title>Usun Slow Download</title>"
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if not path.endswith(".bin"):
            self.send_error(404)
            return
        total, pause = (2_000_000, 0.04) if path == "/short.bin" else (40_000_000, 0.1)
        self.send_response(200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Length", str(total))
        self.end_headers()
        limit = 400_000 if path == "/broken.bin" else total
        sent = 0
        try:
            while sent < limit:
                self.wfile.write(CHUNK)
                sent += len(CHUNK)
                time.sleep(pause)
        except (BrokenPipeError, ConnectionResetError):
            pass  # cancelled
        self.close_connection = True


ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
