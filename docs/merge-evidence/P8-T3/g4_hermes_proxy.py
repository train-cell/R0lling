#!/usr/bin/env python3
"""P8-T3 G4 — disposable Hermes logging proxy (R14: test instance only).

Listens on 127.0.0.1:18801, captures the bridge's POST /v1/chat/completions
BODY (never the Authorization header — R7) into g4-captured-hermes-payload.json,
and replies with a minimal valid SSE stream ("OK") so the bridge turn completes.
Killed by the runner after inspection; never touches the live bridge (:18790).
"""
import json
import sys
from pathlib import Path

from aiohttp import web

CAPTURE_PATH = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("g4-captured-hermes-payload.json")


async def handle_health(_request: web.Request) -> web.Response:
    return web.json_response({"status": "ok"})


async def handle_chat_completions(request: web.Request) -> web.StreamResponse:
    body = await request.json()
    # Capture the BODY ONLY (no headers — R7: no secrets in evidence).
    CAPTURE_PATH.write_text(json.dumps(body, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"CAPTURED {CAPTURE_PATH}", flush=True)

    response = web.StreamResponse(headers={"Content-Type": "text/event-stream"})
    await response.prepare(request)
    sse = (
        b'event: message\n'
        b'data: {"choices":[{"delta":{"content":"OK"}}]}\n'
        b'\n'
        b'data: [DONE]\n\n'
    )
    await response.write(sse)
    await response.write_eof()
    return response


def main() -> None:
    app = web.Application()
    app.router.add_get("/health", handle_health)
    app.router.add_post("/v1/chat/completions", handle_chat_completions)
    web.run_app(app, host="127.0.0.1", port=18801, print=None)


if __name__ == "__main__":
    main()