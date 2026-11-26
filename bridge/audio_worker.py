#!/usr/bin/env python3
"""
Warm persistent local MLX audio worker for Vision Bridge.

Runs inside vision-bridge/bridge/.venv/bin/python (mlx-audio >= 0.6.10) and communicates
via JSON-lines over stdin/stdout (1 request line -> 1 response line).
All library logs are redirected to stderr so stdout remains strict JSON.

Engines (100% local, offline):
- STT: Cohere Transcribe 2 (MLX) with whisper-large-v3-turbo (mlx-audio) fallback
- TTS: Chatterbox Multilingual v3 (MLX, Greek 'el' + English 'en')
"""
from __future__ import annotations

import contextlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import traceback
from pathlib import Path

LAB = Path(os.environ.get("VISION_BRIDGE_LAB_DIR", str(Path.home() / "AI-Lab")))
os.environ.setdefault("HF_HOME", str(LAB / "cache/huggingface"))
os.environ.setdefault("HF_HUB_OFFLINE", "1")
os.environ.setdefault("TIKTOKEN_CACHE_DIR", str(LAB / "cache/tiktoken"))
os.environ.setdefault("MPLCONFIGDIR", str(LAB / "cache/matplotlib"))

COHERE_MODEL = str(LAB / "models/audio/cohere-transcribe-2.0")
WHISPER_MODEL = str(LAB / "models/audio/whisper-large-v3-turbo")
CHATTERBOX_MODEL = LAB / "models/audio/chatterbox-multilingual-v3"
DEFAULT_REF_VOICE = LAB / "cache/system-test-voice.wav"
FFMPEG = os.environ.get("FFMPEG_BIN") or shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg"
FFPROBE = os.environ.get("FFPROBE_BIN") or shutil.which("ffprobe") or "/opt/homebrew/bin/ffprobe"

_GREEK_RE = re.compile(r"[\u0370-\u03ff\u1f00-\u1fff]")
_MD_LINK_RE = re.compile(r"\[([^\]]+)\]\((?:https?://|www\.)[^)]+\)")
_BARE_URL_RE = re.compile(r"https?://\S+|www\.\S+", re.IGNORECASE)
_MARKDOWN_CLEAN_RE = re.compile(r"[`*_~#]+")

_cohere_model = None
_whisper_model = None
_chatterbox_model = None


def _log(msg: str) -> None:
    print(f"[audio_worker] {msg}", file=sys.stderr, flush=True)


def _normalize_lang(requested: str = "auto") -> str:
    req = (requested or "auto").strip().lower().replace("_", "-")
    if not req or req == "auto":
        return "auto"
    base = req.split("-", 1)[0]
    if base in ("el", "en", "de", "fr", "es", "it", "pt", "ru", "zh", "ja", "ko"):
        return base
    return "auto"


def _detect_lang(text: str, requested: str = "auto") -> str:
    norm = _normalize_lang(requested)
    if norm in ("el", "en"):
        return norm
    return "el" if _GREEK_RE.search(text or "") else "en"


def _to_wav16k(path: str) -> tuple[str, bool]:
    if path.lower().endswith(".wav"):
        try:
            probe = subprocess.run(
                [
                    FFPROBE,
                    "-v", "error",
                    "-select_streams", "a:0",
                    "-show_entries", "stream=sample_rate,channels,codec_name",
                    "-of", "csv=p=0",
                    path,
                ],
                capture_output=True,
                text=True,
                timeout=15,
            )
            fields = {p.strip() for p in probe.stdout.strip().split(",") if p.strip()}
            if {"pcm_s16le", "16000", "1"}.issubset(fields):
                return path, False
        except Exception:
            pass
    parent_dir = os.path.dirname(os.path.abspath(path))
    target_dir = parent_dir if os.path.isdir(parent_dir) and os.access(parent_dir, os.W_OK) else tempfile.gettempdir()
    tmp = tempfile.NamedTemporaryFile(suffix=".wav", delete=False, dir=target_dir)
    tmp.close()
    try:
        subprocess.run(
            [FFMPEG, "-y", "-i", path, "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le", tmp.name],
            capture_output=True,
            timeout=60,
            check=True,
        )
    except BaseException:
        with contextlib.suppress(OSError):
            os.unlink(tmp.name)
        raise
    return tmp.name, True


def _get_cohere():
    global _cohere_model
    if _cohere_model is None:
        t0 = time.perf_counter()
        _log("Loading Cohere Transcribe 2 (MLX)...")
        with contextlib.redirect_stdout(sys.stderr):
            from mlx_audio.stt import load
            _cohere_model = load(COHERE_MODEL)
        _log(f"Cohere Transcribe 2 loaded in {time.perf_counter() - t0:.2f}s")
    return _cohere_model


def _get_whisper():
    global _whisper_model
    if _whisper_model is None:
        t0 = time.perf_counter()
        _log("Loading whisper-large-v3-turbo (MLX) fallback...")
        with contextlib.redirect_stdout(sys.stderr):
            from mlx_audio.stt import load
            _whisper_model = load(WHISPER_MODEL)
        _log(f"whisper-large-v3-turbo loaded in {time.perf_counter() - t0:.2f}s")
    return _whisper_model


def _get_chatterbox():
    global _chatterbox_model
    if _chatterbox_model is None:
        t0 = time.perf_counter()
        _log("Loading Chatterbox Multilingual v3 (MLX)...")
        with contextlib.redirect_stdout(sys.stderr):
            from mlx_audio.tts.utils import load_model
            _chatterbox_model = load_model(str(CHATTERBOX_MODEL))
        _log(f"Chatterbox Multilingual v3 loaded in {time.perf_counter() - t0:.2f}s")
    return _chatterbox_model


