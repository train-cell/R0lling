#!/usr/bin/env python3
"""P12-T1 stub audio worker — JSON-lines protocol compatible with bridge/audio_worker.py.

Used ONLY by the disposable TTL-instance (docs/merge-evidence/P12-T1/ttl-instance/)
so the real server.py TTS code path (_synthesize_local_tts) can create ephemeral
/files/<64hex>.wav entries WITHOUT loading multi-GB MLX models (memory-constrained
host, R14 disposable instance).

Protocol (one request line -> one response line on stdout; logs to stderr):
  {"op": "ping"}                          -> {"ok": true, ...}
  {"op": "preload", ...}                  -> {"ok": true, ...}
  {"op": "transcribe", "audio_path": p}   -> {"ok": true, "text": "stub transcript"}
  {"op": "tts", "text": t, "output_path": p} -> writes a tiny valid WAV to p,
                                                 {"ok": true, ...}
"""
from __future__ import annotations

import io
import json
import sys
import wave


def _log(msg: str) -> None:
    print(f"[stub-audio-worker] {msg}", file=sys.stderr, flush=True)


def _tiny_wav_bytes() -> bytes:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(8000)
        w.writeframes(b"\x00\x00" * 800)  # 0.1s silence
    return buf.getvalue()


def main() -> None:
    _log("Ready (stub stdin JSON-lines loop)")
    for raw_line in sys.stdin:
        raw_line = raw_line.strip()
        if not raw_line:
            continue
        try:
            req = json.loads(raw_line)
            if not isinstance(req, dict):
                resp = {"ok": False, "error": "Request must be a JSON object"}
            else:
                op = req.get("op")
                if op in ("ping", "preload", "unload"):
                    resp = {"ok": True, "stub": True}
                elif op == "transcribe":
                    resp = {"ok": True, "text": "stub transcript", "language": req.get("language", "auto")}
                elif op == "tts":
                    out = req.get("output_path")
                    if not out:
                        resp = {"ok": False, "error": "Missing output_path"}
                    else:
                        with open(out, "wb") as f:
                            f.write(_tiny_wav_bytes())
                        resp = {"ok": True, "path": out, "stub": True}
                else:
                    resp = {"ok": False, "error": f"Unknown op: {op}"}
        except Exception as exc:  # noqa: BLE001 - mirror real worker's error contract
            resp = {"ok": False, "error": str(exc)}
        sys.stdout.write(json.dumps(resp, ensure_ascii=False) + "\n")
        sys.stdout.flush()


if __name__ == "__main__":
    main()