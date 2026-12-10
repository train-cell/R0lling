#!/usr/bin/env python3
"""P12-T1 retest_p11t2.py — re-confirm P11-T2 open findings against LIVE bridge code.

Fresh implementations (not copies of P11-T2 probes) per G4 independence:
  R1. F-1 handler-level: expired /files/<name> request pops dict entry WITHOUT
      unlink (in-process VisionBridgeApp + fake request).
  R2. F-1 e2e GC-wait: real app + real GC task via TestClient (port 18811,
      fresh): orphan requested after expiry stays on disk past GC sweep while
      control file is reclaimed. ~35s bounded wait.
  R3. F-3 AuthRateLimiter FIFO eviction: fill max_ips table with fresh entries,
      record new failure -> oldest (blocked) IP evicted => IP-rotation attack
      can clear a legit client's block (unit-level, in-process).
  R4. F-6 live ?token= access-log leak: curl against the G4 disposable bridge
      (:18803, clean limiter) then grep its log for the dummy token.

Exit 0 = all retests executed (confirmations are findings, not failures).
Exit 2 = probe error.
"""
from __future__ import annotations

import asyncio
import re
import secrets
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]          # repo root
BRIDGE_DIR = ROOT / "bridge"
EV = Path(__file__).resolve().parent
sys.path.insert(0, str(BRIDGE_DIR))

import aiohttp  # noqa: E402
from aiohttp.test_utils import TestClient, TestServer  # noqa: E402

from server import AuthRateLimiter, BridgeConfig, EphemeralFile, VisionBridgeApp  # noqa: E402

DUMMY_G4 = "p12t1-dummy-g4-token-0000000000000002"
G4_PORT = 18803


def r1_handler_level() -> bool:
    """F-1 at handler level: pop-without-unlink on expired entry."""
    cfg = BridgeConfig(token="retest-dummy-token-0000000000000009", hermes_key="x",
                       tts_mode="ios", audio_python=Path("/nonexistent/python"))
    bridge = VisionBridgeApp(cfg)

    class FakeRequest:
        def __init__(self, filename: str) -> None:
            self.match_info = {"filename": filename}
            self.headers = {"Authorization": "Bearer retest-dummy-token-0000000000000009"}
            self.remote = "127.0.0.1"

    name = f"{secrets.token_hex(32)}.wav"
    path = bridge.temp_dir / name
    path.write_bytes(b"RIFF----WAVE-r1-retest")
    bridge.ephemeral_files[name] = EphemeralFile(path=path, expires_at=time.monotonic() - 1.0)

    async def run():
        resp = await bridge.handle_file(FakeRequest(name))
        return getattr(resp, "status", None)

    status = asyncio.run(run())
    popped = name not in bridge.ephemeral_files
    on_disk = path.is_file()
    print(f"[R1/F-1-handler] status={status} dict-popped={popped} still-on-disk={on_disk}")
    confirmed = status == 404 and popped and on_disk
    print(f"[R1/F-1-handler] {'CONFIRMED' if confirmed else 'NOT REPRODUCED'}")
    # cleanup our own temp file + the app's mkdtemp dir (no on_cleanup ran)
    path.unlink(missing_ok=True)
    import shutil
    shutil.rmtree(bridge.temp_dir, ignore_errors=True)
    return confirmed


async def r2_e2e_gcwait() -> bool:
    """F-1 end-to-end with the REAL GC task (fresh TestClient, port 18811)."""
    cfg = BridgeConfig(token="retest-dummy-token-0000000000000010", hermes_key="x",
                       tts_mode="ios", audio_python=Path("/nonexistent/python"))
    bridge = VisionBridgeApp(cfg)

    orphan_name = f"{secrets.token_hex(32)}.wav"
    control_name = f"{secrets.token_hex(32)}.wav"
    orphan_path = bridge.temp_dir / orphan_name
    control_path = bridge.temp_dir / control_name
    orphan_path.write_bytes(b"RIFF----WAVE-r2-orphan")
    control_path.write_bytes(b"RIFF----WAVE-r2-control")

    t0 = time.monotonic()
    bridge.ephemeral_files[orphan_name] = EphemeralFile(path=orphan_path, expires_at=t0 + 1.0)
    bridge.ephemeral_files[control_name] = EphemeralFile(path=control_path, expires_at=t0 + 1.0)

    headers = {"Authorization": "Bearer retest-dummy-token-0000000000000010"}
    async with TestClient(TestServer(bridge.create_web_app(), port=18811)) as client:
        await asyncio.sleep(1.5)  # expired, before first GC sweep (30s from start)
        res = await client.get(f"/files/{orphan_name}", headers=headers)
        print(f"[R2/F-1-e2e] GET /files/<expired> -> HTTP {res.status} (expect 404)")
        if res.status != 404:
            print("[R2/F-1-e2e] unexpected status — aborting")
            return False
        popped = orphan_name not in bridge.ephemeral_files
        on_disk = orphan_path.is_file()
        print(f"[R2/F-1-e2e] after request: dict-popped={popped} still-on-disk={on_disk}")
        if not (popped and on_disk):
            print("[R2/F-1-e2e] pop-without-unlink NOT observed — refuted")
            return False

        remaining = 31.0 - (time.monotonic() - t0)
        if remaining > 0:
            await asyncio.sleep(remaining)
        await asyncio.sleep(1.0)

        control_gone = not control_path.is_file()
        orphan_still = orphan_path.is_file()
        print(f"[R2/F-1-e2e] after GC sweep: control-unlinked={control_gone} orphan-still-on-disk={orphan_still}")
        confirmed = control_gone and orphan_still
        print(f"[R2/F-1-e2e] {'CONFIRMED' if confirmed else 'NOT REPRODUCED'}")
        return confirmed


