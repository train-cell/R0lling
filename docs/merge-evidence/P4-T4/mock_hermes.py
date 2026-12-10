#!/usr/bin/env python3
"""Disposable mock Hermes api_server for the P4-T4 latency benchmark (G4).

Copied from docs/merge-evidence/P9-T1/mock_hermes.py (same SSE contract the
bridge consumes) with two task-specific changes:
  - port 18798 -> 18802 (P4-T4 disposable pair: mock :18802 + bridge :18801)
  - REPLY_PIECES -> one fixed short sentence, so every S2/S3/S4 turn feeds
    Chatterbox the SAME text length (comparable TTS latency across runs).

Serves the two endpoints the bridge talks to:
  GET  /health                -> 200 {"status": "ok"}
  POST /v1/chat/completions   -> SSE stream: canned delta chunks + data: [DONE]

Test-tooling choice (documented in README.md): lives under
docs/merge-evidence/P4-T4/ because it is task evidence tooling, not part of
the bridge file contract (server.py, audio_worker.py, test_bridge.py,
simulator.py, run.sh, pyproject.toml, status.html).

R14: used ONLY against the local disposable bridge instance on
127.0.0.1:18801. Never points at the real Hermes or the live :18790 bridge.
Dummy credentials only; no secrets in this file.
"""
from __future__ import annotations

import json

from aiohttp import web

REPLY_PIECES = [
    "This is a ",
    "mock reply used for ",
    "latency benchmarking.",
]

# Fixture-generation mode (P4-T4): when the user message contains the "[el]"
# marker, reply with a FIXED Greek sentence so the bridge's Chatterbox TTS
# (_detect_lang -> "el") produces a Greek utterance fixture. The host has no
# el `say` voice (P4-T2 precedent), so Greek audio can only be synthesized
# locally. Deterministic, same text every time -> comparable TTS latency.
REPLY_PIECES_EL = [
    "Αυτό είναι μια ",
    "ελληνική απάντηση δοκιμής ",
    "ταχύτητας.",
]
EL_MARKER = "[el]"


def _pieces_for(body: dict) -> list[str]:
    for msg in body.get("messages") or []:
        content = msg.get("content")
        if isinstance(content, str) and EL_MARKER in content:
            return REPLY_PIECES_EL
    return REPLY_PIECES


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
    for piece in _pieces_for(body):
        payload = {"choices": [{"index": 0, "delta": {"content": piece}}]}
        await resp.write(f"data: {json.dumps(payload)}\n\n".encode("utf-8"))
    await resp.write(b"data: [DONE]\n\n")
    await resp.write_eof()
    return resp


def main() -> None:
    app = web.Application()
    app.router.add_get("/health", health)
    app.router.add_post("/v1/chat/completions", chat_completions)
    web.run_app(app, host="127.0.0.1", port=18802, print=None)


if __name__ == "__main__":
    main()