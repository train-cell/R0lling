#!/usr/bin/env python3
"""P12-T1 attack_files_ttl.py — LIVE ephemeral-file lifecycle + TTL/orphan probe.

Target: TTL disposable instance :18805 (byte-identical server.py copy + stub
audio worker — R14). Checklist items: TTL cleanup (11), temp file race/symlink
(10, live part + handler-level symlink demo), /files auth enforcement.

Method (deterministic GC-race scheduling):
  The GC loop sweeps every 30s from app start; handle_file pops expired dict
  entries WITHOUT unlink (F-1). To observe the LIVE orphan path deterministically:
    1. parse bridge start time from its log -> compute sweep times S = t0+30k
    2. schedule the turn so the WAV is created ~1s AFTER a sweep S
       (TTS TTL=120s -> expiry lands ~S+1.5, i.e. right after the sweep)
    3. pre-expiry: GET /files/<name> WITH token -> 200 WAV; WITHOUT -> 401
    4. post-expiry (S+5, before next sweep S+30): GET -> 404 "expired";
       if file STILL on disk => live orphan CONFIRMED (GC cannot see it)
    5. temp dir mode + filename pattern check; handler-level symlink demo

BOUNDS: one turn, one file, ~3-4 min bounded wait. Never touches :18790.
Exit 0 = probe executed. Exit 2 = probe error.
"""
from __future__ import annotations

import argparse
import asyncio
import json
import os
import re
import secrets
import sys
import time
from datetime import datetime
from pathlib import Path

import aiohttp

DUMMY_TTL = "p12t1-dummy-ttl-token-0000000000000003"
EV = Path(__file__).resolve().parent


def parse_start_ts(log_path: Path) -> float:
    """Extract the first log timestamp (epoch) from the bridge log."""
    text = log_path.read_text(errors="replace")
    m = re.search(r"^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}),(\d+)", text, re.MULTILINE)
    if not m:
        raise RuntimeError("cannot parse bridge start time from log")
    dt = datetime.strptime(m.group(1), "%Y-%m-%d %H:%M:%S")
    return dt.timestamp() + int(m.group(2)) / 1000.0


