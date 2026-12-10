#!/usr/bin/env python3
"""
Vision Bridge — Local-First WebSocket/HTTP Bridge for Meta Ray-Ban / iPhone -> Hermes Agent (Qwen4 oMLX).

Security & Reliability Guarantees:
- 100% local-first: zero cloud APIs.
- Constant-time Bearer token auth + bounded per-IP failure rate limiting.
- Strict loopback + DNS-rebinding hardened /token (peer IP + Host + Origin/Sec-Fetch-Site + no-store).
- No /send-sms, no cloud ElevenLabs endpoints.
- Strict source allowlist, Pillow image validation/resize (max 1024px, MAX_IMAGE_PIXELS=25M), 5 MB image / 15 MB audio caps.
- Authenticated 256-bit ephemeral /files/<64-hex>.wav (120s TTL) for local Chatterbox Multilingual v3 TTS.
- Warm local MLX audio worker (Cohere Transcribe 2 STT + Chatterbox Multilingual v3 TTS) with safe barge-in recovery.
- Hermes api_server (127.0.0.1:8642) SSE streaming with hard total timeout, tool progress -> WS `thinking`, and barge-in cancel.
"""
from __future__ import annotations

import argparse
import asyncio
import base64
import contextlib
import hmac
import io
import json
import logging
import os
import re
import secrets
import shutil
import socket
import tempfile
import time
from collections import deque
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Optional
from urllib.parse import urlparse

from aiohttp import ClientSession, ClientTimeout, WSMsgType, web
from PIL import Image, ImageOps

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s [vision-bridge] %(message)s",
)
log = logging.getLogger("vision_bridge")

# Tighten Pillow decompression bomb cap (25 MP max for 5 MB uploads)
Image.MAX_IMAGE_PIXELS = 25_000_000

# P12-T6 NF-2/H-1: HARD pixel cap enforced BEFORE any decode. Pillow's
# MAX_IMAGE_PIXELS is advisory in the 1x-2x zone (warning only; hard error only
# above 2x) — a 37KB/30MP upload decoded with ~164MB RAM (P12-T1 H-1: +376MB peak
# from 111KB of concurrent uploads). Reject >MAX_IMAGE_PIXELS_HARD pre-decode.
MAX_IMAGE_PIXELS_HARD = 25_000_000

# P12-T6 F-4: bounded WebSocket surface — per-IP concurrent connections and a
# per-connection sliding-window message rate (the P12-T1 flood probe accepted
# 25/25 connections with no cap).
MAX_WS_CLIENTS_PER_IP = 8
MAX_WS_MSGS_PER_WINDOW = 120
WS_MSG_WINDOW_SECONDS = 60.0


class _AccessTokenRedactionFilter(logging.Filter):
    """P12-T6 F-6: redact ?token= values from aiohttp access-log lines.

    The aiohttp access logger records the full request target verbatim, so any
    `?token=...` URL persisted the bearer secret in bridge logs regardless of the
    --allow-query-token state (P12-T1 item 2 / P11-T2 F-6). The filter rewrites
    token= values to [REDACTED] before the record reaches any handler.
    """

    _QUERY_TOKEN_RE = re.compile(r"([?&]token=)[^&\s\"]*", re.IGNORECASE)

    def filter(self, record: logging.LogRecord) -> bool:
        try:
            message = record.getMessage()
        except Exception:  # malformed record — never break logging
            return True
        redacted = self._QUERY_TOKEN_RE.sub(r"\1[REDACTED]", message)
        if redacted != message:
            record.msg = redacted
            record.args = ()
        return True


logging.getLogger("aiohttp.access").addFilter(_AccessTokenRedactionFilter())

ALLOWED_SOURCES = frozenset({"iphone", "rayban"})
ALLOWED_AUDIO_EXTS = frozenset({".wav", ".m4a", ".mp3", ".ogg", ".opus", ".aac", ".caf", ".flac", ".webm"})
MAX_IMAGE_BYTES = 5 * 1024 * 1024
MAX_AUDIO_BYTES = 15 * 1024 * 1024
MAX_IMAGE_SIDE = 1024
JPEG_QUALITY = 75
AUDIO_FILE_TTL_SECONDS = 120.0
EPHEMERAL_WAV_RE = re.compile(r"^[0-9a-f]{64}\.wav$")
DEFAULT_AUDIO_PYTHON = Path(__file__).resolve().parent / ".venv" / "bin" / "python"
AUDIO_WORKER_SCRIPT = Path(__file__).resolve().parent / "audio_worker.py"
STATUS_HTML_PATH = Path(__file__).resolve().parent / "status.html"
DEFAULT_TOKEN_PATH = Path.home() / ".config" / "vision-bridge" / "token"
DEFAULT_HERMES_ENV = Path.home() / ".hermes" / ".env"

VOICE_SYSTEM_PROMPT = (
    "You are Cyclops responding live to a user wearing Meta Ray-Ban smart glasses (audio-first UX). "
    "Rules: "
    "1) Reply in the exact language the user spoke (Greek if Greek/Greeklish, English if English). "
    "2) Keep replies concise and natural for speech (1-3 short sentences unless the user asks for detail). "
    "3) Plain spoken text only: NO markdown, NO bullet lists, NO asterisks, NO raw URLs, NO code fences. "
    "4) If an image is attached, answer directly from what you see; if tools or Vault memory help, use them."
)

_LEGACY_MODE_PREFIX_RE = re.compile(
    r"^\[Mode:\s*[^\]]+\]\s*.*?\n\nUser:\s*", re.DOTALL
)
_LOOPBACK_HOSTS = frozenset({"localhost", "127.0.0.1", "::1", "[::1]"})
_PROXY_HEADERS = (
    "X-Forwarded-For",
    "X-Forwarded-Host",
    "X-Forwarded-Proto",
    "Forwarded",
    "X-Real-IP",
    "Tailscale-User-Login",
    "Tailscale-User-Name",
    "Via",
)

# Curated local oMLX Vision-Language Model profiles (strict allowlist)
MODEL_PROFILES: dict[str, dict[str, str]] = {
    "qwen4-fast": {
        "id": "qwen4-fast",
        "label": "Qwen4 35B Fast (No Think)",
        "model": "Qwen4-35B-A3B-oQ6e-mtp",
        "provider": "lab-vision-fast",
        "note": "Already loaded, ~1.5s latency, 1M ctx",
    },
    "qwen4": {
        "id": "qwen4",
        "label": "Qwen4 35B Deep (1M)",
        "model": "Qwen4-35B-A3B-oQ6e-mtp",
        "provider": "lab-qwen",
        "note": "Hermes default with reasoning, 1M ctx",
    },
    "sage-fast": {
        "id": "sage-fast",
        "label": "Sage A1.5 Q8 Fast (80 tok/s)",
        "model": "Sage-A1.5-Q8_0",
        "provider": "lab-sage-fast",
        "note": "Fastest generation, no thinking",
    },
    "sage": {
        "id": "sage",
        "label": "Sage A1.5 Q8 (Think)",
        "model": "Sage-A1.5-Q8_0",
        "provider": "lab-sage",
        "note": "80 tok/s VLM with reasoning",
    },
    "daisyrose-fast": {
        "id": "daisyrose-fast",
        "label": "DaisyRose 27B Fast (Co-Res)",
        "model": "DaisyRose-27B-MLX-6bit",
        "provider": "lab-daisyrose-fast",
        "note": "22.6 GiB dense VLM, fits beside Qwen4",
    },
}


@dataclass
class EphemeralFile:
    path: Path
    expires_at: float


@dataclass
class BridgeConfig:
    host: str = "0.0.0.0"
    port: int = 18790
    hermes_url: str = "http://127.0.0.1:8642"
    hermes_key: str = ""
    model: str = "Qwen4-35B-A3B-oQ6e-mtp"
    provider: str = "lab-vision-fast"
    model_profile: str = "qwen4-fast"
    token: str = ""
    # P12-T6 F-P12T3-4: channel-token TTL + rotation (0 = disabled, legacy behavior).
    token_ttl_seconds: float = 0.0
    token_path: Path = DEFAULT_TOKEN_PATH
    token_expires_at: Optional[float] = None  # monotonic; set when TTL active
    tts_mode: str = "chatterbox"  # "chatterbox" | "ios"
    tts_timeout: float = 25.0
    hermes_timeout: float = 70.0
    disable_thinking: bool = True
    allow_query_token: bool = False
    audio_python: Path = DEFAULT_AUDIO_PYTHON
    preload_stt: bool = False
    preload_tts: bool = False


