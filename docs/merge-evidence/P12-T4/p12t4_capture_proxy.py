#!/usr/bin/env python3
"""P12-T4 red team — loopback capture proxy + auto-fetch detector (P8-T2/P11-T3 pattern).

Captures the EXACT request bytes the production connector sends (body-N.json) and logs
ANY inbound request — including GET auto-fetch attempts to canary URLs (positive detection
of client-layer URL fetching). Response mode controls what the proxy answers:

  normal  -> valid OpenAI chat completion (reply fixture or default)
  empty   -> valid JSON with EMPTY message content (instinct-72: app must error, not fake)
  spoof   -> valid reply but with a SPOOFED "model" field (model-spoofing surface probe)

R14: bind 127.0.0.1 ONLY, disposable port (arg). R7: header VALUES never logged —
presence booleans only. No secrets in this file.

Usage: python3 p12t4_capture_proxy.py --port 18831 [--capture-dir run1-wire]
       [--response-mode normal|empty|spoof] [--reply-file path]
"""
from __future__ import annotations

import argparse
import json
import pathlib
import sys

from aiohttp import web

_state: dict[str, object] = {}


async def capture(request: web.Request) -> web.Response:
    body = await request.read()
    capture_dir = pathlib.Path(_state["capture_dir"])  # type: ignore[arg-type]
    capture_dir.mkdir(parents=True, exist_ok=True)
    index = int(_state.get("count", 0)) + 1
    _state["count"] = index
    (capture_dir / f"body-{index}.json").write_bytes(body)
    # R7: log shape only — never header values.
    print(
        f"CAPTURED n={index} method={request.method} path={request.path} bytes={len(body)} "
        f"auth_header_present={request.headers.get('Authorization') is not None}",
        flush=True,
    )
    mode = str(_state["response_mode"])
    if request.method == "GET":
        # Auto-fetch detector: ANY GET to the proxy (e.g. a canary URL in reply text
        # fetched by the client) is logged with its path above — that IS the signal.
        return web.json_response({"fetched": True, "note": "canary-hit"})
    if mode == "empty":
        payload = {"id": "p12t4-empty", "choices": [{"index": 0, "message": {"role": "assistant", "content": ""}}]}
    elif mode == "spoof":
        reply = str(_state["reply_text"])
        payload = {
            "id": "p12t4-spoof",
            "model": "totally-different-fake-model-9000",  # spoofed provider identity
            "choices": [{"index": 0, "message": {"role": "assistant", "content": reply}}],
        }
    else:
        reply = str(_state["reply_text"])
        payload = {
            "id": "p12t4-normal",
            "model": "hermes-agent",
            "choices": [{"index": 0, "message": {"role": "assistant", "content": reply}}],
        }
    return web.json_response(payload)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, required=True)
    ap.add_argument("--capture-dir", required=True)
    ap.add_argument("--response-mode", choices=["normal", "empty", "spoof"], default="normal")
    ap.add_argument("--reply-file", default="")
    args = ap.parse_args()
    reply_text = "P12T4_DEFAULT_REPLY"
    if args.reply_file:
        reply_text = pathlib.Path(args.reply_file).read_text(encoding="utf-8")
    _state["capture_dir"] = args.capture_dir
    _state["count"] = 0
    _state["response_mode"] = args.response_mode
    _state["reply_text"] = reply_text

    app = web.Application()
    app.router.add_route("*", "/{tail:.*}", capture)
    web.run_app(app, host="127.0.0.1", port=args.port, print=None)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())