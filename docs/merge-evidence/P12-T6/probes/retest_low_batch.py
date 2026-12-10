#!/usr/bin/env python3
"""P12-T6 G4 retest — LOW batch spot checks (F-2, F-6, F-11, F-4, F-3).

Original probes: P11-T2 p2 matrix (B1/B2 health, A6/C2 origin, E-series limiter) +
P12-T1 attack_http/attack_ws (item 2 token-log, item 3 origin, item 8 flood) +
P12-T3 storm S3 (wrong-token behavior). All confirmed pre-fix; this retest pins
the P12-T6 fixes on a LIVE disposable instance (:18864, R14).

Order matters: F-3 (limiter trip) runs LAST so its blocked state cannot poison
the earlier checks. All tokens dummies (R7); log greps use the dummy value only.

  F-2  unauth /health → {"status":"ok"} ONLY; Bearer → rich payload
  F-6  GET /activity?token=<DUMMY> → 401 AND token value ABSENT from the bridge
       access log while [REDACTED] IS present on that request line
  F-11 /token Origin http://127.0.0.1:<foreign-port> → 403; serving-port Origin
       → 200; WS foreign-port localhost Origin + token → 403; serving-port → OK
  F-4  9th concurrent WS (cap 8/IP) → 429
  F-3  12 wrong tokens → blocked (429 on the next wrong attempt); CORRECT token
       while blocked → 200 (fairness fix: limiter gates only unproven attempts)

Exit 0 = all retests PASS. Exit 1 = any FAIL. Exit 2 = probe error.
"""
from __future__ import annotations

import argparse
import asyncio
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

import aiohttp

PR = Path(__file__).resolve().parent
ROOT = PR.parents[3]
TOK = "p12t6-dummy-low-token-0000000000000000003"
RESULTS: list[tuple[str, str, bool]] = []


def relaunch(port: int) -> bool:
    pidfile = PR / "pids" / "low-bridge.pid"
    try:
        pid = int(pidfile.read_text().strip())
        os.kill(pid, signal.SIGTERM)
        time.sleep(1.5)
    except (OSError, ValueError):
        return False
    env = dict(os.environ)
    env["VISION_BRIDGE_TOKEN"] = TOK
    env["API_SERVER_KEY"] = "p12t6-dummy-hermes-key"
    env["HERMES_API_URL"] = "http://127.0.0.1:18862"
    logf = open(PR / "run-low-bridge-restart.log", "wb")
    proc = subprocess.Popen(
        [str(ROOT / "bridge/.venv/bin/python"), str(ROOT / "bridge/server.py"),
         "--port", str(port), "--tts-mode", "ios"],
        env=env, stdout=logf, stderr=subprocess.STDOUT, start_new_session=True)
    pidfile.write_text(str(proc.pid))
    return True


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


def rec(probe: str, obs: str, ok: bool) -> None:
    RESULTS.append((probe, obs, ok))
    print(f"[{probe}] {obs} -> {'PASS' if ok else 'FAIL'}", flush=True)


