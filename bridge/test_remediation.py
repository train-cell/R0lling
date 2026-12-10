"""P12-T6 remediation tests — bridge/server.py fixes (RED set first, then GREEN).

Covers the consolidated P12-T6 backlog (docs/merge-evidence/CONTINUITY.md):
  F-1        expired /files pop-without-unlink orphans TTS WAVs (unlink-before-pop)
  NF-2/H-1   PIL warning-zone decode amplification (hard 25MP cap, reject-before-decode)
  F-P12T3-4  static non-expiring bridge token (TTL + rotation; --token-ttl/--token-path)
  F-2        unauth /health information disclosure (minimal payload; auth → rich)
  F-3        limiter fairness (correct token never locked out; LRU-by-last-failure eviction)
  F-4        WS caps (per-IP concurrent-connection cap; per-conn message rate limit)
  F-6        ?token= values leaking into the aiohttp access log (redaction filter)
  F-11       origin allowlist accepts ANY localhost port (port pinning to the serving port)

R14: TestClient/TestServer only — NO port binding. All tokens are dummies (R7).
New-API tests fail with an explicit pytest.fail("... absent ... — RED") when the
mechanism does not exist yet (honest red for new features; no artificial breakage).
"""
from __future__ import annotations

import asyncio
import io
import json
import logging
import secrets
import time
from pathlib import Path

import aiohttp
import pytest
from aiohttp.test_utils import TestClient, TestServer
from PIL import Image

from server import (
    AuthRateLimiter,
    BridgeConfig,
    EphemeralFile,
    VisionBridgeApp,
    process_image_bytes,
)

DUMMY = "p12t6-dummy-token-0000000000000001"

# Intended production cap value; pre-fix the constant does not exist yet.
try:  # pragma: no cover - exercised by the RED run
    from server import MAX_WS_CLIENTS_PER_IP
except ImportError:  # pragma: no cover
    MAX_WS_CLIENTS_PER_IP = 8


def make_cfg(**overrides) -> BridgeConfig:
    base = dict(
        token=DUMMY,
        hermes_key="fake-hermes-key-1234567890abcdef",
        tts_mode="ios",
        audio_python=Path("/nonexistent/python"),
    )
    base.update(overrides)
    return BridgeConfig(**base)


# ─────────────────────────────────────────────────────────────────────────────
# F-1 — expired /files request must UNLINK the WAV (unlink-before-pop)
# ─────────────────────────────────────────────────────────────────────────────


@pytest.mark.asyncio
async def test_expired_file_request_unlinks_wav():
    """F-1: an expired-entry request pops the dict entry; the file MUST be unlinked
    in the same step (a popped-but-unlinked file is invisible to the GC forever)."""
    bridge = VisionBridgeApp(make_cfg())
    async with TestClient(TestServer(bridge.create_web_app())) as client:
        headers = {"Authorization": f"Bearer {DUMMY}"}

        # Expired entry → 404 AND file gone from disk.
        expired_name = f"{secrets.token_hex(32)}.wav"
        expired_path = bridge.temp_dir / expired_name
        expired_path.write_bytes(b"RIFF\x00\x00\x00\x00WAVEfake")
        bridge.ephemeral_files[expired_name] = EphemeralFile(
            path=expired_path, expires_at=time.monotonic() - 1
        )
        r = await client.get(f"/files/{expired_name}", headers=headers)
        assert r.status == 404
        assert not expired_path.exists(), (
            "F-1: expired /files request popped the dict entry WITHOUT unlinking — "
            "orphaned WAV (GC can never reclaim it)"
        )

        # Control: a live entry still serves 200 and stays on disk.
        live_name = f"{secrets.token_hex(32)}.wav"
        live_path = bridge.temp_dir / live_name
        live_path.write_bytes(b"RIFF\x00\x00\x00\x00WAVElive")
        bridge.ephemeral_files[live_name] = EphemeralFile(
            path=live_path, expires_at=time.monotonic() + 60
        )
        r2 = await client.get(f"/files/{live_name}", headers=headers)
        assert r2.status == 200
        assert live_path.exists()


