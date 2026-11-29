#!/usr/bin/env python3
"""P8-T2 G4 — LOCAL logging proxy for outbound AI payload inspection.

Loopback-only (127.0.0.1:18803 — never the live bridge :18790/:18800, R14),
dummy credentials, NO external sends ever. Writes the EXACT request body bytes
received from the production HermesConnector to the evidence folder so redaction
can be proven byte-level (plan §8 P8-T2 independent check).

Usage: python3 p8t2_logging_proxy.py <capture-output-path>
"""
import http.server
import json
import pathlib
import sys

PORT = 18803
OUTPUT = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else pathlib.Path("captured_payload.json")

# Minimal valid chat-completion response so the production connector parses OK.
RESPONSE = json.dumps(
    {"choices": [{"message": {"content": "ok"}}], "usage": {"total_tokens": 1}}
).encode("utf-8")


class CaptureHandler(http.server.BaseHTTPRequestHandler):
    def do_POST(self):  # noqa: N802
        length = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(length)
        OUTPUT.write_bytes(body)
        # R7 discipline: log shape only — never header values (auth token is dummy anyway).
        print(
            f"CAPTURED path={self.path} bytes={len(body)} "
            f"auth_header_present={self.headers.get('Authorization') is not None} "
            f"-> {OUTPUT}",
            flush=True,
        )
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(RESPONSE)))
        self.end_headers()
        self.wfile.write(RESPONSE)

    def log_message(self, fmt, *args):  # silence default stderr access log
        pass


if __name__ == "__main__":
    server = http.server.HTTPServer(("127.0.0.1", PORT), CaptureHandler)
    print(f"LISTENING 127.0.0.1:{PORT} (loopback only)", flush=True)
    server.serve_forever()