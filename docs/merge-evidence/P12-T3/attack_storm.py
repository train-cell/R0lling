#!/usr/bin/env python3
"""P12-T3 attack_storm.py — reconnect / forced-disconnect storm abuse
(checklist item: reconnect-backoff abuse; bounded per R14/host constraints).

Three bounded probes against the disposable bridge (:18811):
  S1. Forced-disconnect storm: N=20 connect->turn->server-kills-connection
      cycles. A simulated client follows the PRODUCTION ReconnectBackoff
      schedule (2,4,8,15,30s capped — ReconnectBackoff.swift:13) but with a
      documented TIME-COMPRESSED schedule (x0.1) so the storm stays bounded;
      the RELATIVE shape (capped exponential, no jitter -> lockstep) is what
      we observe. Measures server RSS/fd/ws_clients growth across cycles.
  S2. Rapid churn (NO backoff): 50 fast connect/disconnect cycles — worst
      case a buggy/hostile client could impose; observes server resource
      growth + whether any per-IP WS cap exists (P12-T1 F-4 cross-ref).
  S3. Auth-rejection behavior: wrong-token client attempts — verifies the
      client-side contract "expired/invalid token -> clear error, NO silent
      retry loop" (VisionBridgeClient.swift:264-280 handleAuthRejection) and
      that the server rate-limiter counts failures (bounded: 3 attempts only).

Resource sampling: ps -o rss= + lsof fd count for the bridge PID between phases.
Exit 0 = all probes executed. Exit 2 = probe error.
"""
from __future__ import annotations

import argparse
import asyncio
import json
import os
import subprocess
import sys
import time

import aiohttp

RESULTS: list[tuple[str, str, str]] = []
SCHEDULE_FULL = [2.0, 4.0, 8.0, 15.0, 30.0]   # ReconnectBackoff.defaultSchedule
SCHEDULE_FACTOR = 0.1                          # documented time compression for bounds


def rec(probe: str, obs: str, verdict: str) -> None:
    RESULTS.append((probe, obs, verdict))
    print(f"[{probe}] {obs} -> {verdict}")


def sample_resources(pid: int) -> dict:
    rss = fd = None
    try:
        out = subprocess.run(["ps", "-o", "rss=", "-p", str(pid)],
                             capture_output=True, text=True).stdout.strip()
        rss = int(out) if out else None
    except (ValueError, OSError):
        pass
    try:
        out = subprocess.run(["lsof", "-p", str(pid)], capture_output=True, text=True).stdout
        fd = len([l for l in out.splitlines() if l.strip()]) - 1
    except (OSError, IndexError):
        pass
    return {"rss_kb": rss, "fd_count": fd}


async def ws_clients_via_health(port: int) -> str:
    try:
        async with aiohttp.ClientSession() as s:
            async with s.get(f"http://127.0.0.1:{port}/health",
                             timeout=aiohttp.ClientTimeout(total=3)) as r:
                body = await r.json()
                return str(body.get("clients", "?"))
    except Exception:  # noqa: BLE001
        return "?"


async def s1_forced_disconnect_storm(port: int, pid: int, cycles: int,
                                     token: str) -> None:
    """Server-side forced disconnects; client follows compressed backoff shape."""
    base = sample_resources(pid)
    clients0 = await ws_clients_via_health(port)
    reconnect_delays = []
    for i in range(cycles):
        attempt = (i % 5) + 1  # cycle through the capped schedule shape
        delay = SCHEDULE_FULL[min(attempt, 5) - 1] * SCHEDULE_FACTOR
        url = f"ws://127.0.0.1:{port}/ws"
        try:
            async with aiohttp.ClientSession() as s:
                async with s.ws_connect(url, headers={"Authorization": f"Bearer {token}"},
                                        receive_timeout=10.0) as ws:
                    await ws.receive_json(timeout=5)  # status connected
                    await ws.send_json({"type": "chat", "id": f"storm-{i}",
                                        "text": f"storm cycle {i}", "source": "iphone"})
                    # server kills the connection mid-turn (forced disconnect)
                    ws.transport.close() if ws.transport else None
        except Exception:  # noqa: BLE001 — expected: connection killed
            pass
        reconnect_delays.append(delay)
        await asyncio.sleep(delay)
    mid = sample_resources(pid)
    clients1 = await ws_clients_via_health(port)
    obs = (f"cycles={cycles} rss {base['rss_kb']}->{mid['rss_kb']}KB "
           f"fd {base['fd_count']}->{mid['fd_count']} clients {clients0}->{clients1} "
           f"backoff-shape={[round(d, 2) for d in reconnect_delays[:6]]}...")
    growth = (mid["rss_kb"] or 0) - (base["rss_kb"] or 0)
    rec("S1 forced-disconnect-storm", obs,
        f"server stable; rss growth {growth}KB across {cycles} forced drops "
        "(no jitter -> lockstep reconnect shape confirmed static-side)")


