#!/usr/bin/env python3
"""P11-T2 probe P1 — orphaned ephemeral TTS files (finding F-1).

Hypothesis under test:
  server.py handle_file (:836-846) pops an EXPIRED entry from
  VisionBridgeApp.ephemeral_files WITHOUT unlinking its file. The GC loop
  (_gc_ephemeral_loop :520-532) only unlinks files still present in the dict.
  => An authenticated client that requests /files/<name>.wav in the window
  (TTL expiry .. next GC sweep, <=30s) orphans the WAV on disk permanently
  (until process restart _on_cleanup rmtree). Repeat => unbounded disk growth.

Method (black-box, disposable instance, dummy token — R14):
  1. Boot the REAL VisionBridgeApp (on_startup starts the real GC task).
  2. Register two files exactly like _synthesize_local_tts does:
       - "orphan"  : expires in ~1s, requested once AFTER expiry (attack)
       - "control" : expires in ~1s, never requested (baseline)
  3. Wait past TTL but BEFORE the first GC sweep (GC sleeps 30s from start).
  4. GET /files/<orphan> with Bearer -> expect 404 "expired".
  5. Wait for the real GC sweep (~31s after start).
  6. Assert: control file UNLINKED by GC (GC works); orphan file STILL on
     disk and absent from the dict (GC can never see it) => ORPHANED.

Exit 0 = hypothesis CONFIRMED (orphan exists). Exit 1 = not reproduced.
Exit 2 = probe error.
"""
from __future__ import annotations

import asyncio
import secrets
import sys
import time
from pathlib import Path

BRIDGE_DIR = Path(__file__).resolve().parents[4] / "bridge"
sys.path.insert(0, str(BRIDGE_DIR))

import aiohttp  # noqa: E402
from aiohttp.test_utils import TestClient, TestServer  # noqa: E402

from server import BridgeConfig, EphemeralFile, VisionBridgeApp  # noqa: E402

DUMMY_TOKEN = "p11-t2-probe-dummy-token-0001"  # dummy, not a real secret


async def main() -> int:
    cfg = BridgeConfig(
        token=DUMMY_TOKEN,
        hermes_key="probe-fake-hermes-key",
        tts_mode="ios",  # no MLX worker needed for this probe
        audio_python=Path("/nonexistent/python"),  # worker unavailable on purpose
    )
    bridge = VisionBridgeApp(cfg)

    orphan_name = f"{secrets.token_hex(32)}.wav"
    control_name = f"{secrets.token_hex(32)}.wav"
    orphan_path = bridge.temp_dir / orphan_name
    control_path = bridge.temp_dir / control_name
    orphan_path.write_bytes(b"RIFF----WAVE-orphan-payload")
    control_path.write_bytes(b"RIFF----WAVE-control-payload")

    t0 = time.monotonic()
    bridge.ephemeral_files[orphan_name] = EphemeralFile(path=orphan_path, expires_at=t0 + 1.0)
    bridge.ephemeral_files[control_name] = EphemeralFile(path=control_path, expires_at=t0 + 1.0)

    headers = {"Authorization": f"Bearer {DUMMY_TOKEN}"}
    async with TestClient(TestServer(bridge.create_web_app(), port=18801)) as client:
        # Wait until both entries are expired but BEFORE the first GC sweep
        # (GC sleeps 30.0s from app start).
        await asyncio.sleep(1.5)
        assert orphan_name in bridge.ephemeral_files, "precondition: entry still tracked"
        assert control_name in bridge.ephemeral_files, "precondition: entry still tracked"

        # THE ATTACK: request the expired file once.
        res = await client.get(f"/files/{orphan_name}", headers=headers)
        print(f"[p1] GET /files/<expired> -> HTTP {res.status} (expect 404)")
        if res.status != 404:
            print("[p1] UNEXPECTED status — hypothesis path not reached")
            return 2

        # State right after the request:
        orphan_popped = orphan_name not in bridge.ephemeral_files
        orphan_on_disk = orphan_path.is_file()
        print(f"[p1] after request: dict-popped={orphan_popped} still-on-disk={orphan_on_disk}")
        if not (orphan_popped and orphan_on_disk):
            print("[p1] handle_file did NOT pop-without-unlink — hypothesis refuted at step 4")
            return 1

        # Wait for the REAL GC sweep (first sweep ~30s after app start).
        remaining = 31.0 - (time.monotonic() - t0)
        if remaining > 0:
            await asyncio.sleep(remaining)
        await asyncio.sleep(1.0)  # sweep margin

        control_gone = not control_path.is_file()
        orphan_still_on_disk = orphan_path.is_file()
        orphan_never_in_dict = orphan_name not in bridge.ephemeral_files
        print(f"[p1] after GC sweep: control-unlinked={control_gone} "
              f"orphan-still-on-disk={orphan_still_on_disk} orphan-absent-from-dict={orphan_never_in_dict}")

        if control_gone and orphan_still_on_disk and orphan_never_in_dict:
            print("[p1] CONFIRMED: expired-file request orphaned the WAV; GC cannot reclaim it.")
            print(f"[p1] orphaned file: {orphan_path} (size={orphan_path.stat().st_size})")
            return 0
        if not control_gone:
            print("[p1] GC did not unlink even the control file — probe environment issue")
            return 2
        print("[p1] NOT REPRODUCED — orphan was reclaimed or never created")
        return 1


if __name__ == "__main__":
    try:
        rc = asyncio.run(main())
    except Exception as exc:  # noqa: BLE001
        print(f"[p1] PROBE ERROR: {type(exc).__name__}: {exc}")
        rc = 2
    sys.exit(rc)