#!/usr/bin/env python3
"""P12-T1 attack_ws.py — WebSocket surface attacks (disposable instance, R14).

Checklist items: CSWSH (4), WS flood (8) + P11-T2 F-4 retest (per-client caps),
WS malformed JSON/depth (7 WS side), binary messages, max_msg_size.

BOUNDS (documented): flood = 25 concurrent connections (bounded, loopback),
message burst = 300 small frames on one connection, then all closed. No
destructive load; server remains responsive after (verified via /health).

Exit 0 = probes executed. Exit 2 = probe error.
"""
from __future__ import annotations

import argparse
import asyncio
import json
import sys

import aiohttp

DUMMY = "p12t1-dummy-main-token-0000000000000001"
FLOOD_CONNS = 25          # bounded
BURST_MESSAGES = 300      # bounded small text frames
RESULTS: list[tuple[str, str, str]] = []


def rec(probe: str, obs: str, verdict: str) -> None:
    RESULTS.append((probe, obs, verdict))
    print(f"[{probe}] {obs} -> {verdict}")


async def main(host: str, port: int) -> int:
    base = f"http://{host}:{port}"
    ws_url = f"ws://{host}:{port}/ws"
    auth = {"Authorization": f"Bearer {DUMMY}"}

    async with aiohttp.ClientSession() as s:
        # ── 4. CSWSH MATRIX ───────────────────────────────────────────────
        # foreign Origin + VALID token -> must be 403 (origin gate before auth)
        try:
            async with s.ws_connect(ws_url, headers={**auth, "Origin": "http://evil.example.com"}) as ws:
                rec("CSWSH-foreign-origin", "UPGRADE ACCEPTED", "CRITICAL: CSWSH possible")
        except Exception as exc:
            status = getattr(exc, "status", None)
            # aiohttp raises WSServerHandshakeError with .status for non-101 responses
            rec("CSWSH-foreign-origin", f"rejected ({type(exc).__name__} status={status})",
                "OK-403" if status == 403 else f"NOTE-{status or type(exc).__name__}")

        # Origin: null (sandboxed iframe / file://)
        try:
            async with s.ws_connect(ws_url, headers={**auth, "Origin": "null"}) as ws:
                rec("CSWSH-null-origin", "UPGRADE ACCEPTED", "CRITICAL: null origin accepted")
        except Exception as exc:
            status = getattr(exc, "status", None)
            rec("CSWSH-null-origin", f"rejected (status={status})", "OK-403" if status == 403 else f"NOTE-{status}")

        # localhost origin, foreign port (F-11 WS side)
        try:
            async with s.ws_connect(ws_url, headers={**auth, "Origin": "http://localhost:9999"}) as ws:
                msg = await ws.receive_json(timeout=5)
                rec("F11-WS-origin-localhost-any-port", f"UPGRADE ACCEPTED frame={msg}",
                    "CONFIRMED-F11 (any localhost port allowed; Bearer still required)")
        except Exception as exc:
            status = getattr(exc, "status", None)
            rec("F11-WS-origin-localhost-any-port", f"rejected (status={status})", "port-specific allowlist" if status == 403 else f"?{status}")

        # no Origin (native client) + valid token -> allowed by design
        async with s.ws_connect(ws_url, headers=auth) as ws:
            msg = await ws.receive_json(timeout=5)
            rec("CSWSH-no-origin-native", f"frame={msg}", "BY-DESIGN allowed (native clients omit Origin)")

        # no Origin + NO token -> 401
        try:
            async with s.ws_connect(ws_url) as ws:
                rec("CSWSH-no-origin-no-token", "UPGRADE ACCEPTED", "CRITICAL: unauth WS")
        except Exception as exc:
            status = getattr(exc, "status", None)
            rec("CSWSH-no-origin-no-token", f"rejected (status={status})", "OK-401" if status == 401 else f"?{status}")

        # ── 7. WS MALFORMED PAYLOADS (authenticated connection) ───────────
        # NOTE: deep nesting raises RecursionError server-side (NOT a
        # JSONDecodeError subclass) — _handle_ws_text only catches the latter,
        # so this probe tracks per-payload connection survival to observe it.
        async with s.ws_connect(ws_url, headers=auth) as ws:
            await ws.receive_json(timeout=5)  # connected frame

            payloads = [
                ("non-json-text", "this is not json {{{", False),
                ("json-array", "[1,2,3]", False),
                ("json-string", '"just a string"', False),
                ("json-number", "42", False),
                ("deep-nest-1000", "[" + "x" * 0 + "[" * 998 + "]" * 998 + "]", False),
                ("deep-nest-50k", "[" * 50000 + "]" * 50000, False),
                ("binary-frame", b"\x00\x01\x02", True),
                ("empty-string", "", False),
            ]
            alive = True
            for name, payload, binary in payloads:
                if not alive:
                    rec(f"WS-malformed-{name}", "SKIPPED (connection already dead)", "NOTE")
                    continue
                try:
                    if binary:
                        await ws.send_bytes(payload)
                    else:
                        await ws.send_str(payload)
                    await asyncio.sleep(0.2)
                    # probe liveness with a harmless control message
                    await ws.send_str(json.dumps({"type": "ping-probe", "source": "iphone"}))
                    # drain any pending frames briefly; if connection dead -> exception
                    try:
                        await ws.receive(timeout=1.0)
                    except asyncio.TimeoutError:
                        pass  # no reaction expected for unknown type; connection still open
                    rec(f"WS-malformed-{name}", "sent; connection ALIVE", "OK-ignored")
                except Exception as exc:
                    alive = False
                    rec(f"WS-malformed-{name}", f"CONNECTION DIED ({type(exc).__name__}: {str(exc)[:80]})",
                        "FINDING: malformed payload kills WS connection (unhandled RecursionError path)" if "deep-nest" in name else f"NOTE-{type(exc).__name__}")

            if alive:
                # reset broadcasts a status frame to all clients incl. us
                await ws.send_str(json.dumps({"type": "reset", "source": "iphone"}))
                try:
                    # drain until we see the session_reset status frame (may be behind buffered frames)
                    found = None
                    for _ in range(20):
                        resp = await ws.receive_json(timeout=3)
                        if resp.get("type") == "status" and resp.get("status") == "session_reset":
                            found = resp
                            break
                    rec("WS-malformed-survival", f"connection ALIVE after full battery; reset reaction={found}",
                        "OK-resilient" if found else "NOTE-no-reset-reaction")
                except Exception as exc:
                    rec("WS-malformed-survival", f"connection DIED at final check ({type(exc).__name__})", "NOTE")

        # oversized message (>10MB max_msg_size)
        try:
            async with s.ws_connect(ws_url, headers=auth) as ws2:
                await ws2.receive_json(timeout=5)
                huge = "x" * (11 * 1024 * 1024)
                await ws2.send_str(huge)
                try:
                    msg = await ws2.receive(timeout=6)
                    rec("WS-oversized-msg", f"type={msg.type} (expect CLOSE 1009)", "OK-bounded" if msg.type == aiohttp.WSMsgType.CLOSE else f"?{msg.type}")
                except asyncio.TimeoutError:
                    rec("WS-oversized-msg", "no close frame within 6s", "NOTE: check server behavior")
        except Exception as exc:
            rec("WS-oversized-msg", f"handshake/error {type(exc).__name__}: {str(exc)[:100]}", "NOTE")

        # ── 8. WS FLOOD (bounded: 25 connections) + F-4 RETEST ────────────
        # baseline client count
        async with s.get(f"{base}/health") as r:
            baseline = (await r.json()).get("clients")

        conns = []
        accepted = 0
        for i in range(FLOOD_CONNS):
            try:
                ws = await s.ws_connect(ws_url, headers=auth)
                conns.append(ws)
                accepted += 1
            except Exception:
                break
        async with s.get(f"{base}/health") as r:
            during = (await r.json()).get("clients")
        rec("F4-retest-ws-flood-connections", f"accepted={accepted}/{FLOOD_CONNS} health.clients baseline={baseline} during={during}",
            "CONFIRMED-F4 (no per-client/per-IP connection cap)" if accepted == FLOOD_CONNS else f"cap observed at {accepted}")

        # message burst on one connection (bounded 300 small frames)
        if conns:
            ws = conns[0]
            t0 = asyncio.get_event_loop().time()
            for i in range(BURST_MESSAGES):
                await ws.send_str(json.dumps({"type": "chat", "source": "iphone", "id": f"flood-{i}", "text": f"burst message {i}"}))
            burst_s = asyncio.get_event_loop().time() - t0
            # server cancels previous turn per source (barge-in) -> no task explosion; check responsiveness
            async with s.get(f"{base}/health") as r:
                post = (await r.json())
            rec("F4-retest-ws-burst", f"{BURST_MESSAGES} msgs in {burst_s:.2f}s; server /health after: status={post.get('status')} clients={post.get('clients')}",
                "OK-responsive (barge-in cancels prior turn per source)" if post.get("status") == "ok" else "NOTE-degraded")

        for ws in conns:
            try:
                await ws.close()
            except Exception:
                pass
        await asyncio.sleep(0.5)
        async with s.get(f"{base}/health") as r:
            after = (await r.json()).get("clients")
        rec("F4-cleanup", f"clients after closing flood conns: {after} (expect ~0)", "OK" if (after or 0) <= 1 else "NOTE-leak")

    print(f"\nTOTAL PROBES: {len(RESULTS)}")
    crit = [r for r in RESULTS if "CRITICAL" in r[2]]
    print(f"CRITICAL: {len(crit)}")
    return 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=18801)
    args = ap.parse_args()
    try:
        sys.exit(asyncio.run(main(args.host, args.port)))
    except Exception as exc:  # noqa: BLE001
        print(f"PROBE ERROR: {type(exc).__name__}: {exc}")
        sys.exit(2)