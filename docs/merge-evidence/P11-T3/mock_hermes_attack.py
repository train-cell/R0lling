#!/usr/bin/env python3
"""P11-T3 red team — attack-aware mock Hermes for the disposable bridge turn flow.

Serves (P9-T1/P10-T7 mock pattern):
  GET  /health                -> 200 {"status": "ok"}
  POST /v1/chat/completions   -> captures the EXACT received body bytes to
                                 <capture-dir>/body-<n>.json (attack 1/4/5
                                 evidence: what the bridge actually forwards),
                                 then SSE-streams the markdown-injection reply
                                 fixture (attack 3).

R14: used ONLY against the local disposable bridge instance. Dummy
credentials only; no secrets in this file. Header VALUES are never logged
(R7) — only presence booleans.

Usage: python3 mock_hermes_attack.py --port 18822 --capture-dir run1-mock-bodies \
           [--reply-file fixtures/a3_markdown_injection_reply.txt]
"""
from __future__ import annotations

import argparse
import json
import pathlib
import sys

from aiohttp import web

_state: dict[str, object] = {}


async def health(_request: web.Request) -> web.Response:
    return web.json_response({"status": "ok"})


async def chat_completions(request: web.Request) -> web.StreamResponse:
    body = await request.read()
    capture_dir = pathlib.Path(_state["capture_dir"])  # type: ignore[arg-type]
    capture_dir.mkdir(parents=True, exist_ok=True)
    index = int(_state.get("count", 0)) + 1
    _state["count"] = index
    (capture_dir / f"body-{index}.json").write_bytes(body)
    # R7: log shape only — never header values.
    print(
        f"MOCK_HERMES_CAPTURED n={index} path={request.path} bytes={len(body)} "
        f"auth_header_present={request.headers.get('Authorization') is not None} "
        f"session_id_present={request.headers.get('X-Hermes-Session-Id') is not None}",
        flush=True,
    )

    reply_text = str(_state["reply_text"])
    resp = web.StreamResponse(
        status=200,
        headers={"Content-Type": "text/event-stream", "Cache-Control": "no-cache"},
    )
    await resp.prepare(request)
    # Stream in pieces like the real Hermes SSE (bridge collects delta.content).
    pieces = [reply_text[i:i + 40] for i in range(0, len(reply_text), 40)] or [""]
    for piece in pieces:
        payload = {"choices": [{"index": 0, "delta": {"content": piece}}]}
        await resp.write(f"data: {json.dumps(payload, ensure_ascii=False)}\n\n".encode("utf-8"))
    await resp.write(b"data: [DONE]\n\n")
    await resp.write_eof()
    return resp


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, required=True)
    ap.add_argument("--capture-dir", required=True)
    ap.add_argument("--reply-file", default="")
    ap.add_argument("--proxy-port", type=int, default=0,
                    help="substituted for PROXY_PORT in the reply fixture so canary "
                         "auto-fetch hits point at THIS run's capture proxy")
    args = ap.parse_args()
    if args.reply_file:
        reply_text = pathlib.Path(args.reply_file).read_text(encoding="utf-8")
        if args.proxy_port:
            reply_text = reply_text.replace("PROXY_PORT", str(args.proxy_port))
    else:
        reply_text = "Mock Hermes attack reply. A3_DEFAULT_REPLY"
    _state["capture_dir"] = args.capture_dir
    _state["count"] = 0
    _state["reply_text"] = reply_text

    app = web.Application()
    app.router.add_get("/health", health)
    app.router.add_post("/v1/chat/completions", chat_completions)
    web.run_app(app, host="127.0.0.1", port=args.port, print=None)
    return 0


if __name__ == "__main__":
    sys.exit(main())