#!/usr/bin/env python3
"""Disposable mock Hermes api_server for the P9-T1 black-box check (G4).

Serves the two endpoints the bridge talks to:
  GET  /health                -> 200 {"status": "ok"}
  POST /v1/chat/completions   -> SSE stream: canned delta chunks + data: [DONE]

Test-tooling choice (documented in README.md): lives under
docs/merge-evidence/P9-T1/ because it is task evidence tooling, not part of
the bridge file contract (server.py, audio_worker.py, test_bridge.py,
simulator.py, run.sh, pyproject.toml, status.html).

R14: used ONLY against the local disposable bridge instance on
127.0.0.1:18799. Never points at the real Hermes or the live :18790 bridge.
Dummy credentials only; no secrets in this file.
"""
from __future__ import annotations

import json

from aiohttp import web

REPLY_PIECES = [
    "Mock Hermes reply: ",
    "a red rectangle and a blue circle",
    " on a light background.",
]


async def health(_request: web.Request) -> web.Response:
    return web.json_response({"status": "ok"})


async def chat_completions(request: web.Request) -> web.StreamResponse:
    try:
        body = await request.json()
    except json.JSONDecodeError:
        return web.json_response({"error": "invalid json"}, status=400)
    if not isinstance(body, dict) or not isinstance(body.get("messages"), list):
        return web.json_response({"error": "messages array required"}, status=400)

    resp = web.StreamResponse(
        status=200,
        headers={"Content-Type": "text/event-stream", "Cache-Control": "no-cache"},
    )
    await resp.prepare(request)
    for piece in REPLY_PIECES:
        payload = {"choices": [{"index": 0, "delta": {"content": piece}}]}
        await resp.write(f"data: {json.dumps(payload)}\n\n".encode("utf-8"))
    await resp.write(b"data: [DONE]\n\n")
    await resp.write_eof()
    return resp


def main() -> None:
    app = web.Application()
    app.router.add_get("/health", health)
    app.router.add_post("/v1/chat/completions", chat_completions)
    web.run_app(app, host="127.0.0.1", port=18798, print=None)


if __name__ == "__main__":
    main()