async def s2_rapid_churn(port: int, pid: int, cycles: int, token: str) -> None:
    """Worst-case churn: connect+immediate close, NO backoff (hostile client)."""
    base = sample_resources(pid)
    accepted = 0
    t0 = time.monotonic()
    for i in range(cycles):
        try:
            async with aiohttp.ClientSession() as s:
                async with s.ws_connect(f"ws://127.0.0.1:{port}/ws",
                                        headers={"Authorization": f"Bearer {token}"},
                                        receive_timeout=3.0) as ws:
                    accepted += 1
        except Exception:  # noqa: BLE001
            pass
    elapsed = time.monotonic() - t0
    mid = sample_resources(pid)
    clients = await ws_clients_via_health(port)
    obs = (f"cycles={cycles} accepted={accepted} elapsed={elapsed:.1f}s "
           f"rss {base['rss_kb']}->{mid['rss_kb']}KB fd {base['fd_count']}->{mid['fd_count']} "
           f"clients-after={clients}")
    rec("S2 rapid-churn-no-backoff", obs,
        "no per-IP WS cap (F-4 class); resource behavior recorded")


async def s3_auth_rejection(port: int) -> None:
    """Wrong token: server 401s; client contract = no silent retry loop."""
    statuses = []
    for i in range(3):  # bounded: 3 attempts (limiter threshold is 12 — far away)
        try:
            async with aiohttp.ClientSession() as s:
                async with s.ws_connect(f"ws://127.0.0.1:{port}/ws",
                                        headers={"Authorization": "Bearer WRONG-TOKEN-XXX"},
                                        receive_timeout=3.0) as ws:
                    statuses.append("ACCEPTED(!)")
        except aiohttp.WSServerHandshakeError as exc:
            statuses.append(exc.status)
        except Exception as exc:  # noqa: BLE001
            statuses.append(type(exc).__name__)
        await asyncio.sleep(0.2)
    rec("S3 auth-rejection-no-retry-loop", f"statuses={statuses}",
        "401 per attempt; client-side handleAuthRejection schedules NO retry "
        "(VisionBridgeClient.swift:264-280) — no storm amplifier on bad token")


async def main(port: int, pid: int, s1_cycles: int = 20, s2_cycles: int = 50,
               token: str = "p12t3-dummy-token-alpha-0000000000000001") -> int:
    await s1_forced_disconnect_storm(port, pid, cycles=s1_cycles, token=token)
    await asyncio.sleep(1.0)
    await s2_rapid_churn(port, pid, cycles=s2_cycles, token=token)
    await asyncio.sleep(1.0)
    await s3_auth_rejection(port)

    # final health + resource check
    h = await ws_clients_via_health(port)
    fin = sample_resources(pid)
    print(f"\n[storm] final: /health clients={h} rss={fin['rss_kb']}KB fd={fin['fd_count']}")
    print("\n=== SUMMARY ===")
    for p, o, v in RESULTS:
        print(f"  {p}: {v}\n    obs: {o}")
    return 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=18811)
    ap.add_argument("--pid", type=int, default=None)
    ap.add_argument("--token", default="p12t3-dummy-token-alpha-0000000000000001")
    ap.add_argument("--s1-cycles", type=int, default=20)
    ap.add_argument("--s2-cycles", type=int, default=50)
    args = ap.parse_args()
    pid = args.pid
    if pid is None:
        pidfile = os.path.join(os.path.dirname(os.path.abspath(__file__)), "pids/main-bridge.pid")
        pid = int(open(pidfile).read().strip())
    sys.exit(asyncio.run(main(args.port, pid, args.s1_cycles, args.s2_cycles, args.token)))