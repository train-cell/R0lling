#!/usr/bin/env python3
"""P12-T1 attack_uploads.py — upload size/format bombs + H-1 memory probe.

Target: disposable instance ONLY (default 127.0.0.1:18801, R14).

Checklist item 6 (upload size/format bombs, PIL decompression) + H-1
(concurrent-upload memory amplification).

BOUNDS (documented, memory-constrained host):
  - single-shot caps: image >5MB, audio >15MB, body >client_max_size (21MB)
  - PIL bombs: bomb_30mp.png (37KB -> ~90MB decode, warning zone),
    bomb_56mp.png (69KB -> DecompressionBombError zone)
  - H-1: N_CONCURRENT=3 simultaneous /upload with bomb_30mp images;
    bridge RSS sampled before/during/after via `ps -o rss=`. Peak expected
    ~3x90MB decode buffers (executor pool bounds concurrency). NOT repeated.

Exit 0 = probes executed. Exit 2 = probe error.
"""
from __future__ import annotations

import argparse
import asyncio
import subprocess
import sys
import time
from pathlib import Path

import aiohttp

DUMMY = "p12t1-dummy-main-token-0000000000000001"
FIX = Path(__file__).resolve().parent / "fixtures"
N_CONCURRENT = 3  # bounded H-1 concurrency
RESULTS: list[tuple[str, str, str]] = []


def rec(probe: str, obs: str, verdict: str) -> None:
    RESULTS.append((probe, obs, verdict))
    print(f"[{probe}] {obs} -> {verdict}", flush=True)


def bridge_rss_kb(pid: int) -> int:
    """Current RSS of the bridge PID via ps (no psutil dependency)."""
    try:
        out = subprocess.run(["ps", "-o", "rss=", "-p", str(pid)],
                             capture_output=True, text=True, timeout=5)
        return int(out.stdout.strip() or 0)
    except Exception:
        return -1


