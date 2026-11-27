#!/usr/bin/env python3
"""P5-T1 black-box session probe (G4) — verifies the Swift client's wire format
against a REAL bridge instance on 127.0.0.1:18799 with a dummy token.

R14: never touches the live :18790 bridge. R7: dummy token only.
The probe speaks EXACTLY the frames Sources/RollingCaptureKit/Transport emits
(BridgeOutboundMessage) and asserts every inbound frame matches the shapes
BridgeMessageParser decodes (oracle: bridge/server.py :1018,:1042-1063,:1140,
:1156,:1193-1196). Exits 0 only when the full contract round-trip holds.
"""
from __future__ import annotations

import argparse
import asyncio
import json
import os
import sys

import aiohttp


async def probe(host: str, port: int, token: str) -> int:
    url = f"http://{host}:{port}/ws"
    failures = 0

    async with aiohttp.ClientSession() as session:
        async with session.ws_connect(url, headers={"Authorization": f"Bearer {token}"}) as ws:
            # [1] Server must open with the mandatory connected status frame
            # (server.py:1018) — shape pinned by BridgeMessageParser .status case.
            first = await ws.receive_json(timeout=5)
            print(f"[1] opening frame: {first}")
            failures += first != {"type": "status", "status": "connected"}

            # [2] Outbound chat frame — EXACT client shape (BridgeOutboundMessage.chat:
            # id/text/source, NO "type" key; server.py:1065-1085 treats it as a turn).
            chat = {"id": "ios-p5t1-probe", "text": "ggeia sou", "source": "iphone"}
            await ws.send_json(chat)

            # [3] Inbound frames: thinking + reply (mock Hermes replies instantly).
            # Parser contract: every frame has a string "type"; reply carries "text".
            saw_thinking = False
            saw_reply = False
            for _ in range(8):
                try:
                    msg = await ws.receive_json(timeout=10)
                except asyncio.TimeoutError:
                    print("[3] TIMEOUT waiting for turn frames")
                    failures += 1
                    break
                mtype = msg.get("type")
                print(f"[3] frame: type={mtype!r} keys={sorted(msg.keys())}")
                if not isinstance(mtype, str):
                    failures += 1
                    continue
                if mtype == "thinking":
                    saw_thinking = True
                    failures += not isinstance(msg.get("text"), str)
                elif mtype == "reply":
                    saw_reply = True
                    failures += not isinstance(msg.get("text"), str)
                    failures += msg.get("id") != "ios-p5t1-probe"
                    audio = msg.get("audio_url")
                    failures += audio is not None and not (isinstance(audio, str) and audio.startswith("/"))
                    break
                elif mtype == "status":
                    continue  # e.g. model/config status broadcasts — parser .status handles
                else:
                    print(f"[3] UNEXPECTED type {mtype!r} — parser would map to .unknown")
            failures += not saw_thinking
            failures += not saw_reply

            # [4] cancel frame — exact client shape (server.py:1052-1057, no reply frame).
            await ws.send_json({"type": "cancel", "source": "iphone"})

            # [5] reset frame — exact client shape (server.py:1042-1049); server
            # broadcasts status "session_reset" which the parser decodes as .status.
            await ws.send_json({"type": "reset"})
            saw_reset = False
            for _ in range(5):
                try:
                    msg = await ws.receive_json(timeout=5)
                except asyncio.TimeoutError:
                    break
                if msg.get("type") == "status" and msg.get("status") == "session_reset":
                    saw_reset = True
                    break
            print(f"[5] session_reset broadcast observed: {saw_reset}")
            failures += not saw_reset

    return failures


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=18799)
    ap.add_argument("--token", default=os.environ.get("VISION_BRIDGE_TOKEN", ""))
    args = ap.parse_args()
    if not args.token:
        print("ERROR: pass --token (dummy test token only)", file=sys.stderr)
        sys.exit(2)
    failures = asyncio.run(probe(args.host, args.port, args.token))
    print(f"SESSION PROBE: {'PASS' if failures == 0 else 'FAIL'} ({failures} contract violations)")
    sys.exit(0 if failures == 0 else 1)


if __name__ == "__main__":
    main()