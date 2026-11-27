#!/usr/bin/env python3
"""Minimal WebSocket handshake probe for the P9-T1 black-box check (G4).

Exercises /ws auth on a disposable local bridge instance (default
127.0.0.1:18799, dummy token — never the live :18790 bridge, R14):
  [1] no Authorization header    -> expect HTTP 401 on handshake
  [2] wrong Bearer token         -> expect HTTP 401
  [3] correct dummy Bearer token -> expect WS upgrade + {"type":"status","status":"connected"}

Exits 0 only when all three behave as expected. The token is passed via
--token or VISION_BRIDGE_TOKEN; this probe NEVER reads the live token file
(~/.config/vision-bridge/token).
"""
from __future__ import annotations

import argparse
import asyncio
import os
import sys

import aiohttp


async def probe(host: str, port: int, token: str) -> int:
    url = f"http://{host}:{port}/ws"
    failures = 0

    async with aiohttp.ClientSession() as session:
        # [1] No token -> 401 (handler rejects before WS upgrade)
        async with session.get(url) as resp:
            print(f"[1] no-auth handshake status: {resp.status} (expect 401)")
            failures += resp.status != 401

        # [2] Wrong token -> 401
        async with session.get(url, headers={"Authorization": "Bearer definitely-wrong-token"}) as resp:
            print(f"[2] wrong-token handshake status: {resp.status} (expect 401)")
            failures += resp.status != 401

        # [3] Correct dummy token -> upgrade + mandatory connected status frame
        async with session.ws_connect(url, headers={"Authorization": f"Bearer {token}"}) as ws:
            msg = await ws.receive_json(timeout=5)
            print(f"[3] authorized handshake frame: {msg} (expect status=connected)")
            failures += msg != {"type": "status", "status": "connected"}

    return failures


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=18799)
    ap.add_argument("--token", default=os.environ.get("VISION_BRIDGE_TOKEN", ""))
    args = ap.parse_args()
    if not args.token:
        print("ERROR: pass --token (dummy test token); probe never reads the live token file", file=sys.stderr)
        sys.exit(2)
    failures = asyncio.run(probe(args.host, args.port, args.token))
    print(f"WS PROBE: {'PASS' if failures == 0 else 'FAIL'} ({failures} unexpected results)")
    sys.exit(0 if failures == 0 else 1)


if __name__ == "__main__":
    main()