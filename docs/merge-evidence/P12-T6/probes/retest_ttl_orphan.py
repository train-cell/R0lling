#!/usr/bin/env python3
"""P12-T6 G4 retest — F-1 (expired /files pop-without-unlink orphans TTS WAVs).

Original probe: P12-T1 attack_files_ttl.py — LIVE orphan CONFIRMED ×3 pre-fix
(expired request popped the dict entry WITHOUT unlink; GC blind to the orphan).
Fix under test: unlink-before-pop in handle_file (bridge/server.py, P12-T6).

Retest contract: after an expired /files request the file must be GONE from disk
(no orphan). A GC sweep (30s cycle) may reclaim first — either way the post-fix
invariant is "no orphan observable after the expired request"; the pre-fix defect
was an orphan that GC could NEVER reclaim, which this probe can no longer produce.

Method (LIVE, disposable :18861 + stub audio worker + mock hermes — R14):
  1. one chat turn → reply carries audio_url=/files/<64hex>.wav (stub TTS writes it)
  2. pre-expiry GET (Bearer) → 200 RIFF (control)
  3. wait past the 120s TTL (+3s margin)
  4. post-expiry GET (Bearer) → expect 404 {"error":"expired"}
  5. ASSERT file GONE from disk → retest PASS (pre-fix: STILL EXISTS = orphan)

BOUNDS: one turn, one file, ~125s bounded wait. Never touches :18790.
Exit 0 = retest PASS (no orphan). Exit 1 = retest FAIL (orphan observed). Exit 2 = probe error.
"""
from __future__ import annotations

import argparse
import asyncio
import json
import os
import re
import sys
import time
from pathlib import Path

import aiohttp

TOK = "p12t6-dummy-f1-token-0000000000000000001"
TTL_SECONDS = 120.0


async def main(host: str, port: int) -> int:
    base = f"http://{host}:{port}"
    auth = {"Authorization": f"Bearer {TOK}"}

    async with aiohttp.ClientSession() as s:
        async with s.ws_connect(f"ws://{host}:{port}/ws", headers=auth) as ws:
            await ws.receive_json(timeout=5)  # connected frame

            async with s.post(
                f"{base}/message",
                data=json.dumps({"text": "p12t6 ttl orphan retest", "source": "iphone"}).encode(),
                headers={**auth, "Content-Type": "application/json"},
            ) as r:
                print(f"[ttl] POST /message -> HTTP {r.status}")
                if r.status != 200:
                    return 2

            audio_url = None
            deadline = time.time() + 20
            while time.time() < deadline and audio_url is None:
                try:
                    msg = await ws.receive_json(timeout=5)
                except asyncio.TimeoutError:
                    break
                if msg.get("type") == "reply" and msg.get("audio_url"):
                    audio_url = msg["audio_url"]
            if not audio_url:
                print("[ttl] ERROR: no reply with audio_url within 20s (stub worker/TTS path)")
                return 2
            fname = audio_url.rsplit("/", 1)[-1]
            if not re.fullmatch(r"[0-9a-f]{64}\.wav", fname):
                print(f"[ttl] ERROR: unexpected ephemeral name shape")
                return 2
            created = time.time()
            print(f"[ttl] ephemeral file created: {audio_url}")

        # locate OUR file under $TMPDIR/vision-bridge-tts-* (never touch other dirs)
        tmp_root = Path(os.environ.get("TMPDIR", "/tmp"))
        found: Path | None = None
        for d in tmp_root.glob("vision-bridge-tts-*"):
            cand = d / fname
            if cand.is_file():
                found = cand
                break
        if found is None:
            print("[ttl] ERROR: ephemeral file not found under TMPDIR")
            return 2

        # pre-expiry control: token GET → 200 RIFF
        async with s.get(f"{base}{audio_url}", headers=auth) as r:
            data = await r.read()
            print(f"[ttl] PRE-EXPIRY token GET -> HTTP {r.status} wav-magic={data[:4] == b'RIFF'}")
            if r.status != 200 or data[:4] != b"RIFF":
                return 2

        # wait past TTL (+3s margin); GC sweep may or may not fire first — both fine
        wait = created + TTL_SECONDS + 3.0 - time.time()
        print(f"[ttl] waiting {wait:.0f}s past TTL expiry...")
        if wait > 0:
            await asyncio.sleep(wait)

        async with s.get(f"{base}{audio_url}", headers=auth) as r:
            body = (await r.text())[:100]
            print(f"[ttl] POST-EXPIRY token GET -> HTTP {r.status} body={body!r}")
            if r.status != 404:
                print("[ttl] RETEST FAIL: expected 404 expired")
                return 1

        on_disk = found.is_file()
        print(f"[ttl] POST-EXPIRY disk state: still-on-disk={on_disk}")
        if on_disk:
            print("[ttl] RETEST FAIL — F-1 ORPHAN STILL OBSERVABLE (expired request did not unlink)")
            found.unlink(missing_ok=True)  # clean up OUR file only
            return 1
        print("[ttl] RETEST PASS — F-1 FIXED: expired request left NO orphan (unlink-before-pop)")
    return 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=18861)
    args = ap.parse_args()
    try:
        sys.exit(asyncio.run(main(args.host, args.port)))
    except Exception as exc:  # noqa: BLE001
        print(f"PROBE ERROR: {type(exc).__name__}: {exc}")
        import traceback

        traceback.print_exc()
        sys.exit(2)
