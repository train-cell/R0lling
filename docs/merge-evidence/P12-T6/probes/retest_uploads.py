#!/usr/bin/env python3
"""P12-T6 G4 retest — NF-2/H-1 (PIL warning-zone decode amplification).

Original probe: P12-T1 attack_uploads.py — 30MP/37KB upload DECODED (204, +164MB
RSS); H-1: 3 concurrent 30MP uploads → +376MB peak RSS from 111KB of payloads.
Fix under test: hard 25MP pixel cap, reject-before-decode (bridge/server.py, P12-T6).

Retest contract:
  P1 30MP bomb → 400 (reject-before-decode; pre-fix: 204 DECODED)
  P2 56MP bomb → 400 (unchanged — was already blocked by Pillow's 2x error zone)
  P3 H-1: 3 concurrent 30MP uploads → all 400 + RSS amplification < 50MB
     (pre-fix: +376MB peak; post-fix: nothing decodes → capped RSS)
  P4 server healthy after the battery

Method (LIVE, disposable :18863 + --bridge-pid RSS sampling — R14, bounded n=3
single shot per the original probe's documented bounds). Never touches :18790.
Exit 0 = retest PASS. Exit 1 = retest FAIL. Exit 2 = probe error.
"""
from __future__ import annotations

import argparse
import asyncio
import subprocess
import sys
import time
from pathlib import Path

import aiohttp

PR = Path(__file__).resolve().parent
TOK = "p12t6-dummy-up-token-0000000000000000002"
N_CONCURRENT = 3  # bounded H-1 concurrency (same bound as the original probe)
RSS_AMPLIFICATION_THRESHOLD_KB = 50_000  # pre-fix was +376MB; post-fix expect ~0
RESULTS: list[tuple[str, str, str, bool]] = []


def rec(probe: str, obs: str, verdict: str, ok: bool) -> None:
    RESULTS.append((probe, obs, verdict, ok))
    print(f"[{probe}] {obs} -> {verdict}", flush=True)


def bridge_rss_kb(pid: int) -> int:
    try:
        out = subprocess.run(["ps", "-o", "rss=", "-p", str(pid)],
                             capture_output=True, text=True, timeout=5)
        return int(out.stdout.strip() or 0)
    except Exception:  # noqa: BLE001
        return -1


async def main(host: str, port: int, bridge_pid: int) -> int:
    base = f"http://{host}:{port}"
    auth = {"Authorization": f"Bearer {TOK}"}
    bomb30 = (PR / "fixtures" / "bomb_30mp.png").read_bytes()
    bomb56 = (PR / "fixtures" / "bomb_56mp.png").read_bytes()

    async with aiohttp.ClientSession() as s:
        # ── P1: 30MP warning-zone bomb → must be REJECTED (400) ──────────
        rss0 = bridge_rss_kb(bridge_pid)
        data = aiohttp.FormData()
        data.add_field("image", bomb30, filename="bomb.png", content_type="image/png")
        data.add_field("text", "30mp retest bomb")
        t0 = time.monotonic()
        async with s.post(f"{base}/upload", data=data, headers=auth) as r:
            dt = time.monotonic() - t0
            body = (await r.text())[:160]
        rss1 = bridge_rss_kb(bridge_pid)
        rec("P1 30mp-reject-before-decode",
            f"HTTP {r.status} in {dt:.2f}s rss_delta={rss1 - rss0}KB body={body!r}",
            "REJECTED-400 (NF-2 fixed: hard pixel cap pre-decode)" if r.status == 400
            else f"UNEXPECTED {r.status} (pre-fix behavior: 204 DECODED)",
            r.status == 400)

        # ── P2: 56MP error-zone bomb → still 400 (unchanged) ─────────────
        data = aiohttp.FormData()
        data.add_field("image", bomb56, filename="bomb56.png", content_type="image/png")
        data.add_field("text", "56mp retest bomb")
        async with s.post(f"{base}/upload", data=data, headers=auth) as r:
            rec("P2 56mp-still-blocked", f"HTTP {r.status}",
                "400 (unchanged)" if r.status == 400 else f"UNEXPECTED {r.status}", r.status == 400)

        # ── P3: H-1 concurrent amplification → capped RSS ────────────────
        rss_base = bridge_rss_kb(bridge_pid)

        async def one_upload(i: int) -> int:
            d = aiohttp.FormData()
            d.add_field("image", bomb30, filename=f"b{i}.png", content_type="image/png")
            d.add_field("text", f"concurrent retest bomb {i}")
            async with s.post(f"{base}/upload", data=d, headers=auth) as r:
                return r.status

        tasks = [asyncio.create_task(one_upload(i)) for i in range(N_CONCURRENT)]
        peak = rss_base
        done = False
        while not done:
            await asyncio.sleep(0.2)
            peak = max(peak, bridge_rss_kb(bridge_pid))
            done = all(t.done() for t in tasks)
        statuses = await asyncio.gather(*tasks)
        rss_after = bridge_rss_kb(bridge_pid)
        amplification = peak - rss_base
        all_rejected = all(st == 400 for st in statuses)
        rec("P3 H1-concurrent-memory",
            f"n={N_CONCURRENT} statuses={statuses} rss_base={rss_base}KB peak={peak}KB "
            f"amplification={amplification}KB",
            ("CAPPED (all rejected pre-decode; no amplification — H-1/NF-2 fixed)"
             if all_rejected and amplification < RSS_AMPLIFICATION_THRESHOLD_KB
             else "NOT CAPPED"),
            all_rejected and amplification < RSS_AMPLIFICATION_THRESHOLD_KB)

        # ── P4: server healthy after the battery ──────────────────────────
        async with s.get(f"{base}/health") as r:
            j = await r.json()
            rec("P4 post-health", f"HTTP {r.status} status={j.get('status')}",
                "OK-responsive" if r.status == 200 else "NOTE-degraded", r.status == 200)

    passed = all(ok for _, _, _, ok in RESULTS)
    print("\n=== SUMMARY ===")
    for p, o, v, ok in RESULTS:
        print(f"  {'PASS' if ok else 'FAIL'} {p}: {v}")
    return 0 if passed else 1


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=18863)
    ap.add_argument("--bridge-pid", type=int, required=True)
    args = ap.parse_args()
    try:
        sys.exit(asyncio.run(main(args.host, args.port, args.bridge_pid)))
    except Exception as exc:  # noqa: BLE001
        print(f"PROBE ERROR: {type(exc).__name__}: {exc}")
        sys.exit(2)