class AuthRateLimiter:
    """Bounded sliding-window per-IP limiter for failed auth attempts."""

    def __init__(self, max_failures: int = 12, window_seconds: float = 60.0, max_ips: int = 2048) -> None:
        self.max_failures = max_failures
        self.window_seconds = window_seconds
        self.max_ips = max_ips
        self._failures: dict[str, deque[float]] = {}

    def _prune(self, ip: str, now: float) -> Optional[deque[float]]:
        dq = self._failures.get(ip)
        if not dq:
            return None
        while dq and now - dq[0] > self.window_seconds:
            dq.popleft()
        if not dq:
            self._failures.pop(ip, None)
            return None
        return dq

    def is_blocked(self, ip: str) -> bool:
        dq = self._prune(ip, time.monotonic())
        return bool(dq and len(dq) >= self.max_failures)

    def record_failure(self, ip: str) -> None:
        now = time.monotonic()
        if len(self._failures) >= self.max_ips and ip not in self._failures:
            # Free fully-expired entries first (they hold no active block).
            for key in [k for k, v in self._failures.items() if self._prune(k, now) is None]:
                pass  # _prune already popped the expired entries
            if len(self._failures) >= self.max_ips:
                # P12-T6 F-3 fairness: evict the entry whose MOST RECENT failure is
                # oldest (last-failure LRU), not insertion order — IP rotation must
                # not evict active blocks before stale ones (P11-T2 F-3).
                victim = min(
                    self._failures,
                    key=lambda k: self._failures[k][-1] if self._failures[k] else 0.0,
                )
                self._failures.pop(victim, None)
        dq = self._failures.setdefault(ip, deque())
        dq.append(now)
        while dq and now - dq[0] > self.window_seconds:
            dq.popleft()


class AudioWorkerClient:
    """Manages the warm local MLX audio subprocess (Cohere Transcribe 2 + Chatterbox v3).
    Guarantees strict JSON-lines synchronization: ANY cancellation, timeout, or framing error
    terminates and resets the worker so subsequent turns never read stale responses.
    """

    def __init__(self, python_bin: Path, worker_script: Path) -> None:
        self.python_bin = python_bin
        self.worker_script = worker_script
        self._proc: Optional[asyncio.subprocess.Process] = None
        self._stderr_task: Optional[asyncio.Task[None]] = None
        self._lock = asyncio.Lock()

    @property
    def available(self) -> bool:
        return self.python_bin.is_file() and self.worker_script.is_file()

    async def _ensure_started(self) -> asyncio.subprocess.Process:
        if self._proc is not None and self._proc.returncode is None:
            return self._proc
        if not self.available:
            raise RuntimeError(f"Audio worker runtime unavailable: {self.python_bin}")
        log.info("Starting local MLX audio worker (%s)", self.python_bin)
        self._proc = await asyncio.create_subprocess_exec(
            str(self.python_bin),
            "-u",
            str(self.worker_script),
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            limit=1024 * 1024,
        )
        if self._stderr_task and not self._stderr_task.done():
            self._stderr_task.cancel()
        self._stderr_task = asyncio.create_task(self._drain_stderr(self._proc))
        return self._proc

    async def _drain_stderr(self, proc: asyncio.subprocess.Process) -> None:
        assert proc.stderr is not None
        try:
            while True:
                line = await proc.stderr.readline()
                if not line:
                    break
                log.info("%s", line.decode("utf-8", errors="replace").rstrip())
        except Exception as exc:  # malformed upstream line - never break the reader thread
            log.debug("upstream log read stopped: %s", exc)

    async def call(self, payload: dict[str, Any], timeout: float = 45.0) -> dict[str, Any]:
        async with self._lock:
            proc = await self._ensure_started()
            assert proc.stdin is not None and proc.stdout is not None
            try:
                raw = (json.dumps(payload, ensure_ascii=False) + "\n").encode("utf-8")
                proc.stdin.write(raw)
                await proc.stdin.drain()
                line = await asyncio.wait_for(proc.stdout.readline(), timeout=timeout)
                if not line:
                    raise RuntimeError("Audio worker exited unexpectedly")
                return json.loads(line.decode("utf-8"))
            except BaseException as exc:
                # Reset worker on CancelledError, TimeoutError, ValueError, or broken pipe to prevent stdout desync!
                log.warning("Resetting audio worker after %s on op=%s", type(exc).__name__, payload.get("op"))
                await self.close()
                raise

    async def close(self) -> None:
        proc = self._proc
        self._proc = None
        stderr_task = self._stderr_task
        self._stderr_task = None
        if stderr_task and not stderr_task.done():
            stderr_task.cancel()
        if proc is not None and proc.returncode is None:
            with contextlib.suppress(ProcessLookupError):
                proc.terminate()
            with contextlib.suppress(Exception):
                await asyncio.wait_for(proc.wait(), timeout=2.0)
            if proc.returncode is None:
                with contextlib.suppress(ProcessLookupError):
                    proc.kill()
                with contextlib.suppress(Exception):
                    await asyncio.wait_for(proc.wait(), timeout=1.0)


