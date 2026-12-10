#!/usr/bin/env python3
"""End-to-end WebSocket + HTTP simulator for Vision Bridge (tests iOS protocol without Xcode)."""
from __future__ import annotations

import argparse
import asyncio
import base64
import io
import json
import time
from pathlib import Path

import aiohttp
from PIL import Image, ImageDraw


def make_test_frame() -> bytes:
    img = Image.new("RGB", (800, 600), color=(245, 247, 250))
    d = ImageDraw.Draw(img)
    d.rectangle([60, 60, 320, 260], fill=(220, 45, 45), outline=(10, 10, 10), width=5)
    d.ellipse([420, 90, 690, 360], fill=(35, 115, 230), outline=(10, 10, 10), width=5)
    d.text((80, 410), "CYCLOPS VISION BRIDGE LIVE", fill=(15, 15, 15))
    d.text((80, 460), "RAY-BAN GEN2 + QWEN4 1M", fill=(15, 15, 15))
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=80)
    return buf.getvalue()


async def run_sim(host: str, port: int, token: str, text: str, with_image: bool, audio_path: str | None) -> None:
    base = f"http://{host}:{port}"
    ws_url = f"ws://{host}:{port}/ws"
    headers = {"Authorization": f"Bearer {token}"}

    async with aiohttp.ClientSession() as session:
        async with session.get(f"{base}/health") as r:
            print("HEALTH:", await r.json())

        async with session.ws_connect(ws_url, headers=headers) as ws:
            handshake = await ws.receive_json(timeout=5)
            print("WS HANDSHAKE:", handshake)
            assert handshake == {"type": "status", "status": "connected"}

            t0 = time.perf_counter()
            if audio_path:
                form = aiohttp.FormData()
                form.add_field("id", "sim-audio-1")
                form.add_field("source", "rayban")
                form.add_field("audio", Path(audio_path).read_bytes(), filename=Path(audio_path).name, content_type="audio/wav")
                if with_image:
                    form.add_field("image", make_test_frame(), filename="frame.jpg", content_type="image/jpeg")
                async with session.post(f"{base}/upload", data=form, headers=headers) as up:
                    print("UPLOAD AUDIO HTTP:", up.status)
                    assert up.status == 204
            else:
                payload = {"id": "sim-1", "text": text, "source": "rayban"}
                if with_image:
                    payload["image"] = base64.b64encode(make_test_frame()).decode()
                await ws.send_json(payload)

            while True:
                msg = await ws.receive_json(timeout=120)
                elapsed = time.perf_counter() - t0
                print(f"[{elapsed:5.2f}s] WS RECV:", json.dumps(msg, ensure_ascii=False))
                if msg.get("type") == "reply":
                    if msg.get("audio_url"):
                        async with session.get(f"{base}{msg['audio_url']}", headers=headers) as ar:
                            audio_data = await ar.read()
                            print(f"FETCHED TTS AUDIO: HTTP {ar.status}, {len(audio_data)} bytes ({msg['audio_url']})")
                            assert ar.status == 200 and len(audio_data) > 1000
                    break


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=18790)
    ap.add_argument("--token", default="")
    ap.add_argument("--text", default="Τι βλέπεις σε αυτή την εικόνα; Απάντησε σύντομα στα ελληνικά.")
    ap.add_argument("--no-image", action="store_true")
    ap.add_argument("--audio", default=None, help="Optional WAV/M4A file to test Cohere Transcribe 2 upload flow")
    args = ap.parse_args()

    token = args.token
    if not token:
        tok_path = Path.home() / ".config/vision-bridge/token"
        if tok_path.is_file():
            token = tok_path.read_text().strip()
    assert token, "Pass --token or start server once to generate ~/.config/vision-bridge/token"

    asyncio.run(run_sim(args.host, args.port, token, args.text, not args.no_image, args.audio))


if __name__ == "__main__":
    main()
