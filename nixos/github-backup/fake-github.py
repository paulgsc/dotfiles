"""The few GitHub API calls github-backup makes, answered from a JSON file.

Usage: fake-github.py STATE.json CERT.pem PORT_FILE
STATE.json is {repo: {"updated_at": …, "issues": {n: {…, "comments_": […]}},
"pulls": {…}}}, read again on every request so the test can edit it.
"""

import json
import re
import ssl
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

state_file, cert, port_file = sys.argv[1:]


def answer(path, query):
    with open(state_file) as f:
        state = json.load(f)
    if path == "/user":
        return {"login": "tester"}
    m = re.fullmatch(r"/repos/owner/([^/]+)(?:/(issues|pulls)(?:/(\d+)/(\w+))?)?", path)
    if not m or m[1] not in state:
        return None
    name, kind, number, sub = m.groups()
    repo = state[name]
    if not kind:
        at = repo["updated_at"]
        return {
            "name": name,
            "full_name": f"owner/{name}",
            "owner": {"login": "owner"},
            "private": False,
            "has_wiki": False,
            "has_issues": True,
            "has_pull_requests": True,
            "has_discussions": False,
            "clone_url": "unused",
            "updated_at": at,
            "pushed_at": at,
        }
    if number:
        item = repo["issues"].get(number) or repo["pulls"].get(number) or {}
        return item.get(f"{sub}_", []) if sub == "comments" and kind == "issues" else []
    since = query.get("since", [""])[0]
    wanted = query.get("state", ["open"])[0]
    return [
        {"number": int(n), **{k: v for k, v in item.items() if not k.endswith("_")}}
        for n, item in repo[kind].items()
        if item["state"] == wanted and item["updated_at"] >= since
    ]


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlparse(self.path)
        body = answer(url.path.removeprefix("/api/v3"), parse_qs(url.query))
        self.send_response(404 if body is None else 200)
        self.send_header("x-ratelimit-remaining", "5000")
        self.end_headers()
        self.wfile.write(json.dumps(body).encode())

    def log_message(self, *args):
        pass


server = ThreadingHTTPServer(("localhost", 0), Handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(cert)
server.socket = context.wrap_socket(server.socket, server_side=True)
with open(port_file, "w") as f:
    f.write(str(server.server_port))
server.serve_forever()
