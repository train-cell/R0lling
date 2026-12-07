#!/usr/bin/env python3
"""P12-T6 G4 retest — F-P12T3-4 (static non-expiring bridge token → replay forever).

Original probe: P12-T3 attack_replay.py — R1a/R1b/R1c/R2/R4 ALL REPLAY-SUCCESS
pre-fix (static eternal bearer; survives restart; no expiry/rotation anywhere).
Fix under test: bridge token TTL + rotation (--token-ttl / --token-path, P12-T6).

Retest contract: a captured token must FAIL post-expiry (WS + HTTP planes), the
rotated token must work (re-pair flow via /token), and the restart dimension must
close in the secure direction (rotated token persists; old token stays dead).

Method (LIVE, disposable :18865 — FILE-managed token, --token-ttl 10, R14):
  R1 pre-expiry control: /token → tok_old; WS + /activity with tok_old → 200
  R2 wait past TTL (12s > ttl 10 → rotation fired once at t≈10)
  R3 replay tok_old: WS → REJECTED-401; /activity → 401      [REPLAY FAILS POST-EXPIRY]
  R4 /token → tok_new ≠ tok_old; WS + /activity with tok_new → 200
  R5 token file is v2 JSON (token==tok_new, expires_at future)
  R6 restart the disposable instance (same --token-path/--token-ttl):
     tok_new still works (rotated-token persistence), tok_old still rejected

Positive controls preserved (no regression): wrong/old token → 401 per attempt with
NO server-side amplification; the iOS client schedules no retry on auth rejection
(P5-T4 handleAuthRejection — unchanged, verified read-only; F-P12T3-6).

BOUNDS: one instance, ~25s bounded run + one restart. Never touches :18790.
Exit 0 = retest PASS. Exit 1 = retest FAIL. Exit 2 = probe error.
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
from pathlib import Path

import aiohttp

PR = Path(__file__).resolve().parent
ROOT = PR.parents[3]
TTL_SECONDS = 10.0
RESULTS: list[tuple[str, str, str, bool]] = []


def rec(probe: str, obs: str, verdict: str, ok: bool) -> None:
    RESULTS.append((probe, obs, verdict, ok))
    print(f"[{probe}] {obs} -> {verdict}", flush=True)


async def try_ws(port: int, token: str) -> tuple[str, str]:
    url = f"ws://127.0.0.1:{port}/ws"
    try:
        async with aiohttp.ClientSession() as s:
            async with s.ws_connect(url, headers={"Authorization": f"Bearer {token}"},
                                    receive_timeout=10.0) as ws:
                first = await ws.receive_json(timeout=5)
                return "ACCEPTED", f"upgrade-101 first-frame={first.get('status')}"
    except aiohttp.WSServerHandshakeError as exc:
        return f"REJECTED-{exc.status}", str(exc)[:80]
    except Exception as exc:  # noqa: BLE001
        return f"ERROR-{type(exc).__name__}", str(exc)[:80]


async def http_activity(port: int, token: str) -> tuple[int, str]:
    async with aiohttp.ClientSession() as s:
        async with s.get(f"http://127.0.0.1:{port}/activity",
                         headers={"Authorization": f"Bearer {token}"},
                         timeout=aiohttp.ClientTimeout(total=5)) as r:
            return r.status, (await r.text())[:60]


async def get_current_token(port: int) -> str | None:
    async with aiohttp.ClientSession() as s:
        async with s.get(f"http://127.0.0.1:{port}/token",
                         headers={"Host": f"127.0.0.1:{port}"},
                         timeout=aiohttp.ClientTimeout(total=5)) as r:
            if r.status != 200:
                return None
            return (await r.json()).get("token")


async def wait_health(port: int, timeout_s: float = 15.0) -> bool:
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        try:
            async with aiohttp.ClientSession() as s:
                async with s.get(f"http://127.0.0.1:{port}/health",
                                 timeout=aiohttp.ClientTimeout(total=2)) as r:
                    if r.status == 200:
                        return True
        except OSError:
            pass
        await asyncio.sleep(0.5)
    return False


def relaunch(port: int) -> bool:
    pidfile = PR / "pids" / "ttl-token-bridge.pid"
    try:
        pid = int(pidfile.read_text().strip())
        os.kill(pid, signal.SIGTERM)
        time.sleep(1.5)
    except (OSError, ValueError):
        return False
    env = dict(os.environ)
    env.pop("VISION_BRIDGE_TOKEN", None)  # file-managed token (TTL active)
    env["API_SERVER_KEY"] = "p12t6-dummy-hermes-key"
    env["HERMES_API_URL"] = "http://127.0.0.1:18862"
    logf = open(PR / "run-ttl-token-bridge-restart.log", "wb")
    proc = subprocess.Popen(
        [str(ROOT / "bridge/.venv/bin/python"), str(ROOT / "bridge/server.py"),
         "--port", str(port), "--tts-mode", "ios",
         "--token-path", str(PR / "tmp" / "token"), "--token-ttl", str(TTL_SECONDS)],
        env=env, stdout=logf, stderr=subprocess.STDOUT, start_new_session=True)
    pidfile.write_text(str(proc.pid))
    return True


async def main(port: int) -> int:
    token_file = PR / "tmp" / "token"

    # ── R1: pre-expiry control ────────────────────────────────────────────
    tok_old = await get_current_token(port)
    if not tok_old:
        print("[R1] ERROR: /token did not serve a token (loopback+Host required)")
        return 2
    st, det = await try_ws(port, tok_old)
    rec("R1a pre-expiry WS control", f"{st} {det}", "ACCEPTED (token valid pre-expiry)", st == "ACCEPTED")
    code, _ = await http_activity(port, tok_old)
    rec("R1b pre-expiry HTTP control", f"status={code}", "200 (token valid pre-expiry)", code == 200)
    if st != "ACCEPTED" or code != 200:
        return 1

    # ── R2: wait past TTL (rotation fires once at t≈ttl) ─────────────────
    await asyncio.sleep(TTL_SECONDS + 2.0)

    # ── R3: THE RETEST — replay the captured (now expired) token ─────────
    st, det = await try_ws(port, tok_old)
    rec("R3a replay-expired-token WS", f"{st} {det}",
        "REPLAY-FAILS-POST-EXPIRY (F-P12T3-4 fixed)" if st == "REJECTED-401" else f"UNEXPECTED {st}",
        st == "REJECTED-401")
    code, body = await http_activity(port, tok_old)
    rec("R3b replay-expired-token HTTP", f"status={code} body={body}",
        "REPLAY-FAILS-POST-EXPIRY" if code == 401 else f"UNEXPECTED {code}", code == 401)

    # ── R4: rotated token works (re-pair flow) ────────────────────────────
    tok_new = await get_current_token(port)
    rec("R4a rotated token served at /token", f"differs={tok_new != tok_old}",
        "rotation produced a new token" if tok_new and tok_new != tok_old else "UNEXPECTED",
        bool(tok_new) and tok_new != tok_old)
    if not tok_new:
        return 1
    st, det = await try_ws(port, tok_new)
    rec("R4b rotated-token WS", f"{st} {det}", "ACCEPTED (re-pair flow viable)", st == "ACCEPTED")
    code, _ = await http_activity(port, tok_new)
    rec("R4c rotated-token HTTP", f"status={code}", "200", code == 200)

    # ── R5: v2 token file refreshed ───────────────────────────────────────
    try:
        data = json.loads(token_file.read_text())
        ok_file = (data.get("token") == tok_new
                   and isinstance(data.get("expires_at"), (int, float))
                   and data["expires_at"] > time.time())
        rec("R5 token file v2 + future expiry", f"token-matches={data.get('token') == tok_new}",
            "v2 JSON persisted with future expires_at" if ok_file else "UNEXPECTED", ok_file)
    except (OSError, json.JSONDecodeError) as exc:
        rec("R5 token file v2", f"ERROR {exc}", "UNREADABLE", False)
        return 1

    # ── R6: restart dimension (secure direction) ──────────────────────────
    if not relaunch(port):
        rec("R6 restart", "ERROR: relaunch failed", "probe-error", False)
        return 2
    if not await wait_health(port):
        rec("R6 restart", "ERROR: health timeout after relaunch", "probe-error", False)
        return 2
    st, det = await try_ws(port, tok_new)
    rec("R6a rotated-token after restart", f"{st} {det}",
        "ACCEPTED (rotated token persists — v2 file reloaded)" if st == "ACCEPTED" else f"UNEXPECTED {st}",
        st == "ACCEPTED")
    st, det = await try_ws(port, tok_old)
    rec("R6b old-token after restart", f"{st} {det}",
        "REJECTED-401 (old token stays dead)" if st == "REJECTED-401" else f"UNEXPECTED {st}",
        st == "REJECTED-401")

    passed = all(ok for _, _, _, ok in RESULTS)
    print("\n=== SUMMARY ===")
    for p, o, v, ok in RESULTS:
        print(f"  {'PASS' if ok else 'FAIL'} {p}: {v}")
    return 0 if passed else 1


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=18865)
    args = ap.parse_args()
    try:
        sys.exit(asyncio.run(main(args.port)))
    except Exception as exc:  # noqa: BLE001
        print(f"PROBE ERROR: {type(exc).__name__}: {exc}")
        import traceback

        traceback.print_exc()
        sys.exit(2)