# ─────────────────────────────────────────────────────────────────────────────
# NF-2 / H-1 — hard pixel cap, reject BEFORE decode
# ─────────────────────────────────────────────────────────────────────────────


@pytest.fixture(scope="module")
def oversized_png() -> bytes:
    """5001×5000 = 25,005,001 px — just over the 25MP cap (pre-fix: PIL warning
    zone, decoded with ~75MB RAM per 40KB file — the H-1 amplification shape)."""
    img = Image.new("RGB", (5001, 5000), color=(12, 34, 56))
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return buf.getvalue()


def test_pixel_cap_rejects_oversized_image_before_decode(oversized_png: bytes):
    """NF-2: >25MP must raise ValueError (reject-before-decode), not decode."""
    with pytest.raises(ValueError, match="pixel"):
        process_image_bytes(oversized_png)


def test_pixel_cap_allows_under_cap_image():
    """Control: 2MP image still processes (no regression of the happy path)."""
    img = Image.new("RGB", (1600, 1200), color=(9, 9, 9))
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=90)
    out = process_image_bytes(buf.getvalue())
    with Image.open(io.BytesIO(out)) as decoded:
        assert max(decoded.size) == 1024


@pytest.mark.asyncio
async def test_upload_rejects_oversized_image_with_400(oversized_png: bytes):
    """NF-2 e2e: /upload with a >25MP image returns 400 (never 204-decoded)."""
    bridge = VisionBridgeApp(make_cfg())
    async with TestClient(TestServer(bridge.create_web_app())) as client:
        form = aiohttp.FormData()
        form.add_field("image", oversized_png, filename="bomb.png", content_type="image/png")
        form.add_field("text", "pixel bomb probe")
        r = await client.post("/upload", data=form, headers={"Authorization": f"Bearer {DUMMY}"})
        assert r.status == 400, f"NF-2: oversized image not rejected before decode (status {r.status})"


# ─────────────────────────────────────────────────────────────────────────────
# F-P12T3-4 — token TTL + rotation (bridge issues/rotates with expiry)
# ─────────────────────────────────────────────────────────────────────────────


def test_token_ttl_loader_rotation_and_compat(tmp_path: Path):
    """F-P12T3-4 unit: load_or_create_token_with_expiry — create/reuse/rotate +
    v1 read-compat + env-token passthrough."""
    try:
        from server import load_or_create_token_with_expiry
    except ImportError:
        pytest.fail("F-P12T3-4: load_or_create_token_with_expiry does not exist (token TTL/rotation absent) — RED")

    token_file = tmp_path / "token"

    # Fresh file + ttl → v2 JSON with future expiry.
    tok1, exp1 = load_or_create_token_with_expiry(token_file, ttl_seconds=100.0)
    assert len(tok1) >= 24
    assert exp1 is not None and exp1 > time.monotonic()
    data = json.loads(token_file.read_text())
    assert data["token"] == tok1 and data["expires_at"] > time.time()
    assert oct(token_file.stat().st_mode & 0o777) == "0o600"

    # Reuse while unexpired (restart stability).
    tok2, _ = load_or_create_token_with_expiry(token_file, ttl_seconds=100.0)
    assert tok2 == tok1

    # Expired file → rotate (new token, refreshed expiry).
    data["expires_at"] = time.time() - 10
    token_file.write_text(json.dumps(data))
    tok3, exp3 = load_or_create_token_with_expiry(token_file, ttl_seconds=100.0)
    assert tok3 != tok1 and exp3 > time.monotonic()

    # v1 plain-text file + ttl>0 → rotate immediately (activating expiry).
    v1_file = tmp_path / "token_v1"
    v1_file.write_text("legacy-plain-token-0000000000000001\n")
    v1_file.chmod(0o600)
    tok4, exp4 = load_or_create_token_with_expiry(v1_file, ttl_seconds=100.0)
    assert tok4 != "legacy-plain-token-0000000000000001"
    assert exp4 is not None
    assert json.loads(v1_file.read_text())["token"] == tok4

    # v1 plain-text file + ttl==0 → unchanged behavior (read-compat, no expiry).
    v2_file = tmp_path / "token_v2"
    v2_file.write_text("legacy-plain-token-0000000000000002\n")
    tok5, exp5 = load_or_create_token_with_expiry(v2_file, ttl_seconds=0.0)
    assert tok5 == "legacy-plain-token-0000000000000002"
    assert exp5 is None

    # Env token wins and never expires (operator-managed).
    import os
    os.environ["VISION_BRIDGE_TOKEN"] = "env-dummy-token-0000000000000000001"
    try:
        tok6, exp6 = load_or_create_token_with_expiry(tmp_path / "unused", ttl_seconds=100.0)
        assert tok6 == "env-dummy-token-0000000000000000001"
        assert exp6 is None
    finally:
        del os.environ["VISION_BRIDGE_TOKEN"]