def handle_transcribe(req: dict) -> dict:
    audio_path = str(req.get("audio_path") or "").strip()
    language = _normalize_lang(str(req.get("language") or "auto"))
    if not audio_path or not os.path.isfile(audio_path):
        return {"ok": False, "error": f"Audio file not found: {audio_path}"}

    t0 = time.perf_counter()
    wav_path, is_temp = _to_wav16k(audio_path)
    try:
        try:
            model = _get_cohere()
            lang = None if language == "auto" else language
            with contextlib.redirect_stdout(sys.stderr):
                result = model.generate(wav_path, language=lang, transcript_mode="clean")
            text = (getattr(result, "text", None) or "").strip()
            return {
                "ok": True,
                "engine": "cohere-transcribe-2",
                "text": text,
                "language": language,
                "ms": round((time.perf_counter() - t0) * 1000),
            }
        except Exception as exc:
            _log(f"Cohere STT failed ({exc}); falling back to whisper-large-v3-turbo")
            model = _get_whisper()
            lang = None if language == "auto" else language
            with contextlib.redirect_stdout(sys.stderr):
                result = model.generate(wav_path, language=lang)
            text = (getattr(result, "text", None) or "").strip()
            return {
                "ok": True,
                "engine": "whisper-large-v3-turbo",
                "text": text,
                "language": getattr(result, "language", language) or language,
                "ms": round((time.perf_counter() - t0) * 1000),
            }
    finally:
        if is_temp and os.path.exists(wav_path):
            with contextlib.suppress(OSError):
                os.unlink(wav_path)


def _clean_for_speech(text: str) -> str:
    cleaned = _MD_LINK_RE.sub(r"\1", text or "")
    cleaned = _BARE_URL_RE.sub("", cleaned)
    cleaned = _MARKDOWN_CLEAN_RE.sub("", cleaned)
    cleaned = re.sub(r"\s+", " ", cleaned).strip()
    return cleaned[:900]


def handle_tts(req: dict) -> dict:
    text = _clean_for_speech(str(req.get("text") or ""))
    raw_out = str(req.get("output_path") or "").strip()
    if not text:
        return {"ok": False, "error": "Empty TTS text"}
    if not raw_out:
        return {"ok": False, "error": "Missing output_path"}
    output_path = Path(raw_out)

    lang = _detect_lang(text, str(req.get("language") or "auto"))
    ref_audio = req.get("reference")
    max_tokens = int(req.get("max_tokens") or 420)
    t0 = time.perf_counter()

    with contextlib.redirect_stdout(sys.stderr):
        import mlx.core as mx
        import numpy as np
        import soundfile as sf

        mx.random.seed(int(req.get("seed") or 42))
        model = _get_chatterbox()
        kwargs: dict = {
            "text": text,
            "lang_code": lang,
            "max_new_tokens": max_tokens,
            "exaggeration": 0.3,
            "cfg_weight": 0.5,
        }
        if ref_audio and os.path.isfile(str(ref_audio)):
            kwargs["ref_audio"] = str(ref_audio)
        elif not (CHATTERBOX_MODEL / "conds.safetensors").exists() and DEFAULT_REF_VOICE.exists():
            kwargs["ref_audio"] = str(DEFAULT_REF_VOICE)

        chunks = []
        rate = 24000
        for result in model.generate(**kwargs):
            chunks.append(np.asarray(result.audio).reshape(-1))
            rate = int(getattr(result, "sample_rate", 24000))
        if not chunks:
            return {"ok": False, "error": "Chatterbox generated no audio"}

        output_path.parent.mkdir(parents=True, exist_ok=True)
        sf.write(str(output_path), np.concatenate(chunks), rate)

    return {
        "ok": True,
        "engine": "chatterbox-multilingual-v3",
        "language": lang,
        "output_path": str(output_path),
        "sample_rate": rate,
        "ms": round((time.perf_counter() - t0) * 1000),
    }


def handle_unload() -> dict:
    global _cohere_model, _whisper_model, _chatterbox_model
    _cohere_model = None
    _whisper_model = None
    _chatterbox_model = None
    with contextlib.suppress(Exception):
        import gc
        import mlx.core as mx
        gc.collect()
        mx.clear_cache()
    return {"ok": True, "stt_loaded": False, "tts_loaded": False}


def main() -> None:
    _log("Ready (stdin JSON-lines loop)")
    for raw_line in sys.stdin:
        line = raw_line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
            if not isinstance(req, dict):
                resp = {"ok": False, "error": "Request must be a JSON object"}
            else:
                op = req.get("op")
                if op == "ping":
                    resp = {
                        "ok": True,
                        "stt_loaded": _cohere_model is not None,
                        "tts_loaded": _chatterbox_model is not None,
                    }
                elif op == "preload":
                    if req.get("stt"):
                        _get_cohere()
                    if req.get("tts"):
                        _get_chatterbox()
                    resp = {
                        "ok": True,
                        "stt_loaded": _cohere_model is not None,
                        "tts_loaded": _chatterbox_model is not None,
                    }
                elif op == "transcribe":
                    resp = handle_transcribe(req)
                elif op == "tts":
                    resp = handle_tts(req)
                elif op == "unload":
                    resp = handle_unload()
                else:
                    resp = {"ok": False, "error": f"Unknown op: {op}"}
        except Exception as exc:
            _log(traceback.format_exc())
            resp = {"ok": False, "error": str(exc)}
        sys.stdout.write(json.dumps(resp, ensure_ascii=False) + "\n")
        sys.stdout.flush()


if __name__ == "__main__":
    main()
