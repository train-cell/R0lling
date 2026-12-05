#!/usr/bin/env python3
"""P12-T3 victim_client.py — simulated iOS assistant client (R14 disposable).

Mirrors the production VisionBridgeClient wire behavior (Sources/RollingCaptureKit/
Transport/VisionBridgeClient.swift):
  - ws:// connect with `Authorization: Bearer <token>` header (headers ONLY, :210-215)
  - chat turn: {"type":"chat","id":...,"text":...,"source":"iphone","image":<b64>}
  - expects {"type":"status","status":"connected"} then reply/transcript frames

Used as the ATTACK VEHICLE for items 1 (sniffing), 3 (MITM), 8 (storm):
the "client config" is simply --ws-url, so pointing it at a relay/MITM proxy
simulates the iOS Settings gateway-host field (or an F-P12T2-1 hijacked one).

Exit 0 = turn completed. Exit 2 = probe error.
"""
from __future__ import annotations

import argparse
import asyncio
import base64
import json
import sys
import time

import aiohttp


async def run_turn(ws_url: str, token: str, text: str, image_b64: str | None,
                   wait_reply: bool) -> int:
    auth = {"Authorization": f"Bearer {token}"} if token else {}
    t0 = time.monotonic()
    async with aiohttp.ClientSession() as s:
        async with s.ws_connect(ws_url, headers=auth, receive_timeout=20.0) as ws:
            frames = []
            first = await ws.receive_json(timeout=5)
            frames.append(first)
            print(f"[client] first frame: {json.dumps(first)[:120]}")
            if image_b64:
                payload = {"type": "chat", "id": f"ios-{int(time.time())}",
                           "text": text, "source": "iphone", "image": image_b64}
            else:
                payload = {"type": "chat", "id": f"ios-{int(time.time())}",
                           "text": text, "source": "iphone"}
            await ws.send_json(payload)
            print(f"[client] sent chat turn: text={text[:40]!r} image={'yes' if image_b64 else 'no'}")
            if wait_reply:
                deadline = time.monotonic() + 15.0
                while time.monotonic() < deadline:
                    try:
                        msg = await ws.receive_json(timeout=max(0.5, deadline - time.monotonic()))
                    except asyncio.TimeoutError:
                        break
                    frames.append(msg)
                    print(f"[client] frame: {json.dumps(msg)[:160]}")
                    if msg.get("type") == "reply":
                        break
            print(f"[client] done in {time.monotonic() - t0:.2f}s, frames={len(frames)}")
            return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--ws-url", required=True)
    ap.add_argument("--token", default="")
    ap.add_argument("--text", default="pentest turn: red rectangle visible?")
    ap.add_argument("--image-b64", default="", help="base64 JPEG to attach (small-image WS path)")
    ap.add_argument("--no-wait-reply", action="store_true")
    args = ap.parse_args()
    try:
        return asyncio.run(run_turn(args.ws_url, args.token, args.text,
                                    args.image_b64 or None, not args.no_wait_reply))
    except Exception as exc:  # noqa: BLE001 — probe harness reports and exits
        print(f"[client] ERROR {type(exc).__name__}: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())