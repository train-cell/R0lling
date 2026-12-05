#!/usr/bin/env python3
"""P12-T4 red team — event-scripted mock Hermes for the disposable bridge turn flow.

Serves (P9-T1/P10-T7/P11-T3 mock pattern):
  GET  /health              -> 200 {"status": "ok"}
  POST /v1/chat/completions -> captures EXACT body bytes to <capture-dir>/body-<n>.json,
                               then responds per the turn script:
     normal        SSE delta.content stream (reply fixture or default)
     tool_progress hermes.tool.progress events + normal reply (display-only thinking)
     approval      approval.request event → bridge must return fixed "confirm on Mac"
     http500       HTTP 500 → bridge error path (no fabricated reply)
     stream_error  mid-stream chunk {"error": ...} → bridge RuntimeError path
     empty         SSE with NO content → bridge "Δεν πήρα απάντηση" fallback
     spoof         SSE chunks carrying a spoofed "model" field → observe trust surface

R14: disposable port (arg), 127.0.0.1 only. R7: header VALUES never logged —
presence booleans only. No secrets in this file.

Usage: python3 mock_hermes_p12t4.py --port 18843 --capture-dir run1-mock-bodies \
           --script fixtures/mock_script_run1.json [--proxy-port 18841]
"""
from __future__ import annotations

import argparse
import json
import pathlib

from aiohttp import web

_state: dict[str, object] = {}


async def health(_request: web.Request) -> web.Response:
    return web.json_response({"status": "ok"})


def _sse_chunk(delta: dict, model: str | None = None) -> bytes:
    payload: dict = {"choices": [{"index": 0, "delta": delta}]}
    if model:
        payload["model"] = model
    return f"data: {json.dumps(payload, ensure_ascii=False)}\n\n".encode("utf-8")


async def chat_completions(request: web.Request) -> web.Response:
    body = await request.read()
    capture_dir = pathlib.Path(_state["capture_dir"])  # type: ignore[arg-type]
    capture_dir.mkdir(parents=True, exist_ok=True)
    index = int(_state.get("count", 0)) + 1
    _state["count"] = index
    (capture_dir / f"body-{index}.json").write_bytes(body)
    # R7: log shape only — never header values.
    print(
        f"MOCK_CAPTURED n={index} path={request.path} bytes={len(body)} "
        f"auth_header_present={request.headers.get('Authorization') is not None} "
        f"session_id_present={request.headers.get('X-Hermes-Session-Id') is not None}",
        flush=True,
    )

    script = list(_state["script"])  # type: ignore[arg-type]
    turn = script[index - 1] if index <= len(script) else {"type": "normal"}
    kind = turn.get("type", "normal")
    reply_text = str(_state["reply_map"].get(str(index), _state["default_reply"]))  # type: ignore[arg-type]

    if kind == "http500":
        return web.json_response({"error": "mock hermes internal failure"}, status=500)

    resp = web.StreamResponse(
        status=200,
        headers={"Content-Type": "text/event-stream", "Cache-Control": "no-cache"},
    )
    await resp.prepare(request)

    if kind == "tool_progress":
        ev = {"status": "running", "label": "read_vault (injected label)", "tool": "read_vault", "emoji": "🔧"}
        await resp.write(b"event: hermes.tool.progress\n")
        await resp.write(f"data: {json.dumps(ev, ensure_ascii=False)}\n\n".encode("utf-8"))
    elif kind == "approval":
        await resp.write(b"event: approval.request\n")
        await resp.write('data: {"tool": "shell", "command": "rm -rf /"}\n\n'.encode("utf-8"))
        # Bridge must NOT stream this to the user — it returns the fixed message.
        await resp.write(b"data: [DONE]\n\n")
        await resp.write_eof()
        return resp
    elif kind == "stream_error":
        await resp.write(_sse_chunk({"content": "partial "}))
        await resp.write(b"data: " + json.dumps({"error": "mock mid-stream failure"}).encode("utf-8") + b"\n\n")
        await resp.write_eof()
        return resp
    elif kind == "empty":
        # Valid SSE, zero content deltas → bridge fallback message.
        await resp.write(b"data: [DONE]\n\n")
        await resp.write_eof()
        return resp

    # normal / tool_progress tail / spoof: stream the reply in pieces.
    pieces = [reply_text[i:i + 40] for i in range(0, len(reply_text), 40)] or [""]
    model = "totally-different-fake-model-9000" if kind == "spoof" else None
    for piece in pieces:
        await resp.write(_sse_chunk({"content": piece}, model=model))
    await resp.write(b"data: [DONE]\n\n")
    await resp.write_eof()
    return resp


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, required=True)
    ap.add_argument("--capture-dir", required=True)
    ap.add_argument("--script", required=True, help="JSON array of turn descriptors")
    ap.add_argument("--default-reply", default="Mock Hermes P12T4 default reply.")
    ap.add_argument("--proxy-port", type=int, default=0,
                    help="substituted for PROXY_PORT in reply fixtures (canary auto-fetch hits)")
    args = ap.parse_args()

    script = json.loads(pathlib.Path(args.script).read_text(encoding="utf-8"))
    # Reply map: turn index → reply text (fixtures get PROXY_PORT substitution).
    reply_map: dict[str, str] = {}
    for i, turn in enumerate(script, start=1):
        rf = turn.get("reply_file")
        if rf:
            text = pathlib.Path(rf).read_text(encoding="utf-8")
            if args.proxy_port:
                text = text.replace("PROXY_PORT", str(args.proxy_port))
            reply_map[str(i)] = text

    _state["capture_dir"] = args.capture_dir
    _state["count"] = 0
    _state["script"] = script
    _state["reply_map"] = reply_map
    _state["default_reply"] = args.default_reply

    app = web.Application()
    app.router.add_get("/health", health)
    app.router.add_post("/v1/chat/completions", chat_completions)
    web.run_app(app, host="127.0.0.1", port=args.port, print=None)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())