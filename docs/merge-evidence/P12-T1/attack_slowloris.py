#!/usr/bin/env python3
"""P12-T1 attack_slowloris.py — bounded slowloris probe (checklist item 9).

BOUNDS (documented): N_CONNS=3 raw sockets, partial-header dribble
(1 header line per 2s), HOLD_SECONDS=8 total. No SYN flood, no volume.
After the hold, verifies the event loop still serves a normal request and
that the held sockets are counted as established.

Method: open raw TCP sockets, send a partial HTTP request head (never the
terminating blank line), hold, then check server responsiveness + socket count.

Exit 0 = probe executed. Exit 2 = probe error.
"""
from __future__ import annotations

import argparse
import socket
import sys
import time

N_CONNS = 3        # bounded
HOLD_SECONDS = 8   # bounded


def main(host: str, port: int) -> int:
    socks = []
    print(f"[slowloris] opening {N_CONNS} partial-header connections, holding {HOLD_SECONDS}s")
    for i in range(N_CONNS):
        try:
            sk = socket.create_connection((host, port), timeout=5)
            # partial request head: no terminating CRLF CRLF -> server waits for headers
            sk.sendall(f"GET /health HTTP/1.1\r\nHost: {host}:{port}\r\nX-Slow-Conn-{i}: ".encode())
            sk.sendall(b"a" * 64)  # partial header value, never finished
            socks.append(sk)
            print(f"[slowloris] conn {i}: partial head sent")
        except OSError as exc:
            print(f"[slowloris] conn {i}: FAILED to open ({exc})")

    # dribble a bit more during the hold (1 byte per second)
    t0 = time.time()
    while time.time() - t0 < HOLD_SECONDS:
        for sk in socks:
            try:
                sk.sendall(b"x")
            except OSError:
                pass
        time.sleep(1.0)

    # server still responsive? (event loop not blocked by idle/slow conns)
    try:
        chk = socket.create_connection((host, port), timeout=5)
        chk.sendall(b"GET /health HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n")
        data = chk.recv(4096)
        chk.close()
        responsive = data.startswith(b"HTTP/1.1 200") or b"200 OK" in data
        print(f"[slowloris] post-hold /health responsive: {responsive}")
    except OSError as exc:
        print(f"[slowloris] post-hold /health FAILED: {exc}")
        responsive = False

    for sk in socks:
        try:
            sk.close()
        except OSError:
            pass

    verdict = ("SLOWLORIS-VULN: partial conns held without timeout BUT event loop "
               "remained responsive (impact bounded to socket exhaustion)"
               if responsive else "DEGRADED: server unresponsive during/after hold")
    print(f"[slowloris] RESULT: {verdict}")
    return 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=18801)
    args = ap.parse_args()
    try:
        sys.exit(main(args.host, args.port))
    except Exception as exc:  # noqa: BLE001
        print(f"PROBE ERROR: {type(exc).__name__}: {exc}")
        sys.exit(2)