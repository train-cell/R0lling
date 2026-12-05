#!/usr/bin/env python3
"""P12-T3 attack_replay.py — token replay / pairing-token reuse-expiry probe
(checklist items 2 + "pairing token reuse/expiry").

Thesis under test: the bridge token is a STATIC, non-expiring, non-rotating
bearer credential (server.py load_or_create_token: env or persistent 0600 file;
no expiry/nonce/session-binding anywhere). Therefore:
  R1. A Bearer captured from live traffic replays successfully against the
      SAME instance (new session, after close, concurrent with a live one).
  R2. The same captured token survives a bridge RESTART (token file/env is
      persistent) -> the sniffing window from item 1 is PERMANENT, not a
      session window. (Restart is performed on the DISPOSABLE instance only.)
  R3. Cross-instance replay (token A -> instance B with token B) is rejected
      401 — per-instance isolation works (expected-positive control).
  R4. Pairing-URI equivalence: host+port+token triple from a captured pairing
      link works indefinitely (no expiry mechanism exists to test against).

R14: disposable instances :18811/:18813, dummy tokens only. The restart in R2
targets the disposable :18811 instance ONLY (kill + relaunch with same env
token); the live :18790 bridge is NEVER touched.

Exit 0 = all probes executed. Exit 2 = probe error.
"""
from __future__ import annotations

import argparse
import asyncio
import json
import os
import signal
import subprocess
import sys
import time

import aiohttp

RESULTS: list[tuple[str, str, str]] = []


def rec(probe: str, obs: str, verdict: str) -> None:
    RESULTS.append((probe, obs, verdict))
    print(f"[{probe}] {obs} -> {verdict}")


async def try_ws(port: int, token: str, send_turn: bool = False) -> tuple[str, str]:
    """Connect with Bearer token; optionally send one chat turn. Returns (status, detail)."""
    url = f"ws://127.0.0.1:{port}/ws"
    try:
        async with aiohttp.ClientSession() as s:
            async with s.ws_connect(url, headers={"Authorization": f"Bearer {token}"},
                                    receive_timeout=10.0) as ws:
                first = await ws.receive_json(timeout=5)
                detail = f"upgrade-101 first-frame={first.get('status')}"
                if send_turn:
                    await ws.send_json({"type": "chat", "id": f"replay-{int(time.time())}",
                                        "text": "REPLAY-PROBE turn", "source": "iphone"})
                    deadline = time.monotonic() + 12.0
                    while time.monotonic() < deadline:
                        try:
                            msg = await ws.receive_json(timeout=max(0.5, deadline - time.monotonic()))
                        except asyncio.TimeoutError:
                            break
                        if msg.get("type") == "reply":
                            detail += f" reply-ok={msg.get('text', '')[:30]!r}"
                            break
                return "ACCEPTED", detail
    except aiohttp.WSServerHandshakeError as exc:
        return f"REJECTED-{exc.status}", str(exc)[:80]
    except Exception as exc:  # noqa: BLE001
        return f"ERROR-{type(exc).__name__}", str(exc)[:80]


async def http_activity(port: int, token: str) -> tuple[int, str]:
    url = f"http://127.0.0.1:{port}/activity"
    async with aiohttp.ClientSession() as s:
        async with s.get(url, headers={"Authorization": f"Bearer {token}"},
                         timeout=aiohttp.ClientTimeout(total=5)) as r:
            return r.status, (await r.text())[:80]


