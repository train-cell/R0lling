#!/usr/bin/env python3
"""P12-T1 attack_symlink_demo.py — handler-level symlink behavior (item 10).

Standalone fast re-run of the symlink demo from attack_files_ttl.py with a
VALID macOS target (/etc/hostname does not exist on macOS -> the first run's
404 was a false negative from a dangling symlink, not a security control).

Question: if an ephemeral_files entry's path were a symlink (requires
same-user write access to the 0700 temp dir — threat-model bounded), would
handle_file serve the symlink TARGET?

Exit 0 = demo executed. Exit 2 = error.
"""
from __future__ import annotations

import secrets
import shutil
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "bridge"))

from server import BridgeConfig, EphemeralFile, VisionBridgeApp  # noqa: E402


class FakeRequest:
    def __init__(self, filename: str, token: str) -> None:
        self.match_info = {"filename": filename}
        self.headers = {"Authorization": f"Bearer {token}"}
        self.remote = "127.0.0.1"


async def main() -> int:
    token = "symlink-demo-dummy-token-000002"
    cfg = BridgeConfig(token=token, hermes_key="x", tts_mode="ios",
                       audio_python=Path("/nonexistent/python"))
    bridge = VisionBridgeApp(cfg)
    link_path: Path | None = None
    try:
        # benign, definitely-existing macOS target
        target = Path("/etc/hosts")
        assert target.is_file(), "precondition: /etc/hosts exists"

        link_name = f"{secrets.token_hex(32)}.wav"
        link_path = bridge.temp_dir / link_name
        link_path.symlink_to(target)
        print(f"[symlink] created {link_name} -> {target} (exists={link_path.exists()} is_file={link_path.is_file()})")
        bridge.ephemeral_files[link_name] = EphemeralFile(path=link_path, expires_at=time.monotonic() + 60)

        resp = await bridge.handle_file(FakeRequest(link_name, token))
        status = getattr(resp, "status", None)
        print(f"[symlink] handle_file -> status={status}")
        if status == 200:
            # FileResponse streams the target; confirm it resolved through the link
            print("[symlink] RESULT: 200 — FileResponse FOLLOWS the symlink and would serve "
                  "/etc/hosts content. THREAT-MODEL BOUNDED: entries are created only by "
                  "_synthesize_local_tts with secrets.token_hex(32) names; temp dir is 0700 "
                  "(same-user/root only). No remote attack path. Defense-in-depth note: "
                  "realpath+containment check would harden. Severity: Info.")
        else:
            print(f"[symlink] RESULT: status={status} — symlink NOT served (unexpected; investigate)")
            return 1
    finally:
        if link_path is not None:
            link_path.unlink(missing_ok=True)
        shutil.rmtree(bridge.temp_dir, ignore_errors=True)
    return 0


if __name__ == "__main__":
    import asyncio
    try:
        sys.exit(asyncio.run(main()))
    except Exception as exc:  # noqa: BLE001
        print(f"PROBE ERROR: {type(exc).__name__}: {exc}")
        sys.exit(2)