def test_token_rotation_rechmods_preexisting_world_readable_file(tmp_path: Path):
    """G5 self-review regression (F-7 class): rotating onto a PRE-EXISTING 0644 token
    file must restore mode 0600 — os.open(O_TRUNC, 0o600) keeps the old mode of an
    existing file (the 0600 argument applies at creation only)."""
    from server import load_or_create_token_with_expiry

    token_file = tmp_path / "token"
    token_file.write_text(json.dumps({"token": "x" * 32, "expires_at": time.time() - 100}))
    token_file.chmod(0o644)
    tok, exp = load_or_create_token_with_expiry(token_file, ttl_seconds=100.0)
    assert tok != "x" * 32, "expired v2 file must rotate"
    assert exp is not None
    assert oct(token_file.stat().st_mode & 0o777) == "0o600", (
        f"rotated token file left world-readable: {oct(token_file.stat().st_mode & 0o777)}"
    )


@pytest.mark.asyncio
async def test_token_ttl_rotation_rejects_old_token(tmp_path: Path):
    """F-P12T3-4 e2e: after TTL expiry the app rotates — old token 401, new token 200,
    v2 token file refreshed (re-pair flow: /token serves the new token)."""
    try:
        cfg = make_cfg(
            token_ttl_seconds=0.8,
            token_path=tmp_path / "token",
            token_expires_at=time.monotonic() + 0.8,
        )
    except TypeError:
        pytest.fail("F-P12T3-4: BridgeConfig lacks token TTL fields (rotation mechanism absent) — RED")

    bridge = VisionBridgeApp(cfg)
    old_token = cfg.token
    async with TestClient(TestServer(bridge.create_web_app())) as client:
        headers_old = {"Authorization": f"Bearer {old_token}"}
        assert (await client.get("/activity", headers=headers_old)).status == 200

        # ttl=0.8s: exactly ONE rotation fits in this 1.2s window (next would be ~1.6s),
        # so the post-sleep token read is stable (no rotation race).
        await asyncio.sleep(1.2)  # > ttl → rotation task fires once

        new_token = bridge.config.token
        assert new_token != old_token, "token did not rotate after TTL expiry"
        assert (await client.get("/activity", headers=headers_old)).status == 401, "old token still accepted post-expiry"
        assert (await client.get("/activity", headers={"Authorization": f"Bearer {new_token}"})).status == 200

        # /token (loopback) serves the NEW token → status page/pair link re-pair flow.
        tok_res = await client.get("/token", headers={"Host": "127.0.0.1:18790"})
        assert tok_res.status == 200
        assert (await tok_res.json())["token"] == new_token

        # v2 file refreshed with a future expiry.
        data = json.loads((tmp_path / "token").read_text())
        assert data["token"] == new_token
        assert data["expires_at"] > time.time()


# ─────────────────────────────────────────────────────────────────────────────
# F-2 — unauth /health minimal payload; authenticated callers keep the rich view
# ─────────────────────────────────────────────────────────────────────────────