async def main(host: str, port: int) -> int:
    base = f"http://{host}:{port}"
    auth = {"Authorization": f"Bearer {TOK}"}

    async with aiohttp.ClientSession() as s:
        # ── F-2: unauth /health minimal; auth rich ───────────────────────
        async with s.get(f"{base}/health") as r:
            j = await r.json()
            rec("F-2a unauth /health minimal", f"status={r.status} keys={sorted(j)} body={j}",
                r.status == 200 and j == {"status": "ok"})
        async with s.get(f"{base}/health", headers=auth) as r:
            j = await r.json()
            rec("F-2b auth /health rich", f"keys={sorted(j)}",
                "model" in j and "clients" in j and "hermes" in j)

        # ── F-6: ?token= never in the access log ─────────────────────────
        # Status is 401 on a fresh limiter (unproven attempt) or 429 if this IP
        # was blocked by an earlier probe run — BOTH are logged and BOTH must be
        # redacted; the retest contract is the LOG state, not the status code.
        async with s.get(f"{base}/activity", params={"token": TOK}) as r:
            status = r.status
        await asyncio.sleep(0.6)  # let the access-log line flush
        # Check EVERY low-bridge log (the F-3 restart switches the live process's
        # log file; across repeated probe runs the line may be in either).
        log_text = "\n".join(
            p.read_text(errors="replace") for p in sorted(PR.glob("run-low-bridge*.log"))
        )
        token_in_log = TOK in log_text
        redacted_in_log = "[REDACTED]" in log_text
        rec("F-6 ?token= access-log redaction",
            f"HTTP {status} token-in-log={token_in_log} redacted-present={redacted_in_log}",
            status in (401, 429) and not token_in_log and redacted_in_log)

        # ── F-11: origin port pinning ────────────────────────────────────
        async with s.get(f"{base}/token",
                         headers={"Host": f"127.0.0.1:{port}", "Origin": "http://127.0.0.1:54321"}) as r:
            rec("F-11a /token foreign-port origin", f"HTTP {r.status}", r.status == 403)
        async with s.get(f"{base}/token",
                         headers={"Host": f"127.0.0.1:{port}", "Origin": f"http://127.0.0.1:{port}"}) as r:
            rec("F-11b /token serving-port origin", f"HTTP {r.status}", r.status == 200)
        async with s.get(f"{base}/token", headers={"Host": f"127.0.0.1:{port}"}) as r:
            rec("F-11c /token no-origin native", f"HTTP {r.status}", r.status == 200)
        try:
            async with s.ws_connect(f"ws://{host}:{port}/ws",
                                    headers={**auth, "Host": f"127.0.0.1:{port}",
                                             "Origin": "http://localhost:9999"}) as ws:
                await ws.receive_json(timeout=3)
            rec("F-11d WS foreign-port origin", "ACCEPTED (unexpected)", False)
        except aiohttp.WSServerHandshakeError as exc:
            rec("F-11d WS foreign-port origin", f"REJECTED-{exc.status}", exc.status == 403)
        try:
            async with s.ws_connect(f"ws://{host}:{port}/ws",
                                    headers={**auth, "Host": f"127.0.0.1:{port}",
                                             "Origin": f"http://127.0.0.1:{port}"}) as ws:
                first = await ws.receive_json(timeout=3)
            rec("F-11e WS serving-port origin", f"first-frame={first.get('status')}",
                first.get("status") == "connected")
        except Exception as exc:  # noqa: BLE001
            rec("F-11e WS serving-port origin", f"ERROR {exc}", False)

        # ── F-4: per-IP WS connection cap ────────────────────────────────
        conns = []
        ninth_status = None
        try:
            for _ in range(8):  # MAX_WS_CLIENTS_PER_IP = 8
                ws = await s.ws_connect(f"ws://{host}:{port}/ws", headers=auth)
                await ws.receive_json(timeout=3)
                conns.append(ws)
            try:
                async with s.ws_connect(f"ws://{host}:{port}/ws", headers=auth) as ws:
                    await ws.receive_json(timeout=3)
                ninth_status = 200  # unexpectedly accepted
            except aiohttp.WSServerHandshakeError as exc:
                ninth_status = exc.status
        finally:
            for ws in conns:
                await ws.close()
        rec("F-4 WS per-IP conn cap", f"9th-conn status={ninth_status}", ninth_status == 429)

        # ── F-3: limiter fairness (LAST — trips the limiter) ─────────────
        # RESTART first for a FRESH limiter: the F-6 ?token= probe above already
        # consumed one failure slot (query tokens are unproven attempts by design),
        # which would shift the 12-failure threshold mid-assertion. Product behavior
        # under test is unchanged — only the probe's baseline state is reset.
        if not relaunch(port):
            rec("F-3 pre-restart", "relaunch failed", False)
            return 2
        if not await wait_health(port):
            rec("F-3 pre-restart", "health timeout after relaunch", False)
            return 2

        bad = {"Authorization": "Bearer wrong-token-xyz"}
        statuses = []
        for _ in range(12):
            async with s.get(f"{base}/activity", headers=bad) as r:
                statuses.append(r.status)
        all_401 = all(st == 401 for st in statuses)
        async with s.get(f"{base}/activity", headers=bad) as r:
            blocked_429 = r.status == 429
        async with s.get(f"{base}/activity", headers=auth) as r:
            correct_while_blocked = r.status
        rec("F-3a 12 wrong tokens → 401×12", f"statuses={set(statuses)}", all_401)
        rec("F-3b 13th wrong token → 429 (blocked)", f"HTTP {blocked_429}", blocked_429)
        rec("F-3c CORRECT token while blocked → 200", f"HTTP {correct_while_blocked}",
            correct_while_blocked == 200)

    passed = all(ok for _, _, ok in RESULTS)
    print("\n=== SUMMARY ===")
    for p, o, ok in RESULTS:
        print(f"  {'PASS' if ok else 'FAIL'} {p}: {o}")
    return 0 if passed else 1


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=18864)
    args = ap.parse_args()
    try:
        sys.exit(asyncio.run(main(args.host, args.port)))
    except Exception as exc:  # noqa: BLE001
        print(f"PROBE ERROR: {type(exc).__name__}: {exc}")
        import traceback

        traceback.print_exc()
        sys.exit(2)