def r3_limiter_eviction() -> bool:
    """F-3 mechanism: FIFO eviction of oldest IP when table full (IP rotation)."""
    rl = AuthRateLimiter(max_failures=3, window_seconds=60.0, max_ips=5)  # small table for probe
    now = time.monotonic()
    # fill table with 5 distinct IPs, each blocked (3 failures)
    for i in range(5):
        ip = f"10.0.{i}.1"
        for _ in range(3):
            rl.record_failure(ip)
    blocked_before = {f"10.0.{i}.1": rl.is_blocked(f"10.0.{i}.1") for i in range(5)}
    # attacker rotates to a NEW ip -> table full of fresh entries -> oldest evicted
    for _ in range(3):
        rl.record_failure("10.0.99.9")
    blocked_after = {f"10.0.{i}.1": rl.is_blocked(f"10.0.{i}.1") for i in range(5)}
    evicted = [ip for ip in blocked_before if blocked_before[ip] and not blocked_after[ip]]
    print(f"[R3/F-3-eviction] blocked_before={sum(blocked_before.values())} "
          f"blocked_after_rotation={sum(blocked_after.values())} evicted={evicted}")
    confirmed = len(evicted) >= 1
    print(f"[R3/F-3-eviction] {'CONFIRMED (IP rotation evicts legit blocks)' if confirmed else 'NOT REPRODUCED'}")
    return confirmed


def r4_token_log_leak() -> bool:
    """F-6 live: ?token= appears in aiohttp access log regardless of flag state."""
    log_path = EV / "run-g4-bridge.log"
    # clean request with dummy query token (limiter on :18803 is fresh)
    cmd = ["curl", "-s", "-o", "/dev/null", "-w", "%{http_code}",
           f"http://127.0.0.1:{G4_PORT}/activity?token={DUMMY_G4}"]
    out = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
    status = out.stdout.strip()
    print(f"[R4/F-6-live] curl /activity?token=<dummy> -> HTTP {status} (expect 401)")
    time.sleep(0.5)  # let the log flush
    content = log_path.read_text(errors="replace") if log_path.is_file() else ""
    leaked = DUMMY_G4 in content
    # count occurrences and show masked context (R7: dummy token only, but mask anyway)
    hits = content.count(DUMMY_G4)
    masked_line = ""
    for line in content.splitlines():
        if DUMMY_G4 in line:
            masked_line = line.replace(DUMMY_G4, "[REDACTED-DUMMY]")
            break
    print(f"[R4/F-6-live] token occurrences in access log: {hits}")
    print(f"[R4/F-6-live] masked line: {masked_line[:160]!r}")
    confirmed = status == "401" and leaked
    print(f"[R4/F-6-live] {'CONFIRMED (query token logged verbatim)' if confirmed else 'NOT REPRODUCED'}")
    return confirmed


def main() -> int:
    results = {}
    results["R1/F-1-handler"] = r1_handler_level()
    results["R2/F-1-e2e-gcwait"] = asyncio.run(r2_e2e_gcwait())
    results["R3/F-3-eviction"] = r3_limiter_eviction()
    results["R4/F-6-token-log"] = r4_token_log_leak()
    print("\n=== RETEST SUMMARY ===")
    for k, v in results.items():
        print(f"{k}: {'CONFIRMED' if v else 'not-reproduced'}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:  # noqa: BLE001
        print(f"PROBE ERROR: {type(exc).__name__}: {exc}")
        import traceback
        traceback.print_exc()
        sys.exit(2)