@pytest.mark.asyncio
async def test_health_unauth_minimal_payload():
    """F-2: unauthenticated /health must NOT disclose model/provider/clients/hermes/uptime."""
    bridge = VisionBridgeApp(make_cfg())
    async with TestClient(TestServer(bridge.create_web_app())) as client:
        r = await client.get("/health")
        assert r.status == 200
        h = await r.json()
        assert set(h.keys()) == {"status"}, (
            f"F-2: unauth /health leaks {sorted(h.keys())} — must be minimal {{status:'ok'}}"
        )
        assert h["status"] == "ok"

        # Authenticated callers (ops/status-page follow-up) still get the rich payload.
        r2 = await client.get("/health", headers={"Authorization": f"Bearer {DUMMY}"})
        h2 = await r2.json()
        assert "model" in h2 and "clients" in h2 and "hermes" in h2


# ─────────────────────────────────────────────────────────────────────────────
# F-3 — limiter fairness
# ─────────────────────────────────────────────────────────────────────────────


@pytest.mark.asyncio
async def test_correct_token_not_locked_out_when_ip_blocked():
    """F-3: a client presenting the CORRECT token is never rate-limited (the limiter
    gates only attempts that cannot prove the secret)."""
    bridge = VisionBridgeApp(make_cfg())
    bridge.rate_limiter = AuthRateLimiter(max_failures=3, window_seconds=60.0)
    async with TestClient(TestServer(bridge.create_web_app())) as client:
        bad = {"Authorization": "Bearer wrong-token-xyz"}
        for _ in range(3):
            assert (await client.get("/activity", headers=bad)).status == 401
        assert (await client.get("/activity", headers=bad)).status == 429  # blocked

        good = {"Authorization": f"Bearer {DUMMY}"}
        assert (await client.get("/activity", headers=good)).status == 200, (
            "F-3: correct token locked out (429) while the IP is blocked"
        )


def test_limiter_evicts_oldest_last_failure_not_insertion_order():
    """F-3: when the IP table is full, evict the entry whose MOST RECENT failure is
    oldest — not insertion order (IP rotation must not evict active blocks first)."""
    rl = AuthRateLimiter(max_failures=3, window_seconds=60.0, max_ips=2)
    rl.record_failure("10.0.0.1")  # inserted first; older failure
    time.sleep(0.01)
    rl.record_failure("10.0.0.2")  # inserted second; newer failure
    time.sleep(0.01)
    rl.record_failure("10.0.0.1")  # refreshes 10.0.0.1's last-failure (now newest)

    # Table full (2 IPs) → adding a third must evict 10.0.0.2 (oldest last-failure),
    # NOT 10.0.0.1 (insertion-order-first under the old FIFO behavior).
    rl.record_failure("10.0.0.3")
    assert "10.0.0.2" not in rl._failures, (
        "F-3: eviction removed the wrong entry (insertion-order FIFO instead of last-failure LRU)"
    )
    assert "10.0.0.1" in rl._failures
    assert "10.0.0.3" in rl._failures


# ─────────────────────────────────────────────────────────────────────────────
# F-4 — WS caps: per-IP concurrent connections + per-connection message rate
# ─────────────────────────────────────────────────────────────────────────────


@pytest.mark.asyncio
async def test_ws_conn_cap_per_ip():
    """F-4: concurrent WS connections per IP are capped; the excess is rejected 429."""
    bridge = VisionBridgeApp(make_cfg())
    async with TestClient(TestServer(bridge.create_web_app())) as client:
        headers = {"Authorization": f"Bearer {DUMMY}"}
        conns = []
        try:
            for _ in range(MAX_WS_CLIENTS_PER_IP):
                ws = await client.ws_connect("/ws", headers=headers)
                await ws.receive_json(timeout=2)  # connected frame
                conns.append(ws)
            with pytest.raises(aiohttp.WSServerHandshakeError) as exc_info:
                await client.ws_connect("/ws", headers=headers)
            assert exc_info.value.status == 429, (
                f"F-4: connection beyond per-IP cap not rejected (status {exc_info.value.status})"
            )
        finally:
            for ws in conns:
                await ws.close()


