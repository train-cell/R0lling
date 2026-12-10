#!/usr/bin/env python3
"""P8-T4 G4 mock OpenAI-compatible provider — disposable failure-injection target.

R14: local test instance on 127.0.0.1:18804, dummy credentials only; the live
bridge (:18790) is NEVER contacted. Killed after the run.

Endpoints:
  POST /v1/chat/completions  — behavior per current mode; counts requests;
                               writes the last request body to BODY_PATH (argv[1]).
  POST /__control            — JSON {"mode": ..., "reset": bool, "slow_seconds": float}
  GET  /__state              — {"mode": ..., "count": ...}

Modes:
  ok             valid chat completion (P8T4-MOCK-REPLY)
  empty-content  200 + blank content   → connector must throw typed 7107
  malformed      200 + non-JSON body   → connector must throw typed 7107
  flaky503       always 503            → bounded retries (count must stop at 3)
  slow           sleeps slow_seconds   → client timeout → bounded retries

R7: synthetic payloads only; no secrets.
"""
import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = 18804
BODY_PATH = sys.argv[1] if len(sys.argv) > 1 else "/tmp/p8t4-captured-body.json"

_lock = threading.Lock()
_state = {"mode": "ok", "count": 0, "slow_seconds": 21.0}


class Handler(BaseHTTPRequestHandler):
    def _send_json(self, code, obj):
        payload = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self):
        if self.path == "/__state":
            with _lock:
                self._send_json(200, dict(_state))
            return
        self._send_json(404, {"error": "not found"})

    def do_POST(self):
        length = int(self.headers.get("Content-Length", 0))
        raw = self.rfile.read(length) if length else b""

        if self.path == "/__control":
            try:
                req = json.loads(raw or b"{}")
            except json.JSONDecodeError:
                self._send_json(400, {"error": "bad json"})
                return
            with _lock:
                if "mode" in req:
                    _state["mode"] = str(req["mode"])
                if "slow_seconds" in req:
                    _state["slow_seconds"] = float(req["slow_seconds"])
                if req.get("reset"):
                    _state["count"] = 0
                snapshot = dict(_state)
            self._send_json(200, snapshot)
            return

        # chat completions — behavior per mode
        with _lock:
            _state["count"] += 1
            mode = _state["mode"]
            slow = _state["slow_seconds"]
        with open(BODY_PATH, "wb") as f:
            f.write(raw)

        if mode == "flaky503":
            self._send_json(503, {})
            return
        if mode == "slow":
            time.sleep(slow)

        if mode == "empty-content":
            body = {"choices": [{"message": {"content": "   "}}]}
            payload = json.dumps(body).encode()
        elif mode == "malformed":
            payload = b"not-json-at-all"
        else:
            body = {"choices": [{"message": {"content": "P8T4-MOCK-REPLY"}}],
                    "usage": {"total_tokens": 7}}
            payload = json.dumps(body).encode()

        try:
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        except (BrokenPipeError, ConnectionResetError):
            # The client timed out and went away mid-sleep — expected in slow mode.
            pass

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    srv.daemon_threads = True
    print(f"MOCK-LISTENING 127.0.0.1:{PORT}", flush=True)
    srv.serve_forever()