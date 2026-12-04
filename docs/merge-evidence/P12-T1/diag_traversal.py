#!/usr/bin/env python3
"""P12-T1 diag_traversal.py — disambiguate traversal probe outcomes.

The raw `../` variants may be normalized client-side (yarl) OR reach the
/files handler and fail the regex. Distinguish by response BODY:
  - handler 404  -> JSON {"error": "not found"} (route matched, regex rejected)
  - router 404   -> plain "404: Not Found" (no route — path normalized away)
Also checks what the server actually receives for raw vs encoded dot-segments.

Bounded: 4 authenticated probes (no limiter failures recorded).
Exit 0 = diagnostic executed.
"""
from __future__ import annotations

import asyncio
import sys

import aiohttp

TOKEN = "p12t1-dummy-main-token-0000000000000001"
BASE = "http://127.0.0.1:18801"


async def main() -> int:
    auth = {"Authorization": f"Bearer {TOKEN}"}
    cases = [
        ("raw-dotdot", "/files/../../etc/passwd"),
        ("encoded-dotdot", "/files/..%2f..%2fetc%2fpasswd"),
        ("double-encoded", "/files/..%252f..%252fetc%252fpasswd"),
        ("raw-dotdot-deep", "/files/a/../../../etc/passwd"),
    ]
    async with aiohttp.ClientSession() as s:
        for name, path in cases:
            # build URL WITHOUT client-side normalization by using a raw request line
            # via aiohttp's low-level: pass the path in the URL string (yarl may still
            # normalize — we detect normalization from the response body instead)
            async with s.get(BASE + path, headers=auth) as r:
                body = (await r.text())[:80]
                ct = r.headers.get("Content-Type", "")
                kind = "HANDLER-404 (route matched, regex rejected)" if '"error"' in body else \
                       ("ROUTER-404 (no route — path normalized/missing)" if r.status == 404 else f"OTHER-{r.status}")
                print(f"[diag] {name}: status={r.status} ct={ct} body={body!r} -> {kind}")

    # RAW socket case: bypass ALL client-side normalization — shows exactly what
    # the aiohttp server does with literal dot-segments in the request line.
    import socket
    raw_req = (
        "GET /files/../../etc/passwd HTTP/1.1\r\n"
        f"Host: 127.0.0.1:18801\r\nAuthorization: Bearer {TOKEN}\r\n"
        "Connection: close\r\n\r\n"
    )
    with socket.create_connection(("127.0.0.1", 18801), timeout=5) as sk:
        sk.sendall(raw_req.encode())
        data = b""
        while True:
            chunk = sk.recv(4096)
            if not chunk:
                break
            data += chunk
    head, _, body = data.partition(b"\r\n\r\n")
    status_line = head.split(b"\r\n")[0].decode(errors="replace")
    body_s = body[:100].decode(errors="replace")
    kind = "HANDLER-404 (route matched)" if '"error"' in body_s else \
           ("ROUTER-404 (no route)" if "404" in status_line else "OTHER")
    print(f"[diag] raw-socket-dotdot: {status_line} body={body_s!r} -> {kind}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(asyncio.run(main()))
    except Exception as exc:  # noqa: BLE001
        print(f"PROBE ERROR: {type(exc).__name__}: {exc}")
        sys.exit(2)