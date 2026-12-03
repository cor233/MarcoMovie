#!/usr/bin/env python3
# Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
"""Serve only the generated subscription, plugin and five short clips to the test LAN."""
import argparse
from functools import partial
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import mimetypes
from pathlib import Path
import re
from urllib.parse import urlsplit


class FixtureHandler(BaseHTTPRequestHandler):
    def __init__(self, *args, directory, **kwargs):
        self.root = Path(directory)
        super().__init__(*args, **kwargs)

    def do_HEAD(self):
        self.serve(send_body=False)

    def do_GET(self):
        self.serve(send_body=True)

    def serve(self, send_body):
        path = urlsplit(self.path).path
        if not re.fullmatch(r"/(config\.json|fixture\.jar|episode-[1-5]\.mp4)", path):
            self.send_error(404)
            return
        file = self.root / path[1:]
        if not file.is_file():
            self.send_error(404)
            return
        length = file.stat().st_size
        start, end = 0, length - 1
        requested = self.headers.get("Range")
        if requested:
            bounds = re.fullmatch(r"bytes=(\d*)-(\d*)", requested.strip())
            if bounds and any(bounds.groups()):
                first, last = bounds.groups()
                start = int(first) if first else max(0, length - int(last))
                end = min(int(last), end) if first and last else end
            else:
                start = length
            if start > end:
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{length}")
                self.end_headers()
                return
        self.send_response(206 if requested else 200)
        self.send_header("Content-Type", mimetypes.guess_type(file.name)[0] or "application/octet-stream")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(end - start + 1))
        if requested:
            self.send_header("Content-Range", f"bytes {start}-{end}/{length}")
        self.end_headers()
        if send_body:
            with file.open("rb") as source:
                source.seek(start)
                self.wfile.write(source.read(end - start + 1))


def server(address, port, directory):
    return ThreadingHTTPServer((address, port), partial(FixtureHandler, directory=directory))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--directory", required=True, type=Path)
    parser.add_argument("--bind", required=True)
    parser.add_argument("--port", type=int, default=18459)
    args = parser.parse_args()
    with server(args.bind, args.port, args.directory) as httpd:
        httpd.serve_forever()