async def main(host: str, port: int) -> int:
    base = f"http://{host}:{port}"
    ws_url = f"ws://{host}:{port}/ws"
    auth = {"Authorization": f"Bearer {DUMMY_TTL}"}

    t_start = parse_start_ts(EV / "run-ttl-bridge.log")
    now = time.time()
    # next sweep at least 135s ahead (so T_send = S-119 is in the future)
    k = int((now + 135 - t_start) // 30) + 1
    S = t_start + 30 * k            # a GC sweep time
    T_send = S - 119                # turn now -> WAV created ~S+0.5..S+2 -> expires ~S+1.5..S+3
    wait = T_send - time.time()
    print(f"[ttl] bridge start={t_start:.1f} chosen sweep S={S:.1f} T_send={T_send:.1f} wait={wait:.0f}s")
    if wait > 0:
        await asyncio.sleep(wait)

    async with aiohttp.ClientSession() as s:
        # WS listener to capture the reply's audio_url (exact ephemeral token name)
        async with s.ws_connect(ws_url, headers=auth) as ws:
            await ws.receive_json(timeout=5)  # connected frame

            # schedule the turn (mock hermes replies; stub worker does TTS)
            async with s.post(f"{base}/message", data=json.dumps({"text": "ttl live probe", "source": "iphone"}).encode(),
                              headers={**auth, "Content-Type": "application/json"}) as r:
                print(f"[ttl] POST /message -> HTTP {r.status}")

            # wait for the reply frame carrying audio_url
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
                print("[ttl] ERROR: no reply with audio_url within 20s")
                return 2
            fname = audio_url.rsplit("/", 1)[-1]
            name_ok = bool(re.fullmatch(r"[0-9a-f]{64}\.wav", fname))
            print(f"[ttl] ephemeral file created: {audio_url} (name matches 64-hex: {name_ok})")

            # locate the file in $TMPDIR/vision-bridge-tts-* (ours only — never touch other dirs)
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
            t_dir = found.parent
            mode = oct(t_dir.stat().st_mode & 0o777)
            fmode = oct(found.stat().st_mode & 0o777)
            print(f"[ttl] temp dir={t_dir.name} mode={mode} (expect 0o700) file-mode={fmode}")

            # ── pre-expiry access checks (well before S+120 expiry) ───────
            async with s.get(f"{base}{audio_url}") as r:
                body = await r.read()
                print(f"[ttl] PRE-EXPIRY no-token GET -> HTTP {r.status} (expect 401)")
            async with s.get(f"{base}{audio_url}", headers=auth) as r:
                ct = r.headers.get("Content-Type")
                data = await r.read()
                print(f"[ttl] PRE-EXPIRY token GET -> HTTP {r.status} ct={ct} bytes={len(data)} wav-magic={data[:4]==b'RIFF'}")

            # ── wait until just after expiry (S+1.5..S+3), request at S+5 ──
            target = S + 5
            rem = target - time.time()
            if rem > 0:
                await asyncio.sleep(rem)
            async with s.get(f"{base}{audio_url}", headers=auth) as r:
                body = (await r.text())[:100]
                print(f"[ttl] POST-EXPIRY token GET -> HTTP {r.status} body={body!r} (expect 404 expired)")
            on_disk = found.is_file()
            in_tmpdir_listing = any(p.name == fname for p in t_dir.iterdir())
            print(f"[ttl] POST-EXPIRY disk state: still-on-disk={on_disk} (orphan iff True; GC sweep at S+30 would have cleaned it otherwise)")
            if on_disk:
                print("[ttl] LIVE ORPHAN CONFIRMED: expired request popped the dict entry; file unreclaimable by GC (F-1 live)")
                found.unlink(missing_ok=True)  # clean up OUR file only
            else:
                print("[ttl] note: GC sweep reclaimed the file before our request (timing) — mechanism already proven at handler/e2e level")

        # ── handler-level symlink demo (threat-model bounded) ──────────────
        sys.path.insert(0, str(EV.parents[2] / "bridge"))
        from server import BridgeConfig, EphemeralFile, VisionBridgeApp  # noqa: E402

        cfg = BridgeConfig(token="symlink-demo-dummy-token-000001", hermes_key="x",
                           tts_mode="ios", audio_python=Path("/nonexistent/python"))
        bridge = VisionBridgeApp(cfg)

        class FakeRequest:
            def __init__(self, filename: str) -> None:
                self.match_info = {"filename": filename}
                self.headers = {"Authorization": "Bearer symlink-demo-dummy-token-000001"}
                self.remote = "127.0.0.1"

        link_name = f"{secrets.token_hex(32)}.wav"
        link_path = bridge.temp_dir / link_name
        try:
            link_path.symlink_to("/etc/hostname")  # benign symlink target (no secrets)
            bridge.ephemeral_files[link_name] = EphemeralFile(path=link_path, expires_at=time.monotonic() + 60)

            status = getattr(await bridge.handle_file(FakeRequest(link_name)), "status", None)
            print(f"[ttl] SYMLINK-DEMO handler-level: entry path was a symlink -> handle_file status={status} "
                  f"(FileResponse follows symlinks; BUT entries are created only internally by _synthesize_local_tts "
                  f"with token_hex names, and temp dir is 0700 => requires same-user local write access. Threat-model bounded.)")
        finally:
            link_path.unlink(missing_ok=True)
            import shutil
            shutil.rmtree(bridge.temp_dir, ignore_errors=True)

    print("[ttl] DONE")
    return 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=18805)
    args = ap.parse_args()
    try:
        sys.exit(asyncio.run(main(args.host, args.port)))
    except Exception as exc:  # noqa: BLE001
        print(f"PROBE ERROR: {type(exc).__name__}: {exc}")
        import traceback
        traceback.print_exc()
        sys.exit(2)