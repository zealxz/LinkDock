#!/usr/bin/env python3
"""Local HTTP bridge for Android SDK Manager on networks that block dl.google.com."""

from __future__ import annotations

import argparse
import http.server
import pathlib
import shutil
import sys
import urllib.error
import urllib.parse
import urllib.request


MIRROR_BASE = "https://mirrors.cloud.tencent.com/AndroidSDK/"


class MirrorHandler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_HEAD(self) -> None:
        self._proxy(send_body=False)

    def do_GET(self) -> None:
        self._proxy(send_body=True)

    def _proxy(self, send_body: bool) -> None:
        parsed = urllib.parse.urlsplit(self.path)
        relative_path = urllib.parse.unquote(parsed.path).lstrip("/")
        if not relative_path or ".." in pathlib.PurePosixPath(relative_path).parts:
            self.send_error(http.HTTPStatus.BAD_REQUEST)
            return

        remote_url = urllib.parse.urljoin(MIRROR_BASE, relative_path)
        if parsed.query:
            remote_url = f"{remote_url}?{parsed.query}"

        request = urllib.request.Request(
            remote_url,
            method="GET" if send_body else "HEAD",
            headers={"User-Agent": "RemotePhoneLink-AndroidSDKBootstrap/1.0"},
        )
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                self.send_response(response.status)
                for header in ("Content-Length", "Content-Type", "Last-Modified", "ETag"):
                    value = response.headers.get(header)
                    if value:
                        self.send_header(header, value)
                self.send_header("Connection", "close")
                self.end_headers()
                if send_body:
                    shutil.copyfileobj(response, self.wfile, length=256 * 1024)
        except urllib.error.HTTPError as error:
            self.send_error(error.code, error.reason)
        except (urllib.error.URLError, TimeoutError, ConnectionError) as error:
            self.send_error(http.HTTPStatus.BAD_GATEWAY, str(error))

    def log_message(self, message_format: str, *arguments: object) -> None:
        print(
            f"sdk-mirror {self.address_string()} {message_format % arguments}",
            file=sys.stderr,
            flush=True,
        )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=0)
    parser.add_argument("--port-file", type=pathlib.Path, required=True)
    arguments = parser.parse_args()

    server = http.server.ThreadingHTTPServer(("127.0.0.1", arguments.port), MirrorHandler)
    arguments.port_file.write_text(str(server.server_port), encoding="ascii")
    server.serve_forever()


if __name__ == "__main__":
    main()