@pytest.mark.asyncio
async def test_ws_message_rate_limit_closes_connection():
    """F-4: a connection exceeding the per-window message rate is closed (1008).
    Pre-fix: 125 messages are all accepted (no rate limit) → RED."""
    bridge = VisionBridgeApp(make_cfg())

    async def fast_hermes(*, source: str, text: str, image_jpeg):  # noqa: ARG001
        return "ok"

    bridge._call_hermes_stream = fast_hermes
    async with TestClient(TestServer(bridge.create_web_app())) as client:
        headers = {"Authorization": f"Bearer {DUMMY}"}
        async with client.ws_connect("/ws", headers=headers) as ws:
            await ws.receive_json(timeout=2)  # connected frame
            close_seen = False
            for i in range(125):
                try:
                    await ws.send_json({"id": f"rl-{i}", "text": f"m{i}", "source": "iphone"})
                except Exception:
                    close_seen = True
                    break
                try:
                    while True:
                        msg = await ws.receive(timeout=0.02)
                        if msg.type in (
                            aiohttp.WSMsgType.CLOSED,
                            aiohttp.WSMsgType.CLOSING,
                            aiohttp.WSMsgType.CLOSE,
                        ):
                            close_seen = True
                            break
                except asyncio.TimeoutError:
                    pass
                except Exception:
                    close_seen = True
                    break
                if close_seen:
                    break
            assert close_seen, (
                "F-4: WS message rate limit never triggered (125 messages accepted on one connection)"
            )


# ─────────────────────────────────────────────────────────────────────────────
# F-6 — ?token= values must never reach the access log
# ─────────────────────────────────────────────────────────────────────────────


def test_access_log_filter_redacts_query_token():
    """F-6: the aiohttp access-log filter redacts token= query values."""
    try:
        from server import _AccessTokenRedactionFilter
    except ImportError:
        pytest.fail("F-6: _AccessTokenRedactionFilter does not exist (access-log redaction absent) — RED")

    f = _AccessTokenRedactionFilter()
    record = logging.LogRecord(
        "aiohttp.access",
        logging.INFO,
        __file__,
        1,
        '%s "%s" %s %s "%s" "%s"',
        ("127.0.0.1", "GET /activity?token=SUPERSECRET-VALUE-123 HTTP/1.1", 401, 280, "-", "curl/8.7.1"),
        None,
    )
    assert f.filter(record) is True
    msg = record.getMessage()
    assert "SUPERSECRET-VALUE-123" not in msg, f"F-6: token still in access-log line: {msg}"
    assert "[REDACTED]" in msg


# ─────────────────────────────────────────────────────────────────────────────
# F-11 — origin allowlist pins the localhost PORT to the serving port
# ─────────────────────────────────────────────────────────────────────────────


@pytest.mark.asyncio
async def test_origin_allowlist_pins_localhost_port():
    """F-11: loopback Origins with a foreign port are rejected on /token and /ws;
    the serving-port Origin still passes."""
    bridge = VisionBridgeApp(make_cfg())  # default port 18790
    async with TestClient(TestServer(bridge.create_web_app())) as client:
        # /token: loopback origin, WRONG port → 403 (pre-fix: 200).
        r = await client.get(
            "/token",
            headers={"Host": "127.0.0.1:18790", "Origin": "http://127.0.0.1:54321"},
        )
        assert r.status == 403, "F-11: any-port localhost origin accepted on /token"

        # Control: serving-port origin → 200.
        r2 = await client.get(
            "/token",
            headers={"Host": "127.0.0.1:18790", "Origin": "http://127.0.0.1:18790"},
        )
        assert r2.status == 200

        # /ws: loopback origin, foreign port + valid token → 403 (pre-fix: accepted).
        with pytest.raises(aiohttp.WSServerHandshakeError) as exc_info:
            await client.ws_connect(
                "/ws",
                headers={
                    "Authorization": f"Bearer {DUMMY}",
                    "Host": "127.0.0.1:18790",
                    "Origin": "http://localhost:9999",
                },
            )
        assert exc_info.value.status == 403, "F-11: any-port localhost WS origin accepted"