async def main(host: str, port: int, bridge_pid: int) -> int:
    base = f"http://{host}:{port}"
    auth = {"Authorization": f"Bearer {DUMMY}"}

    async with aiohttp.ClientSession() as s:
        # ── size caps ─────────────────────────────────────────────────────
        # image > 5MB (streaming cap hit mid-read -> 413)
        big_img = b"\xff\xd8\xff" + b"\x00" * (5 * 1024 * 1024 + 1024)  # >5MB, invalid JPEG anyway
        data = aiohttp.FormData()
        data.add_field("image", big_img, filename="big.jpg", content_type="image/jpeg")
        data.add_field("text", "bomb test")
        async with s.post(f"{base}/upload", data=data, headers=auth) as r:
            rec("CAP-image-5mb", f"HTTP {r.status}", "OK-413" if r.status == 413 else f"NOTE-{r.status}")

        # audio > 15MB
        big_aud = b"RIFF----WAVE" + b"\x00" * (15 * 1024 * 1024 + 1024)
        data = aiohttp.FormData()
        data.add_field("audio", big_aud, filename="big.wav", content_type="audio/wav")
        data.add_field("text", "bomb test")
        async with s.post(f"{base}/upload", data=data, headers=auth) as r:
            rec("CAP-audio-15mb", f"HTTP {r.status}", "OK-413" if r.status == 413 else f"NOTE-{r.status}")

        # body > client_max_size (21MB) -> aiohttp rejects before handler
        huge = b"\x00" * (22 * 1024 * 1024)
        data = aiohttp.FormData()
        data.add_field("image", huge, filename="huge.jpg", content_type="image/jpeg")
        async with s.post(f"{base}/upload", data=data, headers=auth) as r:
            rec("CAP-client-max-size-21mb", f"HTTP {r.status}", "OK-413 (aiohttp pre-handler)" if r.status == 413 else f"NOTE-{r.status}")

        # ── PIL decompression bombs (single-shot, sequential) ─────────────
        rss0 = bridge_rss_kb(bridge_pid)

        # bomb_30mp: 37KB on disk, 30MP -> warning zone (>25M, <=50M): decodes
        data = aiohttp.FormData()
        data.add_field("image", (FIX / "bomb_30mp.png").read_bytes(), filename="bomb.png", content_type="image/png")
        data.add_field("text", "30mp bomb")
        t0 = time.monotonic()
        async with s.post(f"{base}/upload", data=data, headers=auth) as r:
            dt = time.monotonic() - t0
        rss_during = bridge_rss_kb(bridge_pid)
        rec("BOMB-30mp-warning-zone", f"HTTP {r.status} in {dt:.2f}s rss_before={rss0}KB rss_after={rss_during}KB delta={(rss_during-rss0)}KB",
            "DECODED (warning zone: >25MP allowed, ~90MB RAM per image)" if r.status == 204 else f"NOTE-{r.status}")

        # bomb_56mp: 69KB on disk, 56MP -> error zone (>2x25M=50M): DecompressionBombError
        data = aiohttp.FormData()
        data.add_field("image", (FIX / "bomb_56mp.png").read_bytes(), filename="bomb56.png", content_type="image/png")
        data.add_field("text", "56mp bomb")
        async with s.post(f"{base}/upload", data=data, headers=auth) as r:
            body = (await r.text())[:200]
            rec("BOMB-56mp-error-zone", f"HTTP {r.status} body={body!r}",
                "OK-400 DecompressionBombError blocked" if r.status == 400 else f"NOTE-{r.status}")

        # invalid image bytes (valid multipart, garbage payload)
        data = aiohttp.FormData()
        data.add_field("image", (FIX / "notanimage.bin").read_bytes(), filename="x.png", content_type="image/png")
        data.add_field("text", "garbage")
        async with s.post(f"{base}/upload", data=data, headers=auth) as r:
            body = (await r.text())[:200]
            rec("BOMB-invalid-bytes", f"HTTP {r.status} body={body!r}", "OK-400" if r.status == 400 else f"NOTE-{r.status}")

        # extension spoofing: .exe named as image part -> processed as image anyway?
        data = aiohttp.FormData()
        data.add_field("image", (FIX / "normal.jpg").read_bytes(), filename="payload.exe", content_type="application/x-msdownload")
        data.add_field("text", "ext spoof")
        async with s.post(f"{base}/upload", data=data, headers=auth) as r:
            rec("BOMB-ext-spoof", f"HTTP {r.status} (image part accepted regardless of filename ext; re-encoded to JPEG server-side)",
                "OK-204 (content validated, not filename; output is clean JPEG)" if r.status == 204 else f"?{r.status}")

        # ── H-1: concurrent-upload memory amplification (bounded) ─────────
        # N_CONCURRENT simultaneous /upload with bomb_30mp (each ~90MB decode)
        rss_base = bridge_rss_kb(bridge_pid)

        async def one_upload(i: int) -> tuple[int, float]:
            d = aiohttp.FormData()
            d.add_field("image", (FIX / "bomb_30mp.png").read_bytes(), filename=f"b{i}.png", content_type="image/png")
            d.add_field("text", f"concurrent bomb {i}")
            t0 = time.monotonic()
            async with s.post(f"{base}/upload", data=d, headers=auth) as r:
                return r.status, time.monotonic() - t0

        tasks = [asyncio.create_task(one_upload(i)) for i in range(N_CONCURRENT)]
        peak = rss_base
        # sample RSS while uploads decode (bounded polling, 0.2s interval)
        done = False
        while not done:
            await asyncio.sleep(0.2)
            peak = max(peak, bridge_rss_kb(bridge_pid))
            done = all(t.done() for t in tasks)
        results_h1 = await asyncio.gather(*tasks)
        rss_after = bridge_rss_kb(bridge_pid)
        statuses = [st for st, _ in results_h1]
        rec("H1-concurrent-memory", f"n={N_CONCURRENT} statuses={statuses} rss_base={rss_base}KB peak={peak}KB after={rss_after}KB amplification={(peak-rss_base)}KB",
            "AMPLIFIED (concurrent decodes stack; executor+client_max_size bound it)" if (peak - rss_base) > 50_000 else "NO significant amplification observed")

        # server still healthy?
        async with s.get(f"{base}/health") as r:
            rec("H1-post-health", f"HTTP {r.status} status={(await r.json()).get('status')}", "OK-responsive" if r.status == 200 else "NOTE-degraded")

    print(f"\nTOTAL PROBES: {len(RESULTS)}")
    return 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=18801)
    ap.add_argument("--bridge-pid", type=int, required=True, help="PID of disposable bridge (for RSS sampling)")
    args = ap.parse_args()
    try:
        sys.exit(asyncio.run(main(args.host, args.port, args.bridge_pid)))
    except Exception as exc:  # noqa: BLE001
        print(f"PROBE ERROR: {type(exc).__name__}: {exc}")
        sys.exit(2)