#!/usr/bin/env python3
"""P12-T5 probe — F-1 re-confirm (orphaned ephemeral TTS files), FRESH run.

Same mechanism as P11-T2 probe p1 (read-only reuse of its design; this file is
independent, different port + payloads per G4), re-run against the CURRENT
bridge/server.py to re-confirm the finding state for P12-T5.

Hypothesis: handle_file pops an EXPIRED entry from ephemeral_files WITHOUT
unlinking its file; the GC loop only reclaims files still in the dict => an
authenticated request to /files/<expired>.wav orphans the WAV until restart.

Disposable instance, dummy token, port 18811 (R14; :18790 NEVER touched).
Exit 0 = F-1 CONFIRMED · Exit 1 = not reproduced · Exit 2 = probe error.
"""
from __future__ import annotations

import asyncio
import secrets
import sys
import time
from pathlib import Path

BRIDGE_DIR = Path(__file__).resolve().parents[3] / "bridge"  # docs/merge-evidence/P12-T5/<file> → repo root
sys.path.insert(0, str(BRIDGE_DIR))

from aiohttp.test_utils import TestClient, TestServer  # noqa: E402

from server import BridgeConfig, EphemeralFile, VisionBridgeApp  # noqa: E402

DUMMY_TOKEN = "p12-t5-f1-reconfirm-dummy-0002"  # dummy, not a real secret (R7)
PROBE_PORT = 18811


async def main() -> int:
    cfg = BridgeConfig(
        token=DUMMY_TOKEN,
        hermes_key="probe-fake-hermes-key",
        tts_mode="ios",  # no MLX worker needed
        audio_python=Path("/nonexistent/python"),  # worker unavailable on purpose
    )
    bridge = VisionBridgeApp(cfg)

    orphan_name = f"{secrets.token_hex(32)}.wav"
    control_name = f"{secrets.token_hex(32)}.wav"
    orphan_path = bridge.temp_dir / orphan_name
    control_path = bridge.temp_dir / control_name
    orphan_path.write_bytes(b"RIFF----WAVE-p12t5-f1-reconfirm-orphan")
    control_path.write_bytes(b"RIFF----WAVE-p12t5-f1-reconfirm-control")

    t0 = time.monotonic()
    bridge.ephemeral_files[orphan_name] = EphemeralFile(path=orphan_path, expires_at=t0 + 1.0)
    bridge.ephemeral_files[control_name] = EphemeralFile(path=control_path, expires_at=t0 + 1.0)

    headers = {"Authorization": f"Bearer {DUMMY_TOKEN}"}
    async with TestClient(TestServer(bridge.create_web_app(), port=PROBE_PORT)) as client:
        await asyncio.sleep(1.5)  # past TTL, before first GC sweep (30s)
        assert orphan_name in bridge.ephemeral_files and control_name in bridge.ephemeral_files

        res = await client.get(f"/files/{orphan_name}", headers=headers)
        print(f"[f1] GET /files/<expired> -> HTTP {res.status} (expect 404)")
        if res.status != 404:
            print("[f1] UNEXPECTED status — hypothesis path not reached")
            return 2

        orphan_popped = orphan_name not in bridge.ephemeral_files
        orphan_on_disk = orphan_path.is_file()
        print(f"[f1] after request: dict-popped={orphan_popped} still-on-disk={orphan_on_disk}")
        if not (orphan_popped and orphan_on_disk):
            print("[f1] handle_file did NOT pop-without-unlink — F-1 possibly FIXED; re-verify source")
            return 1

        remaining = 31.0 - (time.monotonic() - t0)
        if remaining > 0:
            await asyncio.sleep(remaining)
        await asyncio.sleep(1.0)

        control_gone = not control_path.is_file()
        orphan_still_on_disk = orphan_path.is_file()
        orphan_never_in_dict = orphan_name not in bridge.ephemeral_files
        print(f"[f1] after GC sweep: control-unlinked={control_gone} "
              f"orphan-still-on-disk={orphan_still_on_disk} orphan-absent-from-dict={orphan_never_in_dict}")

        if control_gone and orphan_still_on_disk and orphan_never_in_dict:
            print("[f1] CONFIRMED: F-1 still open — expired-file request orphaned the WAV; GC cannot reclaim it.")
            print(f"[f1] orphaned file: {orphan_path} (size={orphan_path.stat().st_size})")
            return 0
        if not control_gone:
            print("[f1] GC did not unlink even the control file — probe environment issue")
            return 2
        print("[f1] NOT REPRODUCED — orphan was reclaimed or never created")
        return 1


if __name__ == "__main__":
    try:
        rc = asyncio.run(main())
    except Exception as exc:  # noqa: BLE001
        print(f"[f1] PROBE ERROR: {type(exc).__name__}: {exc}")
        rc = 2
    sys.exit(rc)