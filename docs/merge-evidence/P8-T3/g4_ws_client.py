#!/usr/bin/env python3
"""P8-T3 G4 — black-box WS client against the DISPOSABLE bridge (:18800, R14).

Sends the EXACT frame shape the production app emits for a turn (the probe's
WS_FRAME output: BridgeOutboundMessage.chat — no "type" key, clean user text),
collects frames until the reply, and asserts the turn completed. Exits 0 on
success, 1 on failure. Never touches the live bridge (:18790).
"""
import asyncio
import json
import sys

import aiohttp

BRIDGE_WS = "ws://127.0.0.1:18800/ws"
DUMMY_TOKEN = "dummy-p8t3-token"  # R14 test token — not a secret (R7)

# Byte-identical to the app-side probe's WS_FRAME output (BridgeOutboundMessage.chat
# with ModePromptBuilder.sanitizedUserText applied to "[Mode: Code]\nΕξήγησε αυτό το error").
APP_FRAME = {"text": "Εξήγησε αυτό το error", "id": "ios-g4probe", "source": "iphone"}


async def main() -> int:
    headers = {"Authorization": f"Bearer {DUMMY_TOKEN}"}
    timeout = aiohttp.ClientTimeout(total=30)
    async with aiohttp.ClientSession(timeout=timeout) as session:
        async with session.ws_connect(BRIDGE_WS, headers=headers) as ws:
            first = json.loads(await ws.receive_str())
            print(f"RECV {first}")
            if first.get("type") != "status" or first.get("status") != "connected":
                print("FAIL: expected connected status frame")
                return 1

            await ws.send_str(json.dumps(APP_FRAME, ensure_ascii=False))
            print(f"SENT {json.dumps(APP_FRAME, ensure_ascii=False)}")

            reply = None
            async for msg in ws:
                if msg.type != aiohttp.WSMsgType.TEXT:
                    continue
                frame = json.loads(msg.data)
                print(f"RECV {frame}")
                if frame.get("type") == "reply":
                    reply = frame
                    break

            if reply is None:
                print("FAIL: no reply frame within the stream")
                return 1
            if reply.get("text") != "OK":
                print(f"FAIL: unexpected reply text: {reply.get('text')!r}")
                return 1

    print("WS_CLIENT_RESULT=PASS (turn completed end-to-end through the disposable bridge)")
    return 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))