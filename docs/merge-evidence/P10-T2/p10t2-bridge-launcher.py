"""P10-T2 disposable bridge launcher (R14 test scaffolding — NOT production code).

Runs the REAL VisionBridgeApp from bridge/server.py in a real OS process with:
  - synthetic dummy token (never touches ~/.config/vision-bridge/token — R7/R14),
  - audio worker disabled (audio_python → nonexistent path; no MLX load on this host),
  - hermes-url from argv (dead port for Hermes-down tests, slow stub for mid-turn tests).

Usage: <bridge/.venv/bin/python> p10t2-bridge-launcher.py <port> <hermes-url>
The driver (p10t2-bridge-blackbox.py) starts/stops/SIGKILLs this process.
"""
from __future__ import annotations

import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO_ROOT / "bridge"))

from aiohttp import web  # noqa: E402

from server import BridgeConfig, VisionBridgeApp  # noqa: E402


def main() -> None:
    port = int(sys.argv[1])
    hermes_url = sys.argv[2]
    cfg = BridgeConfig(
        host="127.0.0.1",
        port=port,
        hermes_url=hermes_url,
        hermes_key="p10t2-dummy-hermes-key-not-real",  # non-empty → code reaches the HTTP call
        model="p10t2-test-model",
        provider="lab-vision-fast",
        model_profile="qwen4-fast",
        token="p10t2-dummy-token-not-real",  # synthetic (R7)
        tts_mode="chatterbox",  # worker unavailable → TTS must be skipped gracefully
        audio_python=Path("/nonexistent/p10t2-audio-python"),  # audio_worker.available == False
    )
    bridge = VisionBridgeApp(cfg)
    web.run_app(bridge.create_web_app(), host="127.0.0.1", port=port, print=None)


if __name__ == "__main__":
    main()