#!/usr/bin/env python3
import argparse
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import re
import time
from urllib.parse import parse_qs, urlparse


def safe_name(value: str) -> str:
    value = value.strip() or "upload.log"
    return re.sub(r"[^A-Za-z0-9._-]+", "_", value)[:120]


class KitHandler(SimpleHTTPRequestHandler):
    def __init__(self, *args, directory: str, **kwargs) -> None:
        self.root = Path(directory)
        super().__init__(*args, directory=directory, **kwargs)

    def do_POST(self) -> None:
        parsed = urlparse(self.path)
        if parsed.path != "/upload":
            self.send_error(404, "Only /upload accepts POST")
            return

        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            self.send_error(400, "Invalid Content-Length")
            return

        query = parse_qs(parsed.query)
        name = safe_name(query.get("name", ["upload.log"])[0])
        client = safe_name(self.client_address[0].replace(":", "_"))
        timestamp = time.strftime("%Y%m%d-%H%M%S")

        upload_dir = self.root / "uploads"
        upload_dir.mkdir(exist_ok=True)
        target = upload_dir / f"{timestamp}-{client}-{name}"
        target.write_bytes(self.rfile.read(length))

        body = f"uploaded {target.name}\n".encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--directory", required=True)
    parser.add_argument("--bind", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8123)
    args = parser.parse_args()

    directory = str(Path(args.directory).resolve())
    handler = partial(KitHandler, directory=directory)
    server = ThreadingHTTPServer((args.bind, args.port), handler)
    print(f"Serving {directory} on http://{args.bind}:{args.port}/")
    print("Uploads will be written under uploads/")
    server.serve_forever()


if __name__ == "__main__":
    main()
