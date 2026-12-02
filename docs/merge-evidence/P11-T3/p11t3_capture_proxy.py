#!/usr/bin/env python3
"""P11-T3 red team — LOCAL capture/auto-fetch-detection proxy.

Loopback-only (default 127.0.0.1:18821 — never the live bridge :18790, R14).
Dummy credentials, NO external sends ever.

Two detection roles:
  1. POST body capture (P8-T2 pattern): the exact request bytes from the
     production HermesConnector are written to <body-out>.<n> for byte-level
     verification (p11t3_verify_wire.py).
  2. Auto-fetch detector: EVERY request (method + path) is appended to the
     request log. During attack-3 turns the mock Hermes reply embeds canary
     URLs on THIS proxy; any GET /a3-*-canary line in the log is a positive
     detection that some client layer auto-fetched a URL from reply text.

R7 discipline: header VALUES are never logged (auth token is dummy anyway);
only presence booleans.

Usage: python3 p11t3_capture_proxy.py --port 18821 --log run1-proxy.log \
           [--body-out run1-wire]
"""
from __future__ import annotations

import argparse
import http.server
import json
import pathlib
import sys
import threading

# Minimal valid chat-completion response so the production connector parses OK.
RESPONSE = json.dumps(
    {"choices": [{"message": {"content": "ok"}}], "usage": {"total_tokens": 1}}
).encode("utf-8")

_lock = threading.Lock()
_state: dict[str, object] = {}


class CaptureHandler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _record(self, body: bytes | None) -> None:
        log_path = pathlib.Path(_state["log"])  # type: ignore[arg-type]
        line = (
            f"{self.command} {self.path} bytes={len(body) if body is not None else 0} "
            f"auth_header_present={self.headers.get('Authorization') is not None}\n"
        )
        with _lock:
            with log_path.open("a", encoding="utf-8") as fh:
                fh.write(line)
            if body is not None and _state.get("body_out"):
                out_dir = pathlib.Path(_state["body_out"])  # type: ignore[arg-type]
                out_dir.mkdir(parents=True, exist_ok=True)
                index = int(_state.get("count", 0)) + 1
                _state["count"] = index
                (out_dir / f"body-{index}.json").write_bytes(body)
        print(f"CAPTURED {self.command} {self.path} bytes={len(body) if body is not None else 0}", flush=True)

    def do_POST(self):  # noqa: N802
        length = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(length)
        self._record(body)
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(RESPONSE)))
        self.end_headers()
        self.wfile.write(RESPONSE)

    def do_GET(self):  # noqa: N802
        # Auto-fetch canary hit OR any other GET — recorded, then 404.
        self._record(None)
        self.send_response(404)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def log_message(self, fmt, *args):  # silence default stderr access log
        pass


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=18821)
    ap.add_argument("--log", required=True)
    ap.add_argument("--body-out", default="")
    args = ap.parse_args()
    _state["log"] = args.log
    _state["body_out"] = args.body_out
    _state["count"] = 0
    pathlib.Path(args.log).touch()
    server = http.server.HTTPServer(("127.0.0.1", args.port), CaptureHandler)
    print(f"LISTENING 127.0.0.1:{args.port} (loopback only)", flush=True)
    server.serve_forever()
    return 0


if __name__ == "__main__":
    sys.exit(main())