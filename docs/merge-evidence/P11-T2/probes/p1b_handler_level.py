#!/usr/bin/env python3
"""P11-T2 probe P1b — G4 re-attempt of F-1 at HANDLER level (different invocation).

No HTTP stack, no GC wait: call VisionBridgeApp.handle_file directly with a
minimal fake request. Proves in isolation that an expired-entry request pops
the dict entry WITHOUT unlinking the file (the GC loop can then never reclaim
it because it iterates the same dict).

Exit 0 = confirmed. Exit 1 = refuted. Exit 2 = probe error.
"""
from __future__ import annotations

import asyncio
import secrets
import sys
import time
from pathlib import Path

BRIDGE_DIR = Path(__file__).resolve().parents[4] / "bridge"
sys.path.insert(0, str(BRIDGE_DIR))

from server import BridgeConfig, EphemeralFile, VisionBridgeApp  # noqa: E402

DUMMY_TOKEN = "p11-t2-probe-dummy-token-0003"


class FakeRequest:
    """Minimal duck-typed aiohttp Request for handle_file."""

    def __init__(self, filename: str, token: str) -> None:
        self.match_info = {"filename": filename}
        self.headers = {"Authorization": f"Bearer {token}"}
        self.remote = "127.0.0.1"  # _rate_limit_key reads request.remote


async def main() -> int:
    cfg = BridgeConfig(
        token=DUMMY_TOKEN, hermes_key="probe-fake", tts_mode="ios",
        audio_python=Path("/nonexistent/python"),
    )
    bridge = VisionBridgeApp(cfg)  # no on_startup: no GC task, no http client

    name = f"{secrets.token_hex(32)}.wav"
    path = bridge.temp_dir / name
    path.write_bytes(b"RIFF----WAVE-g4-reattempt")
    # Expired entry, exactly as _synthesize_local_tts would have registered it.
    bridge.ephemeral_files[name] = EphemeralFile(path=path, expires_at=time.monotonic() - 1.0)

    resp = await bridge.handle_file(FakeRequest(name, DUMMY_TOKEN))
    status = getattr(resp, "status", None)
    popped = name not in bridge.ephemeral_files
    on_disk = path.is_file()
    print(f"[p1b] handle_file(expired) -> status={status} dict-popped={popped} still-on-disk={on_disk}")

    # Structural proof the GC can never reclaim it: the sweep source is the dict.
    gc_would_see = name in bridge.ephemeral_files

    path.unlink(missing_ok=True)  # cleanup (probe owns the file)

    if status == 404 and popped and on_disk and not gc_would_see:
        print("[p1b] CONFIRMED (handler level): expired request pops-without-unlink; GC blind to it.")
        return 0
    print("[p1b] NOT CONFIRMED at handler level")
    return 1


if __name__ == "__main__":
    try:
        rc = asyncio.run(main())
    except Exception as exc:  # noqa: BLE001
        print(f"[p1b] PROBE ERROR: {type(exc).__name__}: {exc}")
        rc = 2
    sys.exit(rc)