"""Home's desk routes for test.sh, as paulgsc/server serves them. Its folder holds `mode`, `week` and what came."""
import http.server, json, pathlib, sys

folder, port = pathlib.Path(sys.argv[1]), int(sys.argv[2])
CODE, TOKEN = "ABCD1234", "the-desks-token"


class Home(http.server.BaseHTTPRequestHandler):
    def do(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        with open(folder / "asked", "a") as asked:
            print(self.command, self.path, self.headers.get("Authorization"), body.decode(), file=asked, flush=True)
        mode = (folder / "mode").read_text().strip()
        path = self.path.removeprefix("/api/v1")
        if mode == "down":
            return self.say(503, {})
        if mode == "cut":  # an answer that ends before it said it would
            self.send_response(503)
            self.send_header("Content-Length", "99")
            self.end_headers()
            return self.wfile.write(b"{")
        if mode in ("{}", "[1]", "<p>"):
            return self.say(200, mode.encode())
        if path == "/auth/desk/finish":
            good = json.loads(body) == {"code": CODE}
            return self.say(200, {"token": TOKEN, "expiresAt": 1800000000000}) if good else self.say(422, {})
        if self.headers.get("Authorization") != f"Desk {TOKEN}" or mode == "unpaired":
            return self.say(401, {})
        if path == "/rust-desk/weeks":
            return self.say(200, {"weeks": ["2026-w47"]})
        if path == "/rust-desk/weeks/2026-w47":
            week = (folder / "week").read_bytes()
            tag = f'"{hash(week)}"'
            return self.say(304, None) if self.headers.get("If-None-Match") == tag else self.say(200, week, tag)
        if path == "/rust-desk/stretches":
            return self.say(409 if mode == "refuses" else 201, {})
        self.say(404, {})

    do_GET = do_POST = do

    def say(self, status, body, tag=None):
        data = body if isinstance(body, bytes) else b"" if body is None else json.dumps(body).encode()
        self.send_response(status)
        if tag:
            self.send_header("ETag", tag)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *_):
        pass


http.server.HTTPServer(("127.0.0.1", port), Home).serve_forever()