def load_or_create_token(token_path: Path = DEFAULT_TOKEN_PATH) -> str:
    env_tok = os.environ.get("VISION_BRIDGE_TOKEN", "").strip()
    if env_tok:
        return env_tok
    if token_path.is_file():
        tok = token_path.read_text(encoding="utf-8").strip()
        if len(tok) >= 24:
            return tok
    token_path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with contextlib.suppress(OSError):
        os.chmod(token_path.parent, 0o700)
    tok = secrets.token_hex(32)  # 256-bit token
    fd = os.open(str(token_path), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        os.write(fd, (tok + "\n").encode("utf-8"))
    finally:
        os.close(fd)
    log.info("Created new 256-bit bridge token at %s (mode 0600)", token_path)
    return tok


def _write_token_file(token_path: Path, token: str, expires_at_epoch: Optional[float]) -> None:
    """Write the token file mode 0600 — v2 JSON when an expiry is set, plain text otherwise."""
    token_path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with contextlib.suppress(OSError):
        os.chmod(token_path.parent, 0o700)
    if expires_at_epoch is not None:
        payload = json.dumps({"token": token, "expires_at": expires_at_epoch}) + "\n"
    else:
        payload = token + "\n"
    fd = os.open(str(token_path), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        os.write(fd, payload.encode("utf-8"))
    finally:
        os.close(fd)
    # G5 self-review: O_TRUNC on a PRE-EXISTING file keeps its old mode (the 0600
    # argument applies at creation only) — re-chmod so a user-created 0644 token
    # file cannot stay world-readable after rotation (F-7 class).
    with contextlib.suppress(OSError):
        os.chmod(token_path, 0o600)


def load_or_create_token_with_expiry(token_path: Path, ttl_seconds: float) -> tuple[str, Optional[float]]:
    """P12-T6 F-P12T3-4: resolve the channel token with optional TTL + rotation.

    Returns ``(token, expires_at_monotonic_or_None)``:
    - Env ``VISION_BRIDGE_TOKEN``: operator-managed, never expires (None).
    - ``ttl_seconds <= 0``: legacy behavior — the file token is reused as-is with
      no expiry (backward compatible; ``load_or_create_token`` semantics).
    - ``ttl_seconds > 0``: v2 JSON file ``{"token", "expires_at" (epoch)}``. A
      missing, legacy plain-text, corrupt or EXPIRED file rotates to a fresh
      256-bit token with ``expires_at = now + ttl`` — the previous token is then
      rejected (401), bounding the replay window of a one-time leak to the TTL
      (P12-T3 F-P12T3-4: static eternal bearer). Clients recover by re-pairing
      with the new token served at /token (loopback); there is no client retry
      loop on auth rejection (P5-T4 contract, preserved).
    """
    env_tok = os.environ.get("VISION_BRIDGE_TOKEN", "").strip()
    if env_tok:
        return env_tok, None

    if ttl_seconds <= 0:
        return load_or_create_token(token_path), None

    now_epoch = time.time()
    if token_path.is_file():
        try:
            raw = token_path.read_text(encoding="utf-8").strip()
        except OSError:
            raw = ""
        if raw:
            try:
                data = json.loads(raw)
            except (json.JSONDecodeError, ValueError):
                data = None
            if isinstance(data, dict) and isinstance(data.get("token"), str) and len(data["token"]) >= 24:
                expires_at = data.get("expires_at")
                if isinstance(expires_at, (int, float)) and not isinstance(expires_at, bool) and expires_at > now_epoch:
                    return data["token"], time.monotonic() + (expires_at - now_epoch)

    # Rotate/create: fresh 256-bit token with expiry (v2 file, mode 0600).
    token = secrets.token_hex(32)
    expires_at_epoch = now_epoch + ttl_seconds
    try:
        _write_token_file(token_path, token, expires_at_epoch)
        log.info("Created/rotated 256-bit bridge token at %s (mode 0600, TTL %.0fs)", token_path, ttl_seconds)
    except OSError as exc:
        log.warning("Could not persist bridge token file (%s); using in-memory token", exc)
    return token, time.monotonic() + ttl_seconds


def load_hermes_key(env_path: Path = DEFAULT_HERMES_ENV) -> str:
    env_key = os.environ.get("API_SERVER_KEY", "").strip()
    if env_key:
        return env_key
    if env_path.is_file():
        for line in env_path.read_text(encoding="utf-8").splitlines():
            if line.startswith("API_SERVER_KEY="):
                return line.split("=", 1)[1].strip().strip('"').strip("'")
    return ""


def get_local_ips() -> tuple[str, list[str]]:
    ips: list[str] = []
    preferred = "127.0.0.1"
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("10.255.255.255", 1))
            preferred = s.getsockname()[0]
            if preferred and not preferred.startswith("127."):
                ips.append(preferred)
    except OSError:
        pass
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if ip and not ip.startswith("127.") and ip not in ips:
                ips.append(ip)
    except OSError:
        pass
    if not ips:
        ips = [preferred]
    return preferred, ips


def _is_loopback_host_header(raw_host: str) -> bool:
    host = (raw_host or "").strip().lower()
    if not host:
        return False
    if host.startswith("["):
        hostname = host.split("]", 1)[0] + "]"
    else:
        hostname = host.split(":", 1)[0]
    return hostname in _LOOPBACK_HOSTS


def _is_loopback_origin(raw_origin: str, expected_port: Optional[int] = None) -> bool:
    if not raw_origin:
        return True
    parsed = urlparse(raw_origin)
    hostname = (parsed.hostname or "").lower()
    if hostname not in ("localhost", "127.0.0.1", "::1"):
        return False
    # P12-T6 F-11: pin the loopback Origin PORT to the serving port — any-port
    # localhost acceptance let local-process/very-old-browser CSWSH shapes through
    # (P12-T1 item 3 / P11-T2 F-11). An Origin without an explicit port implies
    # 80 (http) / 443 (https); a malformed port fails closed.
    if expected_port is not None:
        try:
            origin_port = parsed.port or (443 if parsed.scheme == "https" else 80)
        except ValueError:
            return False
        return origin_port == expected_port
    return True


def _has_proxy_headers(request: web.Request) -> bool:
    return any(bool(request.headers.get(h)) for h in _PROXY_HEADERS)


def _is_direct_loopback_request(request: web.Request) -> bool:
    return (
        request.remote in ("127.0.0.1", "::1")
        and _is_loopback_host_header(request.host)
        and not _has_proxy_headers(request)
    )


def _is_allowed_ws_origin(request: web.Request, expected_port: Optional[int] = None) -> bool:
    """Prevent Cross-Site WebSocket Hijacking (CSWSH) from foreign browser origins.
    Native clients (iOS URLSessionWebSocketTask, Python/curl) omit Origin and are allowed.
    """
    origin = (request.headers.get("Origin") or "").strip()
    if not origin:
        return True
    parsed = urlparse(origin)
    origin_host = (parsed.hostname or "").lower()
    if not origin_host:
        return False
    if origin_host in ("localhost", "127.0.0.1", "::1"):
        # P12-T6 F-11: port-pinned loopback acceptance (see _is_loopback_origin).
        if expected_port is None:
            return True
        try:
            origin_port = parsed.port or (443 if parsed.scheme == "https" else 80)
        except ValueError:
            return False
        return origin_port == expected_port
    raw_host = (request.host or "").strip().lower()
    req_host = raw_host.split("]", 1)[0].lstrip("[") if raw_host.startswith("[") else raw_host.split(":", 1)[0]
    return bool(req_host and origin_host == req_host)


def _write_bytes_to_temp_file(data: bytes, suffix: str, directory: Path) -> str:
    tmp = tempfile.NamedTemporaryFile(suffix=suffix, delete=False, dir=directory)
    try:
        tmp.write(data)
    finally:
        tmp.close()
    return tmp.name


def process_image_bytes(raw: bytes, max_side: int = MAX_IMAGE_SIDE, quality: int = JPEG_QUALITY) -> bytes:
    """Validate and resize an image to clean JPEG bytes (strips metadata, applies EXIF orientation)."""
    if not raw or len(raw) > MAX_IMAGE_BYTES:
        raise ValueError(f"Image size out of bounds ({len(raw)} bytes, max {MAX_IMAGE_BYTES})")
    try:
        with Image.open(io.BytesIO(raw)) as img:
            # P12-T6 NF-2/H-1: hard pixel cap checked BEFORE verify/decode — Pillow's
            # MAX_IMAGE_PIXELS only errors above 2x (the 1x-2x warning zone decodes
            # with ~4 bytes/pixel RAM: a 37KB/30MP upload cost ~164MB, P12-T1 H-1).
            width, height = img.size
            if width * height > MAX_IMAGE_PIXELS_HARD:
                raise ValueError(
                    f"Image pixel count exceeds hard cap ({width * height} > {MAX_IMAGE_PIXELS_HARD})"
                )
            img.verify()
        with Image.open(io.BytesIO(raw)) as img:
            img = ImageOps.exif_transpose(img)
            if img.mode != "RGB":
                img = img.convert("RGB")
            w, h = img.size
            longest = max(w, h)
            if longest > max_side:
                scale = max_side / float(longest)
                img = img.resize((max(1, int(w * scale)), max(1, int(h * scale))), Image.Resampling.LANCZOS)
            out = io.BytesIO()
            img.save(out, format="JPEG", quality=quality, optimize=True)
            return out.getvalue()
    except ValueError:
        raise
    except Exception as exc:
        raise ValueError(f"Invalid image payload: {exc}") from exc


def sanitize_user_text(raw: str) -> str:
    text = (raw or "").strip()
    text = _LEGACY_MODE_PREFIX_RE.sub("", text).strip()
    return text


def clean_reply_for_display_and_speech(text: str) -> str:
    cleaned = (text or "").strip()
    cleaned = re.sub(r"<think>.*?</think>", "", cleaned, flags=re.DOTALL).strip()
    return cleaned


@web.middleware
async def security_headers_middleware(request: web.Request, handler):
    resp = await handler(request)
    if not isinstance(resp, web.WebSocketResponse):
        resp.headers.setdefault("X-Content-Type-Options", "nosniff")
        resp.headers.setdefault("X-Frame-Options", "DENY")
        resp.headers.setdefault("Referrer-Policy", "no-referrer")
        if request.path == "/":
            resp.headers.setdefault(
                "Content-Security-Policy",
                "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'",
            )
    return resp


class VisionBridgeApp:
    def __init__(self, config: BridgeConfig) -> None:
        self.config = config
        self.started_at = time.monotonic()
        self.rate_limiter = AuthRateLimiter()
        self.ws_clients: set[web.WebSocketResponse] = set()
        self.activity: deque[dict[str, Any]] = deque(maxlen=50)
        self.ephemeral_files: dict[str, EphemeralFile] = {}
        self.temp_dir = Path(tempfile.mkdtemp(prefix="vision-bridge-tts-"))
        os.chmod(self.temp_dir, 0o700)

        self.sessions: dict[str, str] = {
            "rayban": f"vision-bridge-rayban-{secrets.token_hex(4)}",
            "iphone": f"vision-bridge-iphone-{secrets.token_hex(4)}",
        }
        self._active_turns: dict[str, asyncio.Task[None]] = {}
        self._http_client: Optional[ClientSession] = None
        self._cleanup_task: Optional[asyncio.Task[None]] = None
        self._preload_task: Optional[asyncio.Task[None]] = None
        # P12-T6 F-4: per-IP concurrent WS connection counts (capped).
        self._ws_ip_counts: dict[str, int] = {}
        # P12-T6 F-P12T3-4: token TTL rotation task (started only when TTL > 0).
        self._token_rotation_task: Optional[asyncio.Task[None]] = None
        self.audio_worker = AudioWorkerClient(config.audio_python, AUDIO_WORKER_SCRIPT)

    def create_web_app(self) -> web.Application:
        app = web.Application(
            middlewares=[security_headers_middleware],
            client_max_size=MAX_AUDIO_BYTES + MAX_IMAGE_BYTES + 1024 * 1024,
        )
        app.on_startup.append(self._on_startup)
        app.on_cleanup.append(self._on_cleanup)

        app.router.add_get("/", self.handle_status_page)
        app.router.add_get("/health", self.handle_health)
        app.router.add_get("/local-ip", self.handle_local_ip)
        app.router.add_get("/token", self.handle_token)
        app.router.add_get("/ws", self.handle_ws)
        app.router.add_post("/upload", self.handle_upload)
        app.router.add_post("/transcribe", self.handle_transcribe)
        app.router.add_post("/message", self.handle_message)
        app.router.add_get("/activity", self.handle_activity)
        app.router.add_get("/models", self.handle_models)
        app.router.add_get("/hermes/info", self.handle_hermes_info)
        app.router.add_post("/config/audio", self.handle_config_audio)
        app.router.add_post("/config/model", self.handle_config_model)
        app.router.add_get("/files/{filename}", self.handle_file)
        return app

    async def _on_startup(self, _app: web.Application) -> None:
        self._http_client = ClientSession(
            timeout=ClientTimeout(total=self.config.hermes_timeout, connect=5.0, sock_read=35.0)
        )
        self._cleanup_task = asyncio.create_task(self._gc_ephemeral_loop())
        # P12-T6 F-P12T3-4: rotate the channel token when its TTL expires.
        if self.config.token_ttl_seconds > 0 and self.config.token_expires_at is not None:
            self._token_rotation_task = asyncio.create_task(self._token_rotation_loop())
        if (self.config.preload_stt or self.config.preload_tts) and self.audio_worker.available:
            self._preload_task = asyncio.create_task(self._preload_audio())

    async def _token_rotation_loop(self) -> None:
        """P12-T6 F-P12T3-4: rotate the channel token when its TTL expires.

        The previous token is rejected (401) from that moment; clients recover by
        re-pairing with the new token served at /token (loopback) — the client
        schedules NO retry on auth rejection (P5-T4 contract, preserved positive
        control F-P12T3-6). R7: no log line ever contains the token value.
        """
        try:
            while True:
                expires_at = self.config.token_expires_at
                if expires_at is None:
                    return
                delay = max(0.05, expires_at - time.monotonic())
                await asyncio.sleep(delay)
                self._rotate_token()
        except asyncio.CancelledError:
            pass

    def _rotate_token(self) -> None:
        new_token = secrets.token_hex(32)
        self.config.token = new_token
        self.config.token_expires_at = time.monotonic() + self.config.token_ttl_seconds
        try:
            _write_token_file(self.config.token_path, new_token, time.time() + self.config.token_ttl_seconds)
        except OSError as exc:
            log.warning("Token rotated in memory but file persist failed: %s", exc)
        log.info("Channel token rotated (TTL expired); previous token now rejected — re-pair via the status page")

    async def _preload_audio(self) -> None:
        try:
            resp = await self.audio_worker.call(
                {"op": "preload", "stt": self.config.preload_stt, "tts": self.config.preload_tts},
                timeout=120.0,
            )
            log.info("Audio worker preloaded: %s", resp)
        except Exception as exc:
            log.warning("Audio worker preload failed: %s", exc)

    async def _on_cleanup(self, _app: web.Application) -> None:
        for task in list(self._active_turns.values()):
            task.cancel()
        if self._cleanup_task:
            self._cleanup_task.cancel()
        if self._preload_task and not self._preload_task.done():
            self._preload_task.cancel()
        if self._token_rotation_task and not self._token_rotation_task.done():
            self._token_rotation_task.cancel()
        for ws in list(self.ws_clients):
            with contextlib.suppress(Exception):
                await ws.close()
        if self._http_client:
            await self._http_client.close()
        await self.audio_worker.close()
        self.ephemeral_files.clear()
        shutil.rmtree(self.temp_dir, ignore_errors=True)

    async def _gc_ephemeral_loop(self) -> None:
        try:
            while True:
                await asyncio.sleep(30.0)
                now = time.monotonic()
                expired = [k for k, v in self.ephemeral_files.items() if v.expires_at <= now]
                for key in expired:
                    entry = self.ephemeral_files.pop(key, None)
                    if entry:
                        with contextlib.suppress(OSError):
                            entry.path.unlink(missing_ok=True)
        except asyncio.CancelledError:
            pass

    def _rate_limit_key(self, request: web.Request) -> str:
        remote = request.remote or "unknown"
        if remote in ("127.0.0.1", "::1"):
            ts_user = (request.headers.get("Tailscale-User-Login") or "").strip().lower()
            if ts_user:
                return f"ts:{ts_user}"
        return remote

    def _presents_valid_token(self, request: web.Request) -> bool:
        """P12-T6 F-2/F-3: NON-recording token check.

        Used where an anonymous caller must still get a service (F-2 /health minimal
        payload) or where a correct token must bypass the limiter (F-3 fairness):
        failed attempts here are NEVER recorded, so unauthenticated polling cannot
        poison the auth rate limiter.
        """
        presented = ""
        auth_header = request.headers.get("Authorization", "")
        if auth_header.startswith("Bearer "):
            presented = auth_header[7:].strip()
        elif self.config.allow_query_token:
            presented = request.query.get("token", "").strip()
        return bool(presented) and hmac.compare_digest(
            presented.encode("utf-8"), self.config.token.encode("utf-8")
        )

    def _check_auth_status(self, request: web.Request) -> int:
        """Returns 200 if authorized, 429 if rate-limited, 401 otherwise."""
        # P12-T6 F-3 fairness: a client presenting the CORRECT token is never
        # rate-limited — the limiter gates only attempts that cannot prove the
        # secret (a blocked IP must not lock out its legitimate client; P11-T2 F-3
        # / p2 E3: correct token → 429 while blocked). Brute-force protection is
        # unchanged: wrong/missing tokens still count and block per-IP.
        if self._presents_valid_token(request):
            return 200

        key = self._rate_limit_key(request)
        if self.rate_limiter.is_blocked(key):
            return 429

        self.rate_limiter.record_failure(key)
        return 401

    def _is_authorized(self, request: web.Request) -> bool:
        return self._check_auth_status(request) == 200

    def _require_auth(self, request: web.Request) -> Optional[web.Response]:
        status = self._check_auth_status(request)
        if status == 429:
            return web.json_response({"error": "too many failed auth attempts"}, status=429)
        if status != 200:
            return web.json_response({"error": "unauthorized"}, status=401)
        return None

    async def _check_hermes_health(self) -> str:
        if not self._http_client:
            return "unknown"
        try:
            async with self._http_client.get(
                f"{self.config.hermes_url.rstrip('/')}/health",
                timeout=ClientTimeout(total=1.5),
            ) as resp:
                return "connected" if resp.status < 500 else f"http_{resp.status}"
        except Exception:
            return "unreachable"

    async def broadcast(self, payload: dict[str, Any]) -> int:
        if not self.ws_clients:
            return 0
        encoded = json.dumps(payload, ensure_ascii=False)
        dead: list[web.WebSocketResponse] = []
        sent = 0
        for ws in list(self.ws_clients):
            try:
                await ws.send_str(encoded)
                sent += 1
            except Exception:
                dead.append(ws)
        for ws in dead:
            self.ws_clients.discard(ws)
        return sent

    # ── HTTP Endpoints ────────────────────────────────────────────────────

    async def handle_status_page(self, _request: web.Request) -> web.StreamResponse:
        if STATUS_HTML_PATH.is_file():
            return web.FileResponse(STATUS_HTML_PATH)
        return web.Response(text="Vision Bridge running", content_type="text/plain")

    async def handle_health(self, request: web.Request) -> web.Response:
        # P12-T6 F-2: unauthenticated /health is minimal ({status:"ok"} only) — no
        # model/provider/clients/hermes/uptime disclosure to LAN peers (the bridge
        # binds 0.0.0.0 by default). Authenticated callers (valid Bearer, checked
        # WITHOUT recording failures) keep the rich payload for ops use. The iOS
        # checkHealth() path decodes HealthResponse (status non-optional, rest
        # optional) → unaffected by the trim.
        if not self._presents_valid_token(request):
            return web.json_response({"status": "ok"})
        hermes_status = await self._check_hermes_health()
        return web.json_response(
            {
                "status": "ok",
                "mode": "channel",
                "clients": len(self.ws_clients),
                "tts": self.config.tts_mode == "chatterbox" and self.audio_worker.available,
                "tts_engine": self.config.tts_mode,
                "stt_engine": "cohere-transcribe-2" if self.audio_worker.available else "ios",
                "model": self.config.model,
                "model_profile": self.config.model_profile,
                "provider": self.config.provider,
                "hermes": hermes_status,
                "uptime": round(time.monotonic() - self.started_at, 1),
            }
        )

    async def handle_local_ip(self, request: web.Request) -> web.Response:
        if not _is_direct_loopback_request(request):
            if err := self._require_auth(request):
                return err
        preferred, ips = get_local_ips()
        return web.json_response({"preferred": preferred, "ips": ips})

    async def handle_token(self, request: web.Request) -> web.Response:
        # Strict direct-loopback check + reverse-proxy rejection (Tailscale Serve safety) + DNS rebinding protection
        if request.remote not in ("127.0.0.1", "::1"):
            return web.json_response({"error": "forbidden: loopback only"}, status=403)
        if _has_proxy_headers(request):
            return web.json_response({"error": "forbidden: proxied requests cannot read token"}, status=403)
        if not _is_loopback_host_header(request.host):
            return web.json_response({"error": "forbidden: invalid host"}, status=403)
        sec_fetch_site = (request.headers.get("Sec-Fetch-Site") or "").strip().lower()
        if sec_fetch_site and sec_fetch_site not in ("same-origin", "none"):
            return web.json_response({"error": "forbidden: cross-site request"}, status=403)
        origin = (request.headers.get("Origin") or "").strip()
        # P12-T6 F-11: loopback Origins are port-pinned to the serving port.
        if origin and not _is_loopback_origin(origin, expected_port=self.config.port):
            return web.json_response({"error": "forbidden: invalid origin"}, status=403)
        return web.json_response(
            {"token": self.config.token},
            headers={"Cache-Control": "no-store"},
        )

    async def handle_activity(self, request: web.Request) -> web.Response:
        if err := self._require_auth(request):
            return err
        return web.json_response({"activity": list(self.activity)})

    async def handle_models(self, request: web.Request) -> web.Response:
        if err := self._require_auth(request):
            return err
        return web.json_response(
            {
                "active_profile": self.config.model_profile,
                "active_model": self.config.model,
                "active_provider": self.config.provider,
                "tts_mode": self.config.tts_mode,
                "profiles": list(MODEL_PROFILES.values()),
            }
        )

    async def handle_hermes_info(self, request: web.Request) -> web.Response:
        if err := self._require_auth(request):
            return err
        assert self._http_client is not None
        headers = {"Authorization": f"Bearer {self.config.hermes_key}"} if self.config.hermes_key else {}
        base = self.config.hermes_url.rstrip("/")
        hermes_reachable = False
        version = ""
        gateway_state = "unknown"
        platforms: dict[str, str] = {}
        disk_free_gb: Optional[float] = None
        disk_used_pct: Optional[float] = None
        toolsets: list[str] = []
        skills_count = 0
        sample_skills: list[str] = []
        jobs_count = 0

        try:
            async with self._http_client.get(
                f"{base}/health/detailed", headers=headers, timeout=ClientTimeout(total=3.0)
            ) as r:
                if r.status == 200:
                    hermes_reachable = True
                    d = await r.json()
                    version = str(d.get("version") or "")
                    gateway_state = str(d.get("gateway_state") or d.get("status") or "ok")
                    raw_plats = d.get("platforms") or {}
                    if isinstance(raw_plats, dict):
                        for pname, pinfo in raw_plats.items():
                            if isinstance(pinfo, dict):
                                platforms[str(pname)] = str(pinfo.get("state") or "unknown")
                    disk = ((d.get("readiness") or {}).get("checks") or {}).get("disk") or {}
                    if isinstance(disk, dict):
                        if isinstance(disk.get("free_bytes"), (int, float)):
                            disk_free_gb = round(float(disk["free_bytes"]) / (1024 ** 3), 1)
                        if isinstance(disk.get("used_percent"), (int, float)):
                            disk_used_pct = round(float(disk["used_percent"]), 1)
        except Exception as exc:  # optional status field - keep probe non-fatal, stay observable
            log.debug("disk status probe failed: %s", exc)

        try:
            async with self._http_client.get(
                f"{base}/v1/toolsets", headers=headers, timeout=ClientTimeout(total=3.0)
            ) as r:
                if r.status == 200:
                    hermes_reachable = True
                    data = await r.json()
                    for item in (data.get("data") or []):
                        if isinstance(item, dict) and item.get("enabled"):
                            toolsets.append(str(item.get("name") or ""))
        except Exception as exc:  # optional status field - keep probe non-fatal, stay observable
            log.debug("toolsets probe failed: %s", exc)
        try:
            async with self._http_client.get(
                f"{base}/v1/skills", headers=headers, timeout=ClientTimeout(total=3.0)
            ) as r:
                if r.status == 200:
                    hermes_reachable = True
                    data = await r.json()
                    items = data.get("data") or []
                    skills_count = len(items)
                    sample_skills = [str(x.get("name")) for x in items[:12] if isinstance(x, dict) and x.get("name")]
        except Exception as exc:  # optional status field - keep probe non-fatal, stay observable
            log.debug("skills probe failed: %s", exc)
        try:
            async with self._http_client.get(
                f"{base}/api/jobs", headers=headers, timeout=ClientTimeout(total=3.0)
            ) as r:
                if r.status == 200:
                    data = await r.json()
                    jobs_count = len(data.get("jobs") or [])
        except Exception as exc:  # optional status field - keep probe non-fatal, stay observable
            log.debug("jobs probe failed: %s", exc)

        return web.json_response(
            {
                "ok": hermes_reachable,
                "hermes_reachable": hermes_reachable,
                "version": version,
                "gateway_state": gateway_state,
                "platforms": platforms,
                "disk_free_gb": disk_free_gb,
                "disk_used_pct": disk_used_pct,
                "jobs_count": jobs_count,
                "toolsets": toolsets,
                "toolsets_count": len(toolsets),
                "skills_count": skills_count,
                "sample_skills": sample_skills,
                "active_profile": self.config.model_profile,
                "active_model": self.config.model,
            }
        )

    def _apply_model_profile(self, profile_id: str) -> Optional[dict[str, str]]:
        prof = MODEL_PROFILES.get(profile_id.strip().lower())
        if not prof:
            return None
        self.config.model_profile = prof["id"]
        self.config.model = prof["model"]
        self.config.provider = prof["provider"]
        self.config.disable_thinking = prof["id"].endswith("-fast")
        log.info("Switched active model profile -> %s (%s via %s)", prof["id"], prof["model"], prof["provider"])
        return prof

    async def handle_config_model(self, request: web.Request) -> web.Response:
        if err := self._require_auth(request):
            return err
        try:
            body = await request.json()
        except Exception:
            return web.json_response({"error": "invalid json"}, status=400)
        if not isinstance(body, dict):
            return web.json_response({"error": "json object required"}, status=400)
        profile_id = str(body.get("profile") or "").strip().lower()
        prof = self._apply_model_profile(profile_id)
        if not prof:
            return web.json_response(
                {"error": f"unknown profile: {profile_id}", "allowed": list(MODEL_PROFILES.keys())},
                status=400,
            )
        await self.broadcast({"type": "status", "status": f"model:{prof['id']}"})
        return web.json_response({"ok": True, **prof})

    async def handle_config_audio(self, request: web.Request) -> web.Response:
        if err := self._require_auth(request):
            return err
        try:
            body = await request.json()
        except Exception:
            return web.json_response({"error": "invalid json"}, status=400)
        if not isinstance(body, dict):
            return web.json_response({"error": "json object required"}, status=400)

        broadcasts: list[str] = []
        if "tts_mode" in body:
            tts_mode = str(body.get("tts_mode") or "").strip().lower()
            if tts_mode not in ("chatterbox", "ios"):
                return web.json_response({"error": f"invalid tts_mode: {tts_mode}", "allowed": ["chatterbox", "ios"]}, status=400)
            if tts_mode != self.config.tts_mode:
                self.config.tts_mode = tts_mode
                broadcasts.append(f"tts:{tts_mode}")
        if "model_profile" in body:
            profile_id = str(body.get("model_profile") or "").strip().lower()
            prev = self.config.model_profile
            prof = self._apply_model_profile(profile_id)
            if not prof:
                return web.json_response(
                    {"error": f"unknown model_profile: {profile_id}", "allowed": list(MODEL_PROFILES.keys())},
                    status=400,
                )
            if prof["id"] != prev:
                broadcasts.append(f"model:{prof['id']}")

        for status_msg in broadcasts:
            await self.broadcast({"type": "status", "status": status_msg})

        return web.json_response(
            {
                "ok": True,
                "tts_mode": self.config.tts_mode,
                "model_profile": self.config.model_profile,
                "model": self.config.model,
                "provider": self.config.provider,
                "disable_thinking": self.config.disable_thinking,
            }
        )

    async def handle_file(self, request: web.Request) -> web.StreamResponse:
        if err := self._require_auth(request):
            return err
        filename = request.match_info.get("filename", "")
        if not EPHEMERAL_WAV_RE.fullmatch(filename):
            return web.json_response({"error": "not found"}, status=404)
        entry = self.ephemeral_files.get(filename)
        if not entry or entry.expires_at <= time.monotonic() or not entry.path.is_file():
            # P12-T6 F-1: unlink BEFORE pop — a popped-but-unlinked entry is invisible
            # to the GC sweep forever (orphaned TTS WAVs, unbounded disk growth; P12-T1
            # item 11 / P11-T2 F-1, CONFIRMED live ×3). The temp_dir fallback also
            # reclaims crash-orphaned files (created but never dict-registered) when
            # their name is requested; filename is regex-validated (64-hex .wav).
            popped = self.ephemeral_files.pop(filename, None)
            target = popped.path if popped is not None else self.temp_dir / filename
            with contextlib.suppress(OSError):
                target.unlink(missing_ok=True)
            return web.json_response({"error": "expired"}, status=404)
        return web.FileResponse(entry.path, headers={"Cache-Control": "no-store"})

    async def handle_transcribe(self, request: web.Request) -> web.Response:
        if err := self._require_auth(request):
            return err
        if not self.audio_worker.available:
            return web.json_response({"error": "local STT worker unavailable"}, status=503)
        if not (request.content_type or "").lower().startswith("multipart/"):
            return web.json_response({"error": "multipart/form-data required"}, status=400)
        try:
            reader = await request.multipart()
        except Exception:
            return web.json_response({"error": "malformed multipart payload"}, status=400)

        audio_bytes = bytearray()
        audio_ext = ".wav"
        language = "auto"

        async for part in reader:
            name = part.name or ""
            if name == "language":
                language = (await part.text()).strip().lower() or "auto"
            elif name in ("audio", "file"):
                fname = part.filename or "clip.wav"
                ext = Path(fname).suffix.lower()
                if ext in ALLOWED_AUDIO_EXTS:
                    audio_ext = ext
                while True:
                    chunk = await part.read_chunk(65536)
                    if not chunk:
                        break
                    audio_bytes.extend(chunk)
                    if len(audio_bytes) > MAX_AUDIO_BYTES:
                        return web.json_response({"error": "audio too large"}, status=413)

        if not audio_bytes:
            return web.json_response({"error": "missing audio part"}, status=400)

        tmp_path = await asyncio.to_thread(_write_bytes_to_temp_file, bytes(audio_bytes), audio_ext, self.temp_dir)
        try:
            res = await self.audio_worker.call(
                {"op": "transcribe", "audio_path": tmp_path, "language": language},
                timeout=45.0,
            )
        finally:
            with contextlib.suppress(OSError):
                os.unlink(tmp_path)

        if not res.get("ok"):
            return web.json_response({"error": res.get("error", "transcription failed")}, status=500)
        return web.json_response(res)

    async def handle_upload(self, request: web.Request) -> web.Response:
        """Handles VisionClaude >100KB multipart uploads + optional audio upload.
        MUST return exact HTTP 204 No Content (ClaudeBridge.swift).
        """
        if err := self._require_auth(request):
            return err
        if not (request.content_type or "").lower().startswith("multipart/"):
            return web.json_response({"error": "multipart/form-data required"}, status=400)
        try:
            reader = await request.multipart()
        except Exception:
            return web.json_response({"error": "malformed multipart payload"}, status=400)

        msg_id = f"upload-{int(time.time() * 1000)}"
        text = ""
        source = "iphone"
        language = "auto"
        image_buf = bytearray()
        audio_buf = bytearray()
        audio_ext = ".wav"

        async for part in reader:
            name = part.name or ""
            if name == "id":
                msg_id = (await part.text()).strip() or msg_id
            elif name == "text":
                text = await part.text()
            elif name == "source":
                source = (await part.text()).strip().lower()
            elif name == "language":
                language = (await part.text()).strip().lower() or "auto"
            elif name in ("image", "file"):
                while True:
                    chunk = await part.read_chunk(65536)
                    if not chunk:
                        break
                    image_buf.extend(chunk)
                    if len(image_buf) > MAX_IMAGE_BYTES:
                        return web.json_response({"error": "image exceeds 5MB limit"}, status=413)
            elif name == "audio":
                fname = part.filename or "clip.wav"
                ext = Path(fname).suffix.lower()
                if ext in ALLOWED_AUDIO_EXTS:
                    audio_ext = ext
                while True:
                    chunk = await part.read_chunk(65536)
                    if not chunk:
                        break
                    audio_buf.extend(chunk)
                    if len(audio_buf) > MAX_AUDIO_BYTES:
                        return web.json_response({"error": "audio exceeds 15MB limit"}, status=413)

        if source not in ALLOWED_SOURCES:
            return web.json_response({"error": f"invalid source: {source}"}, status=400)

        processed_img: Optional[bytes] = None
        if image_buf:
            try:
                processed_img = await asyncio.to_thread(process_image_bytes, bytes(image_buf))
            except ValueError as exc:
                return web.json_response({"error": str(exc)}, status=400)

        clean_text = sanitize_user_text(text)
        if not clean_text and not audio_buf:
            return web.json_response({"error": "empty text and audio"}, status=400)
        if audio_buf and not clean_text and not self.audio_worker.available:
            return web.json_response({"error": "local STT worker unavailable"}, status=503)

        self._schedule_turn(
            msg_id=msg_id,
            source=source,
            text=clean_text,
            image_jpeg=processed_img,
            audio_bytes=bytes(audio_buf) if audio_buf else None,
            audio_ext=audio_ext,
            language=language,
        )
        return web.Response(status=204)

    async def handle_message(self, request: web.Request) -> web.Response:
        if err := self._require_auth(request):
            return err
        try:
            body = await request.json()
        except Exception:
            return web.json_response({"error": "invalid json"}, status=400)
        if not isinstance(body, dict):
            return web.json_response({"error": "json object required"}, status=400)
        source = str(body.get("source") or "iphone").strip().lower()
        if source not in ALLOWED_SOURCES:
            return web.json_response({"error": "invalid source"}, status=400)
        msg_id = str(body.get("id") or f"msg-{int(time.time() * 1000)}")
        text = sanitize_user_text(str(body.get("text") or ""))
        if not text:
            return web.json_response({"error": "missing text"}, status=400)

        processed_img: Optional[bytes] = None
        if body.get("image"):
            try:
                raw_img = base64.b64decode(str(body["image"]), validate=True)
                processed_img = await asyncio.to_thread(process_image_bytes, raw_img)
            except Exception as exc:
                return web.json_response({"error": f"invalid image: {exc}"}, status=400)

        self._schedule_turn(msg_id=msg_id, source=source, text=text, image_jpeg=processed_img)
        return web.json_response({"ok": True, "id": msg_id, "clients": len(self.ws_clients)})

    # ── WebSocket Endpoint ────────────────────────────────────────────────

    async def handle_ws(self, request: web.Request) -> web.StreamResponse:
        # P12-T6 F-11: loopback Origins port-pinned to the serving port.
        if not _is_allowed_ws_origin(request, expected_port=self.config.port):
            return web.json_response({"error": "forbidden: invalid websocket origin"}, status=403)
        if err := self._require_auth(request):
            return err

        # P12-T6 F-4: per-IP concurrent-connection cap (bounded WS surface; the
        # P12-T1 flood probe accepted 25/25 connections with no cap). Check+increment
        # is atomic here (single-threaded event loop, no await between). The try/finally
        # starts immediately after the increment so a prepare() failure cannot leak the
        # counter (G5 self-review finding).
        ip_key = self._rate_limit_key(request)
        if self._ws_ip_counts.get(ip_key, 0) >= MAX_WS_CLIENTS_PER_IP:
            log.warning("WS connection cap (%d/IP) reached for %s — rejecting", MAX_WS_CLIENTS_PER_IP, ip_key)
            return web.json_response({"error": "too many concurrent connections"}, status=429)
        self._ws_ip_counts[ip_key] = self._ws_ip_counts.get(ip_key, 0) + 1

        ws = web.WebSocketResponse(max_msg_size=MAX_IMAGE_BYTES * 2, heartbeat=30.0)
        try:
            await ws.prepare(request)
            self.ws_clients.add(ws)
            log.info("WS client connected from %s (total=%d)", request.remote, len(self.ws_clients))

            await ws.send_str(json.dumps({"type": "status", "status": "connected"}))

            # P12-T6 F-4: per-connection sliding-window message rate limit — exceeding
            # it closes the connection (policy violation 1008). Legitimate clients send
            # a few messages/minute; the cap only bounds authenticated flood shapes.
            msg_times: deque[float] = deque()
            async for msg in ws:
                if msg.type == WSMsgType.TEXT:
                    now = time.monotonic()
                    while msg_times and now - msg_times[0] > WS_MSG_WINDOW_SECONDS:
                        msg_times.popleft()
                    if len(msg_times) >= MAX_WS_MSGS_PER_WINDOW:
                        log.warning("WS message rate limit exceeded for %s — closing (1008)", request.remote)
                        await ws.close(code=1008, message=b"message rate limit exceeded")
                        break
                    msg_times.append(now)
                    await self._handle_ws_text(msg.data)
                elif msg.type == WSMsgType.ERROR:
                    log.warning("WS error: %s", ws.exception())
        finally:
            self.ws_clients.discard(ws)
            remaining = self._ws_ip_counts.get(ip_key, 1) - 1
            if remaining > 0:
                self._ws_ip_counts[ip_key] = remaining
            else:
                self._ws_ip_counts.pop(ip_key, None)
            log.info("WS client disconnected (total=%d)", len(self.ws_clients))
        return ws

    async def _handle_ws_text(self, raw: str) -> None:
        try:
            data = json.loads(raw)
        except json.JSONDecodeError:
            log.warning("Ignoring non-JSON WS message")
            return
        if not isinstance(data, dict):
            log.warning("Ignoring non-object WS JSON message")
            return

        msg_type = str(data.get("type") or "").strip().lower()
        if msg_type == "reset":
            source = str(data.get("source") or "").strip().lower()
            targets = [source] if source in ALLOWED_SOURCES else list(ALLOWED_SOURCES)
            for src in targets:
                self._cancel_active_turn(src)
                self.sessions[src] = f"vision-bridge-{src}-{secrets.token_hex(4)}"
            log.info("Reset Hermes session(s) for %s", targets)
            await self.broadcast({"type": "status", "status": "session_reset"})
            return

        if msg_type == "cancel":
            source = str(data.get("source") or "").strip().lower()
            targets = [source] if source in ALLOWED_SOURCES else list(ALLOWED_SOURCES)
            for src in targets:
                self._cancel_active_turn(src)
            return

        if msg_type == "set_model":
            profile_id = str(data.get("profile") or "").strip().lower()
            if prof := self._apply_model_profile(profile_id):
                await self.broadcast({"type": "status", "status": f"model:{prof['id']}"})
            return

        source = str(data.get("source") or "iphone").strip().lower()
        if source not in ALLOWED_SOURCES:
            log.warning("Rejected WS message with invalid source=%r", source)
            return

        msg_id = str(data.get("id") or f"ws-{int(time.time() * 1000)}")
        text = sanitize_user_text(str(data.get("text") or ""))
        if not text:
            return

        processed_img: Optional[bytes] = None
        if data.get("image"):
            try:
                raw_img = base64.b64decode(str(data["image"]), validate=True)
                processed_img = await asyncio.to_thread(process_image_bytes, raw_img)
            except Exception as exc:
                log.warning("Rejected invalid WS image for id=%s: %s", msg_id, exc)
                await self.broadcast({"type": "reply", "id": msg_id, "text": "Δεν μπόρεσα να διαβάσω την εικόνα, δοκίμασε ξανά."})
                return

        self._schedule_turn(msg_id=msg_id, source=source, text=text, image_jpeg=processed_img)

    # ── Turn Orchestration (STT -> Hermes SSE -> TTS -> WS Reply) ─────────

    def _cancel_active_turn(self, source: str) -> None:
        existing = self._active_turns.pop(source, None)
        if existing and not existing.done():
            log.info("Cancelling in-flight turn for source=%s (barge-in)", source)
            existing.cancel()

    def _schedule_turn(
        self,
        *,
        msg_id: str,
        source: str,
        text: str,
        image_jpeg: Optional[bytes],
        audio_bytes: Optional[bytes] = None,
        audio_ext: str = ".wav",
        language: str = "auto",
    ) -> None:
        self._cancel_active_turn(source)
        task = asyncio.create_task(
            self._run_turn(
                msg_id=msg_id,
                source=source,
                text=text,
                image_jpeg=image_jpeg,
                audio_bytes=audio_bytes,
                audio_ext=audio_ext,
                language=language,
            )
        )
        self._active_turns[source] = task

    async def _run_turn(
        self,
        *,
        msg_id: str,
        source: str,
        text: str,
        image_jpeg: Optional[bytes],
        audio_bytes: Optional[bytes],
        audio_ext: str,
        language: str,
    ) -> None:
        t0 = time.perf_counter()
        stt_ms = 0
        tts_ms = 0
        hermes_ms = 0
        user_text = text

        try:
            # 1) Optional server-side Cohere Transcribe 2 STT
            if audio_bytes and not user_text:
                await self.broadcast({"type": "thinking", "text": "Απομαγνητοφώνηση (Cohere 2)..."})
                stt_t0 = time.perf_counter()
                tmp_path = await asyncio.to_thread(_write_bytes_to_temp_file, audio_bytes, audio_ext, self.temp_dir)
                try:
                    stt_res = await self.audio_worker.call(
                        {"op": "transcribe", "audio_path": tmp_path, "language": language},
                        timeout=45.0,
                    )
                finally:
                    with contextlib.suppress(OSError):
                        os.unlink(tmp_path)
                stt_ms = round((time.perf_counter() - stt_t0) * 1000)
                if not stt_res.get("ok") or not (stt_res.get("text") or "").strip():
                    await self.broadcast({"type": "reply", "id": msg_id, "text": "Δεν σε άκουσα καθαρά, μπορείς να το ξαναπείς;"})
                    return
                user_text = str(stt_res["text"]).strip()
                await self.broadcast({"type": "transcript", "id": msg_id, "text": user_text})

            log.info(
                "Turn start id=%s source=%s has_image=%s img_kb=%.1f text=%r",
                msg_id,
                source,
                image_jpeg is not None,
                (len(image_jpeg) / 1024.0) if image_jpeg else 0.0,
                user_text[:80],
            )
            await self.broadcast(
                {
                    "type": "thinking",
                    "text": "Βλέπω την εικόνα..." if image_jpeg else "Σκέφτομαι...",
                }
            )

            # 2) Stream Hermes Agent (Qwen4-35B-A3B + tools + Vault memory) with hard total timeout
            h_t0 = time.perf_counter()
            reply_text = await asyncio.wait_for(
                self._call_hermes_stream(source=source, text=user_text, image_jpeg=image_jpeg),
                timeout=self.config.hermes_timeout,
            )
            hermes_ms = round((time.perf_counter() - h_t0) * 1000)
            reply_text = clean_reply_for_display_and_speech(reply_text)
            if not reply_text:
                reply_text = "Δεν πήρα απάντηση από το Hermes, δοκίμασε ξανά."

            # 3) Optional local Chatterbox Multilingual v3 TTS (with instant iOS fallback on error)
            audio_url: Optional[str] = None
            if self.config.tts_mode == "chatterbox" and self.audio_worker.available:
                await self.broadcast({"type": "thinking", "text": "Δημιουργία φωνής..."})
                tts_t0 = time.perf_counter()
                audio_url = await self._synthesize_local_tts(reply_text)
                tts_ms = round((time.perf_counter() - tts_t0) * 1000)

            # 4) Broadcast reply to iOS client
            reply_payload: dict[str, Any] = {"type": "reply", "id": msg_id, "text": reply_text}
            if audio_url:
                reply_payload["audio_url"] = audio_url
            await self.broadcast(reply_payload)

            total_ms = round((time.perf_counter() - t0) * 1000)
            self.activity.append(
                {
                    "ts": datetime.now(timezone.utc).strftime("%H:%M:%S UTC"),
                    "id": msg_id,
                    "source": source,
                    "has_image": image_jpeg is not None,
                    "user_text": user_text[:200],
                    "reply_text": reply_text[:300],
                    "stt_ms": stt_ms,
                    "hermes_ms": hermes_ms,
                    "tts_ms": tts_ms,
                    "total_ms": total_ms,
                }
            )
            log.info(
                "Turn done id=%s total=%dms (stt=%dms hermes=%dms tts=%dms) audio=%s",
                msg_id,
                total_ms,
                stt_ms,
                hermes_ms,
                tts_ms,
                bool(audio_url),
            )
        except asyncio.CancelledError:
            log.info("Turn cancelled id=%s source=%s", msg_id, source)
            raise
        except asyncio.TimeoutError:
            log.warning("Hermes turn timed out after %.1fs (id=%s)", self.config.hermes_timeout, msg_id)
            await self.broadcast(
                {
                    "type": "reply",
                    "id": msg_id,
                    "text": "Το Hermes άργησε να απαντήσει. Δοκίμασε ξανά.",
                }
            )
        except Exception as exc:
            log.exception("Turn failed id=%s: %s", msg_id, exc)
            await self.broadcast(
                {
                    "type": "reply",
                    "id": msg_id,
                    "text": "Υπήρξε ένα πρόβλημα σύνδεσης με το Hermes. Δοκίμασε ξανά σε λίγο.",
                }
            )
        finally:
            if self._active_turns.get(source) is asyncio.current_task():
                self._active_turns.pop(source, None)

    async def _call_hermes_stream(
        self, *, source: str, text: str, image_jpeg: Optional[bytes]
    ) -> str:
        assert self._http_client is not None
        if not self.config.hermes_key:
            raise RuntimeError("Missing API_SERVER_KEY for Hermes api_server")

        if image_jpeg is not None:
            b64 = base64.b64encode(image_jpeg).decode("ascii")
            user_content: Any = [
                {"type": "text", "text": text},
                {"type": "image_url", "image_url": {"url": f"data:image/jpeg;base64,{b64}", "detail": "auto"}},
            ]
        else:
            user_content = text

        payload: dict[str, Any] = {
            "model": self.config.model,
            "messages": [
                {"role": "system", "content": VOICE_SYSTEM_PROMPT},
                {"role": "user", "content": user_content},
            ],
            "stream": True,
        }
        if self.config.provider:
            payload["provider"] = self.config.provider

        headers = {
            "Content-Type": "application/json",
            "Authorization": f"Bearer {self.config.hermes_key}",
            "X-Hermes-Session-Id": self.sessions[source],
            "X-Hermes-Session-Key": f"vision-bridge:{source}",
        }
        url = f"{self.config.hermes_url.rstrip('/')}/v1/chat/completions"

        parts: list[str] = []
        current_event: Optional[str] = None
        async with self._http_client.post(url, json=payload, headers=headers) as resp:
            if resp.status >= 400:
                body = await resp.text()
                raise RuntimeError(f"Hermes HTTP {resp.status}: {body[:300]}")

            async for raw_line in resp.content:
                line = raw_line.decode("utf-8", errors="ignore").rstrip("\r\n")
                if not line or line.startswith(":"):
                    continue
                if line.startswith("event: "):
                    current_event = line[7:].strip()
                    continue
                if not line.startswith("data: "):
                    continue
                data_str = line[6:]
                if data_str == "[DONE]":
                    break

                if current_event == "hermes.tool.progress":
                    current_event = None
                    with contextlib.suppress(Exception):
                        ev = json.loads(data_str)
                        if isinstance(ev, dict) and ev.get("status") != "completed":
                            label = ev.get("label") or ev.get("tool") or "Running tool..."
                            emoji = ev.get("emoji") or ""
                            await self.broadcast({"type": "thinking", "text": f"{emoji} {label}".strip()})
                    continue

                if current_event == "approval.request":
                    current_event = None
                    log.warning("Hermes requested interactive tool approval during glasses turn")
                    return "Αυτή η ενέργεια χρειάζεται επιβεβαίωση από το Mac σου."

                if current_event and current_event != "message":
                    current_event = None
                    continue

                current_event = None
                try:
                    chunk = json.loads(data_str)
                except json.JSONDecodeError:
                    continue
                if not isinstance(chunk, dict):
                    continue
                if chunk.get("error"):
                    log.error("Hermes mid-stream error: %s", chunk["error"])
                    raise RuntimeError(f"Hermes stream error: {chunk['error']}")
                choices = chunk.get("choices") or []
                if choices:
                    choice0 = choices[0] or {}
                    if choice0.get("finish_reason") == "error":
                        log.error("Hermes stream finished with error: %s", chunk)
                        raise RuntimeError("Hermes stream finished with error")
                    delta = choice0.get("delta") or {}
                    content = delta.get("content")
                    if content:
                        parts.append(content)
        return "".join(parts)

    async def _synthesize_local_tts(self, text: str) -> Optional[str]:
        token_name = f"{secrets.token_hex(32)}.wav"  # 256-bit ephemeral token
        out_path = self.temp_dir / token_name
        try:
            res = await self.audio_worker.call(
                {"op": "tts", "text": text, "output_path": str(out_path), "language": "auto"},
                timeout=self.config.tts_timeout,
            )
            if res.get("ok") and out_path.is_file():
                self.ephemeral_files[token_name] = EphemeralFile(
                    path=out_path,
                    expires_at=time.monotonic() + AUDIO_FILE_TTL_SECONDS,
                )
                return f"/files/{token_name}"
            log.warning("Chatterbox TTS returned error (%s); falling back to iOS TTS", res.get("error"))
            with contextlib.suppress(OSError):
                out_path.unlink(missing_ok=True)
        except asyncio.CancelledError:
            with contextlib.suppress(OSError):
                out_path.unlink(missing_ok=True)
            raise
        except Exception as exc:
            log.warning("Chatterbox TTS failed (%s); falling back to iOS TTS", exc)
            with contextlib.suppress(OSError):
                out_path.unlink(missing_ok=True)
        return None


def parse_args() -> argparse.Namespace:
    ap = argparse.ArgumentParser(description="Vision Bridge — Local Hermes + oMLX + Cohere 2 + Chatterbox Server")
    ap.add_argument("--host", default=os.environ.get("VISION_BRIDGE_HOST", "0.0.0.0"))
    ap.add_argument("--port", type=int, default=int(os.environ.get("VISION_BRIDGE_PORT", "18790")))
    ap.add_argument("--hermes-url", default=os.environ.get("HERMES_API_URL", "http://127.0.0.1:8642"))
    ap.add_argument("--model-profile", choices=list(MODEL_PROFILES.keys()), default=os.environ.get("VISION_BRIDGE_PROFILE", "qwen4-fast"))
    ap.add_argument("--tts-mode", choices=["chatterbox", "ios"], default=os.environ.get("VISION_BRIDGE_TTS", "chatterbox"))
    ap.add_argument("--allow-query-token", action="store_true", help="Allow legacy ?token= query auth (values are redacted from access logs — P12-T6 F-6)")
    ap.add_argument("--token-ttl", type=float, default=0.0,
                    help="Channel-token TTL in seconds; 0 = disabled (default, legacy behavior). "
                         ">0 rotates the token on expiry (previous token rejected; re-pair via the "
                         "status page). Env VISION_BRIDGE_TOKEN never expires.")
    ap.add_argument("--token-path", default=str(DEFAULT_TOKEN_PATH),
                    help="Persistent token file path (default ~/.config/vision-bridge/token)")
    ap.add_argument("--preload-stt", action="store_true", help="Warm-load Cohere Transcribe 2 at startup")
    ap.add_argument("--preload-tts", action="store_true", help="Warm-load Chatterbox Multilingual v3 at startup")
    return ap.parse_args()


def main() -> None:
    args = parse_args()
    token_path = Path(args.token_path)
    token, token_expiry = load_or_create_token_with_expiry(token_path, args.token_ttl)
    hermes_key = load_hermes_key()
    if not hermes_key:
        log.warning("API_SERVER_KEY not found in env or ~/.hermes/.env — Hermes calls will fail until set!")

    prof = MODEL_PROFILES[args.model_profile]
    cfg = BridgeConfig(
        host=args.host,
        port=args.port,
        hermes_url=args.hermes_url,
        hermes_key=hermes_key,
        model=prof["model"],
        provider=prof["provider"],
        model_profile=prof["id"],
        token=token,
        token_ttl_seconds=args.token_ttl,
        token_path=token_path,
        token_expires_at=token_expiry,
        tts_mode=args.tts_mode,
        disable_thinking=prof["id"].endswith("-fast"),
        allow_query_token=args.allow_query_token,
        preload_stt=args.preload_stt,
        preload_tts=args.preload_tts,
    )
    preferred_ip, _ = get_local_ips()
    log.info("Starting Vision Bridge on http://%s:%d (LAN: %s:%d)", cfg.host, cfg.port, preferred_ip, cfg.port)
    log.info("Model: %s | Hermes: %s | TTS: %s | STT: cohere-transcribe-2 | Token: [configured]", cfg.model, cfg.hermes_url, cfg.tts_mode)
    log.info("Open http://127.0.0.1:%d on this Mac for status & token copy", cfg.port)

    bridge = VisionBridgeApp(cfg)
    web.run_app(bridge.create_web_app(), host=cfg.host, port=cfg.port, print=None)


if __name__ == "__main__":
    main()
