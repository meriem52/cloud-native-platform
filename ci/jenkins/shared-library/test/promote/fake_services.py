"""Faux GitHub (API pulls) et faux registre OCI pour tester promote.sh sans réseau.

Usage : python3 fake_services.py <port> <state_dir>
- GET  /token                       -> {"token": "registry-token"}
- HEAD /v2/<name>/manifests/<tag>   -> 200 si "<name>:<tag>" figure dans <state_dir>/images
- POST /repos/<o>/<r>/pulls         -> 201 la première fois pour une branche, 422 ensuite
- GET  /repos/<o>/<r>/pulls?head=   -> liste des PR ouvertes pour cette branche
Chaque requête est journalisée dans <state_dir>/requests.jsonl.
"""

from __future__ import annotations

import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

STATE = Path(sys.argv[2])
PULLS: dict[str, dict[str, object]] = {}


class Handler(BaseHTTPRequestHandler):
    def _record(self, body: str = "") -> None:
        entry = {
            "method": self.command,
            "path": self.path,
            "authorization": self.headers.get("Authorization", ""),
            "body": body,
        }
        with (STATE / "requests.jsonl").open("a", encoding="utf-8") as fh:
            fh.write(json.dumps(entry) + "\n")

    def _json(self, code: int, payload: object) -> None:
        data = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_HEAD(self) -> None:
        self._record()
        parts = urlparse(self.path).path.split("/manifests/")
        images = (STATE / "images").read_text(encoding="utf-8").split()
        name = parts[0].removeprefix("/v2/")
        found = len(parts) == 2 and f"{name}:{parts[1]}" in images
        authorized = self.headers.get("Authorization") == "Bearer registry-token"
        self.send_response(200 if found and authorized else 404)
        self.end_headers()

    def do_GET(self) -> None:
        self._record()
        url = urlparse(self.path)
        if url.path == "/token":
            self._json(200, {"token": "registry-token"})
            return
        head = parse_qs(url.query).get("head", [""])[0].split(":", 1)[-1]
        self._json(200, [PULLS[head]] if head in PULLS else [])

    def do_POST(self) -> None:
        body = self.rfile.read(int(self.headers.get("Content-Length", 0))).decode()
        self._record(body)
        payload = json.loads(body)
        if payload["head"] in PULLS:
            self._json(422, {"message": "Validation Failed"})
            return
        number = len(PULLS) + 1
        PULLS[payload["head"]] = {
            "number": number,
            "html_url": f"https://github.test/pull/{number}",
        }
        self._json(201, PULLS[payload["head"]])

    def log_message(self, *args: object) -> None:
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