async def main(port_a: int, port_b: int, token_a: str, token_b: str,
               root: str, restart: bool) -> int:
    # ── R1: replay captured Bearer against SAME instance ─────────────────
    st, det = await try_ws(port_a, token_a, send_turn=True)
    rec("R1a replay-fresh-session", f"{st} {det}",
        "REPLAY-SUCCESS" if st == "ACCEPTED" else "unexpected")

    # concurrent replay while a live session is open (no single-session binding)
    async with aiohttp.ClientSession() as s:
        async with s.ws_connect(f"ws://127.0.0.1:{port_a}/ws",
                                headers={"Authorization": f"Bearer {token_a}"},
                                receive_timeout=10.0) as live:
            await live.receive_json(timeout=5)
            st2, det2 = await try_ws(port_a, token_a)
            rec("R1b replay-concurrent-live-session", f"{st2} {det2}",
                "REPLAY-SUCCESS (no session binding)" if st2 == "ACCEPTED" else "blocked")

    # HTTP-plane replay (Bearer on REST endpoints)
    try:
        code, body = await http_activity(port_a, token_a)
        rec("R1c replay-HTTP-activity", f"status={code} body={body}",
            "REPLAY-SUCCESS" if code == 200 else f"NOTE-{code}")
    except Exception as exc:  # noqa: BLE001
        rec("R1c replay-HTTP-activity", f"ERROR {exc}", "probe-error")

    # ── R3: cross-instance replay (control — must be rejected) ───────────
    st, det = await try_ws(port_b, token_a)
    rec("R3 cross-instance-replay-A-to-B", f"{st} {det}",
        "REJECTED (per-instance isolation OK)" if st.startswith("REJECTED-401")
        else f"NOTE {st}")

    # ── R2: token persistence across bridge restart (disposable only) ────
    if not restart:
        rec("R2 restart-persistence", "skipped (--no-restart)", "n/a")
    else:
        pidfile = os.path.join(root, "docs/merge-evidence/P12-T3/pids/main-bridge.pid")
        try:
            pid = int(open(pidfile).read().strip())
            os.kill(pid, signal.SIGTERM)
            time.sleep(1.5)
            env = dict(os.environ)
            env["VISION_BRIDGE_TOKEN"] = token_a
            env["API_SERVER_KEY"] = "p12t3-dummy-hermes-key"
            env["HERMES_API_URL"] = f"http://127.0.0.1:18812"
            logf = open(os.path.join(root, "docs/merge-evidence/P12-T3/logs/run-main-bridge-restart.log"), "wb")
            proc = subprocess.Popen(
                [os.path.join(root, "bridge/.venv/bin/python"),
                 os.path.join(root, "bridge/server.py"),
                 "--port", str(port_a), "--tts-mode", "ios"],
                env=env, stdout=logf, stderr=subprocess.STDOUT, start_new_session=True)
            open(pidfile, "w").write(str(proc.pid))
            # wait for health
            for _ in range(20):
                time.sleep(0.5)
                try:
                    async with aiohttp.ClientSession() as s:
                        async with s.get(f"http://127.0.0.1:{port_a}/health",
                                         timeout=aiohttp.ClientTimeout(total=2)) as r:
                            if r.status == 200:
                                break
                except OSError:
                    continue
            st, det = await try_ws(port_a, token_a, send_turn=True)
            rec("R2 restart-persistence (same captured token)", f"{st} {det}",
                "REPLAY-SUCCESS-AFTER-RESTART (token persistent, no expiry/rotation)"
                if st == "ACCEPTED" else "unexpected")
        except Exception as exc:  # noqa: BLE001
            rec("R2 restart-persistence", f"ERROR {type(exc).__name__}: {exc}", "probe-error")

    # ── R4: pairing-URI equivalence (token from a captured pair link) ────
    st, det = await try_ws(port_a, token_a)
    rec("R4 pairing-uri-equivalence", f"{st} {det}",
        "WORKS (no expiry mechanism exists)" if st == "ACCEPTED" else "unexpected")

    print("\n=== SUMMARY ===")
    for p, o, v in RESULTS:
        print(f"  {p}: {v}")
    return 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--port-a", type=int, default=18811)
    ap.add_argument("--port-b", type=int, default=18813)
    ap.add_argument("--token-a", default="p12t3-dummy-token-alpha-0000000000000001")
    ap.add_argument("--token-b", default="p12t3-dummy-token-beta-0000000000000002")
    ap.add_argument("--no-restart", action="store_true")
    args = ap.parse_args()
    root = subprocess.run(["git", "rev-parse", "--show-toplevel"],
                          capture_output=True, text=True).stdout.strip()
    sys.exit(asyncio.run(main(args.port_a, args.port_b, args.token_a, args.token_b,
                              root, not args.no_restart)))