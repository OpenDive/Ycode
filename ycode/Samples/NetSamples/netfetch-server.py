#!/usr/bin/env python3
# NetFetch's local test server (docs/beta7/b7-netinspect.md). Original Ycode code.
#
# usage: python3 -I netfetch-server.py <http port> [<https port> <cert.pem> <key.pem>]
# Serves on 127.0.0.1 only:
#   GET  /todos.json   a JSON list            POST /echo   the request body back, as JSON
#   GET  /logo.png     a 96x96 PNG drawn here GET  /raw    plain text (for the socket client)
#   GET  /secure.json  JSON (on the HTTPS port)
# Make a self-signed pair for the HTTPS port with
#   openssl req -x509 -newkey rsa:2048 -nodes -days 7 -subj /CN=127.0.0.1 \
#       -addext subjectAltName=IP:127.0.0.1 -keyout key.pem -out cert.pem
# and give the app its fingerprint (NETFETCH_PIN):
#   openssl x509 -in cert.pem -outform der | sha256sum
import http.server
import json
import ssl
import struct
import sys
import threading
import zlib


def png(size=96):
    rows = b""
    for y in range(size):
        row = b"\x00"
        for x in range(size):
            inside = (x - size / 2) ** 2 + (y - size / 2) ** 2 < (size / 2.4) ** 2
            row += bytes((40, 120, 240)) if inside else bytes((245, 245, 247))
        rows += row

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


LOGO = png()
TODOS = [{"id": i, "title": t, "done": i % 2 == 0} for i, t in enumerate(["Write the spec", "Build the hook", "Capture", "Mock", "Ship"], 1)]


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def send(self, status, body, kind):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("X-Served-By", "netfetch-server")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/todos.json":
            self.send(200, json.dumps(TODOS, indent=1).encode(), "application/json")
        elif self.path == "/secure.json":
            self.send(200, json.dumps({"secure": True, "via": "TLS"}).encode(), "application/json")
        elif self.path == "/logo.png":
            self.send(200, LOGO, "image/png")
        elif self.path == "/raw":
            self.close_connection = True
            self.send(200, b"raw socket reply\n", "text/plain")
        else:
            self.send(404, b'{"error":"not found"}', "application/json")

    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(n)
        try:
            echoed = json.loads(body or b"null")
        except ValueError:
            echoed = body.decode("utf-8", "replace")
        self.send(201, json.dumps({"echo": echoed, "path": self.path}).encode(), "application/json")

    def log_message(self, fmt, *args):
        sys.stderr.write("netfetch-server: " + fmt % args + "\n")


def serve(port, context=None):
    server = http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler)
    if context:
        server.socket = context.wrap_socket(server.socket, server_side=True)
    server.serve_forever()


if __name__ == "__main__":
    if len(sys.argv) >= 5:
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(sys.argv[3], sys.argv[4])
        threading.Thread(target=serve, args=(int(sys.argv[2]), ctx), daemon=True).start()
    serve(int(sys.argv[1]))
