#!/usr/bin/env python3
"""Disposable mock Hermes api_server for the P10-T7 backend functional validation.

Copy of the P9-T1 mock_hermes.py pattern (docs/merge-evidence/P9-T1/) with three
additions for this task:
  - port via --port (default 18806) instead of hardcoded 18798
  - GET /health/detailed -> 200 (serves the bridge's /hermes/info probe)
  - image detection: when messages[1].content is a multimodal list containing an
    image_url part, the canned reply says so (proves the image flowed through)

Serves the endpoints the bridge talks to:
  GET  /health                -> 200 {"status": "ok"}
  GET  /health/detailed       -> 200 {"status": "ok", "version": "mock-1"}
  POST /v1/chat/completions   -> SSE stream: canned delta chunks + data: [DONE]

R14: used ONLY against the local disposable bridge instance (never the real
Hermes, never the live :18790 bridge). Dummy credentials only; no secrets.
"""
from __future__ import annotations

import argparse
import json

from aiohttp import web

REPLY_WITH_IMAGE = [
    "Mock Hermes reply: ",
    "I see the test frame with a red rectangle and a blue circle.",
]
REPLY_TEXT_ONLY = [
    "Mock Hermes reply: ",
    "text-only turn acknowledged.",
]


async def health(_request: web.Request) -> web.Response:
    return web.json_response({"status": "ok"})


async def health_detailed(_request: web.Request) -> web.Response:
    return web.json_response({"status": "ok", "version": "mock-1"})


def _has_image(body: dict) -> bool:
    messages = body.get("messages") or []
    for msg in messages:
        if isinstance(msg, dict) and isinstance(msg.get("content"), list):
            for part in msg["content"]:
                if isinstance(part, dict) and part.get("type") == "image_url":
                    return True
    return False


async def chat_completions(request: web.Request) -> web.StreamResponse:
    try:
        body = await request.json()
    except json.JSONDecodeError:
        return web.json_response({"error": "invalid json"}, status=400)
    if not isinstance(body, dict) or not isinstance(body.get("messages"), list):
        return web.json_response({"error": "messages array required"}, status=400)

    pieces = REPLY_WITH_IMAGE if _has_image(body) else REPLY_TEXT_ONLY
    resp = web.StreamResponse(
        status=200,
        headers={"Content-Type": "text/event-stream", "Cache-Control": "no-cache"},
    )
    await resp.prepare(request)
    for piece in pieces:
        payload = {"choices": [{"index": 0, "delta": {"content": piece}}]}
        await resp.write(f"data: {json.dumps(payload)}\n\n".encode("utf-8"))
    await resp.write(b"data: [DONE]\n\n")
    await resp.write_eof()
    return resp


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=18806)
    args = ap.parse_args()
    app = web.Application()
    app.router.add_get("/health", health)
    app.router.add_get("/health/detailed", health_detailed)
    app.router.add_post("/v1/chat/completions", chat_completions)
    web.run_app(app, host="127.0.0.1", port=args.port, print=None)


if __name__ == "__main__":
    main()