"""Automated unit & integration tests for Vision Bridge server (security, wire contract, resilience)."""
from __future__ import annotations

import asyncio
import base64
import io
import json
import secrets
import time
from pathlib import Path
from unittest.mock import AsyncMock

import aiohttp
import pytest
from aiohttp.test_utils import TestClient, TestServer
from PIL import Image

from server import (
    AudioWorkerClient,
    AuthRateLimiter,
    BridgeConfig,
    EphemeralFile,
    VisionBridgeApp,
    clean_reply_for_display_and_speech,
    process_image_bytes,
    sanitize_user_text,
)


def make_jpeg(width: int = 1600, height: int = 1200) -> bytes:
    img = Image.new("RGB", (width, height), color=(180, 40, 60))
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=90)
    return buf.getvalue()


def test_process_image_resizes_and_validates():
    raw = make_jpeg(2000, 1000)
    out = process_image_bytes(raw)
    with Image.open(io.BytesIO(out)) as img:
        assert max(img.size) == 1024
        assert img.format == "JPEG"


def test_process_image_rejects_corrupt_bytes():
    with pytest.raises(ValueError):
        process_image_bytes(b"not-a-valid-image-payload")


def test_sanitize_strips_legacy_mode_wrapper():
    raw = "[Mode: General] You are a versatile AI assistant.\n\nUser: Τι βλέπεις μπροστά μου;"
    assert sanitize_user_text(raw) == "Τι βλέπεις μπροστά μου;"


def test_clean_reply_strips_think_tags():
    assert clean_reply_for_display_and_speech("<think>hmm</think> Βλέπω ένα φλιτζάνι.") == "Βλέπω ένα φλιτζάνι."


def test_rate_limiter_blocks_and_evicts():
    rl = AuthRateLimiter(max_failures=3, window_seconds=0.05, max_ips=2)
    for _ in range(3):
        rl.record_failure("10.0.0.1")
    assert rl.is_blocked("10.0.0.1")
    time.sleep(0.06)
    assert not rl.is_blocked("10.0.0.1")
    assert "10.0.0.1" not in rl._failures


@pytest.mark.asyncio
async def test_audio_worker_resets_on_cancellation():
    """Cancelling an in-flight AudioWorkerClient.call must kill/reset the subprocess to prevent stdout desync."""
    fake_script = Path(__file__).resolve().parent / ".tmp_slow_worker.py"
    fake_script.write_text(
        "import json, sys, time\n"
        "for line in sys.stdin:\n"
        "    req = json.loads(line)\n"
        "    if req.get('op') == 'slow':\n"
        "        time.sleep(5)\n"
        "    print(json.dumps({'ok': True, 'echo': req.get('id')}), flush=True)\n",
        encoding="utf-8",
    )
    try:
        worker = AudioWorkerClient(Path(sys.executable), fake_script)
        t = asyncio.create_task(worker.call({"op": "slow", "id": "A"}, timeout=10.0))
        await asyncio.sleep(0.15)
        t.cancel()
        with pytest.raises(asyncio.CancelledError):
            await t
        # Next call must get a fresh worker and receive "B", never stale "A"
        res = await worker.call({"op": "fast", "id": "B"}, timeout=5.0)
        assert res == {"ok": True, "echo": "B"}
        await worker.close()
    finally:
        fake_script.unlink(missing_ok=True)


import sys
from audio_worker import _clean_for_speech


def test_clean_for_speech_strips_urls_and_markdown():
    raw = "Δες το [σύνδεσμο](https://example.com/secret?a=1) ή https://evil.test/foo και **τέλεια**!"
    cleaned = _clean_for_speech(raw)
    assert "https://" not in cleaned
    assert "example.com" not in cleaned
    assert "σύνδεσμο" in cleaned
    assert "τέλεια" in cleaned


@pytest.mark.asyncio
async def test_tailscale_proxy_security_and_cswsh():
    """Verify reverse-proxy (Tailscale Serve) requests can NEVER read /token, WS rejects foreign Origins, and rate limit returns 429."""
    cfg = BridgeConfig(
        token="test-secret-token-1234567890abcdef",
        hermes_key="fake-hermes-key-1234567890abcdef",
        tts_mode="ios",
        audio_python=Path("/nonexistent/python"),
    )
    bridge = VisionBridgeApp(cfg)
    bridge.rate_limiter = AuthRateLimiter(max_failures=3, window_seconds=60.0)

    async with TestClient(TestServer(bridge.create_web_app())) as client:
        # 1. Proxied loopback requests to /token MUST be rejected (Tailscale Serve safety!)
        for hdr_name, hdr_val in [
            ("X-Forwarded-For", "100.64.0.12"),
            ("Tailscale-User-Login", "john@example.com"),
            ("Forwarded", "for=100.64.0.12"),
            ("X-Real-IP", "100.64.0.12"),
            ("Via", "1.1 tailscale"),
        ]:
            res = await client.get("/token", headers={"Host": "127.0.0.1:18790", hdr_name: hdr_val})
            assert res.status == 403, f"/token leaked when {hdr_name} was set!"

        # 2. /local-ip allows direct loopback, blocks proxied unauth, allows proxied WITH valid Bearer
        assert (await client.get("/local-ip", headers={"Host": "127.0.0.1:18790"})).status == 200
        assert (await client.get("/local-ip", headers={"Host": "mac.ts.net", "X-Forwarded-For": "100.64.0.5"})).status == 401
        assert (await client.get(
            "/local-ip",
            headers={"Host": "mac.ts.net", "X-Forwarded-For": "100.64.0.5", "Authorization": f"Bearer {cfg.token}"},
        )).status == 200

        # 3. WebSocket CSWSH: foreign browser Origin rejected with 403 even with valid Bearer token
        headers = {"Authorization": f"Bearer {cfg.token}"}
        evil_ws = await client.get("/ws", headers={**headers, "Origin": "https://attacker.example"})
        assert evil_ws.status == 403

        # Same-host Tailscale Origin or native client (no Origin) succeeds
        async with client.ws_connect("/ws", headers={**headers, "Host": "mac.ts.net", "Origin": "https://mac.ts.net"}) as ws:
            msg = await ws.receive_json(timeout=2)
            assert msg == {"type": "status", "status": "connected"}

        # 4. Rate limiter returns 429 after max_failures and isolates Tailscale users
        ts_bad = {"Tailscale-User-Login": "attacker@ts", "Authorization": "Bearer wrong"}
        for _ in range(3):
            assert (await client.get("/activity", headers=ts_bad)).status == 401
        assert (await client.get("/activity", headers=ts_bad)).status == 429
        # Legitimate different Tailscale user is NOT blocked by attacker's lockout
        ts_good = {"Tailscale-User-Login": "john@ts", "Authorization": f"Bearer {cfg.token}"}
        assert (await client.get("/activity", headers=ts_good)).status == 200


@pytest.mark.asyncio
async def test_barge_in_reconnect_and_config_validation():
    """Verify barge-in cancellation, WS disconnect/reconnect recovery, invalid config 400s, and bidirectional broadcasts."""
    cfg = BridgeConfig(
        token="test-secret-token-1234567890abcdef",
        hermes_key="fake-hermes-key-1234567890abcdef",
        tts_mode="ios",
        audio_python=Path("/nonexistent/python"),
    )
    bridge = VisionBridgeApp(cfg)
    cancelled_first = asyncio.Event()

    async def slow_then_fast(*, source: str, text: str, image_jpeg):
        if "slow" in text:
            try:
                await asyncio.sleep(10)
                return "too late"
            except asyncio.CancelledError:
                cancelled_first.set()
                raise
        return f"fast:{text}"

    bridge._call_hermes_stream = slow_then_fast
    headers = {"Authorization": f"Bearer {cfg.token}"}

    async with TestClient(TestServer(bridge.create_web_app())) as client:
        # Invalid tts_mode / model_profile return 400 (never silently 200)
        assert (await client.post("/config/audio", json={"tts_mode": "elevenlabs"}, headers=headers)).status == 400
        assert (await client.post("/config/audio", json={"model_profile": "gpt-4o"}, headers=headers)).status == 400

        # Valid config change broadcasts model:<id> and tts:<mode> to connected WS clients
        async with client.ws_connect("/ws", headers=headers) as ws:
            assert (await ws.receive_json(timeout=2)) == {"type": "status", "status": "connected"}

            res = await client.post(
                "/config/audio",
                json={"tts_mode": "chatterbox", "model_profile": "sage-fast"},
                headers=headers,
            )
            assert res.status == 200
            ev_a = await ws.receive_json(timeout=2)
            ev_b = await ws.receive_json(timeout=2)
            assert {ev_a["status"], ev_b["status"]} == {"tts:chatterbox", "model:sage-fast"}

            # Restore ios mode for fast turn test
            await client.post("/config/audio", json={"tts_mode": "ios", "model_profile": "qwen4-fast"}, headers=headers)
            await ws.receive_json(timeout=2)
            await ws.receive_json(timeout=2)

            # Barge-in test: start slow turn, immediately supersede with fast turn -> first cancelled!
            await ws.send_json({"id": "t1", "text": "slow question", "source": "rayban"})
            await ws.receive_json(timeout=2)  # thinking
            await ws.send_json({"id": "t2", "text": "quick", "source": "rayban"})
            await asyncio.wait_for(cancelled_first.wait(), timeout=2.0)

            got_reply = None
            for _ in range(4):
                m = await ws.receive_json(timeout=2)
                if m.get("type") == "reply":
                    got_reply = m
                    break
            assert got_reply is not None
            assert got_reply["id"] == "t2"
            assert got_reply["text"] == "fast:quick"

        # Reconnect cleanly after WS close (simulating Wi-Fi <-> 5G transition)
        assert len(bridge.ws_clients) == 0
        async with client.ws_connect("/ws", headers=headers) as ws2:
            assert (await ws2.receive_json(timeout=2)) == {"type": "status", "status": "connected"}
            assert len(bridge.ws_clients) == 1

        # /hermes/info reports hermes_reachable=False cleanly when Hermes port is unreachable
        cfg.hermes_url = "http://127.0.0.1:1"
        info_res = await client.get("/hermes/info", headers=headers)
        assert info_res.status == 200
        info = await info_res.json()
        assert info["hermes_reachable"] is False
        assert info["ok"] is False


@pytest.mark.asyncio
async def test_security_and_wire_contract():
    cfg = BridgeConfig(
        token="test-secret-token-1234567890abcdef",
        hermes_key="fake-hermes-key-1234567890abcdef",
        tts_mode="ios",
        audio_python=Path("/nonexistent/python"),
    )
    bridge = VisionBridgeApp(cfg)
    bridge._call_hermes_stream = AsyncMock(return_value="Βλέπω ένα κόκκινο τετράγωνο.")

    async with TestClient(TestServer(bridge.create_web_app())) as client:
        # 1. /health unauth returns the MINIMAL payload (P12-T6 F-2 trim: no
        #    model/provider/clients/hermes/uptime disclosure to LAN peers) + security
        #    headers; authenticated callers keep the rich VisionClaude-compatible fields.
        r = await client.get("/health")
        assert r.status == 200
        assert r.headers.get("X-Content-Type-Options") == "nosniff"
        assert r.headers.get("X-Frame-Options") == "DENY"
        h = await r.json()
        assert h == {"status": "ok"}, f"P12-T6 F-2 contract: unauth /health must be minimal, got {sorted(h)}"
        r_health_auth = await client.get("/health", headers={"Authorization": f"Bearer {cfg.token}"})
        h_auth = await r_health_auth.json()
        assert h_auth["status"] == "ok"
        assert h_auth["mode"] == "channel"
        assert h_auth["model"] == "Qwen4-35B-A3B-oQ6e-mtp"

        # 2. /token loopback check + DNS rebinding protection
        tok_ok = await client.get("/token", headers={"Host": "127.0.0.1:18790"})
        assert tok_ok.status == 200
        assert tok_ok.headers.get("Cache-Control") == "no-store"
        assert (await tok_ok.json())["token"] == cfg.token

        # Spoofed Host (DNS rebinding) rejected with 403
        tok_rebind = await client.get("/token", headers={"Host": "evil.example:18790"})
        assert tok_rebind.status == 403
        # Cross-site Sec-Fetch-Site rejected with 403
        tok_xsite = await client.get("/token", headers={"Host": "127.0.0.1:18790", "Sec-Fetch-Site": "cross-site"})
        assert tok_xsite.status == 403
        # Foreign Origin rejected with 403
        tok_origin = await client.get("/token", headers={"Host": "127.0.0.1:18790", "Origin": "https://evil.example"})
        assert tok_origin.status == 403

        # 3. Auth enforcement on /activity, /ws, /upload, /files/*, /config/audio
        assert (await client.get("/activity")).status == 401
        assert (await client.get("/ws")).status == 401
        assert (await client.post("/upload")).status == 401
        assert (await client.post("/config/audio", json={"tts_mode": "ios"})).status == 401
        assert (await client.get(f"/activity?token={cfg.token}")).status == 401

        headers = {"Authorization": f"Bearer {cfg.token}"}

        # 4. /files/* requires auth + valid 64-hex token + TTL
        tok_file = f"{secrets.token_hex(32)}.wav"
        wav_path = bridge.temp_dir / tok_file
        wav_path.write_bytes(b"RIFF\x00\x00\x00\x00WAVE")
        bridge.ephemeral_files[tok_file] = EphemeralFile(path=wav_path, expires_at=time.monotonic() + 60)

        assert (await client.get(f"/files/{tok_file}")).status == 401
        ok_wav = await client.get(f"/files/{tok_file}", headers=headers)
        assert ok_wav.status == 200
        assert await ok_wav.read() == b"RIFF\x00\x00\x00\x00WAVE"
        assert (await client.get("/files/../../etc/passwd", headers=headers)).status == 404
        assert (await client.get("/files/not-valid.wav", headers=headers)).status == 404

        # Expired file returns 404
        bridge.ephemeral_files[tok_file].expires_at = time.monotonic() - 1
        assert (await client.get(f"/files/{tok_file}", headers=headers)).status == 404

        # 5. Non-object JSON cleanly returns 400 (never 500)
        assert (await client.post("/config/audio", data="[]", headers={**headers, "Content-Type": "application/json"})).status == 400
        assert (await client.post("/message", data="null", headers={**headers, "Content-Type": "application/json"})).status == 400
        assert (await client.post("/upload", data="x", headers={**headers, "Content-Type": "multipart/form-data"})).status == 400

        # Valid /config/audio update & /models + /config/model switcher
        cfg_res = await client.post("/config/audio", json={"tts_mode": "ios", "disable_thinking": True}, headers=headers)
        assert cfg_res.status == 200
        assert (await cfg_res.json())["disable_thinking"] is True

        models_res = await client.get("/models", headers=headers)
        assert models_res.status == 200
        models_data = await models_res.json()
        assert models_data["active_profile"] == "qwen4-fast"
        assert any(p["id"] == "sage-fast" for p in models_data["profiles"])

        sw_res = await client.post("/config/model", json={"profile": "sage-fast"}, headers=headers)
        assert sw_res.status == 200
        sw_data = await sw_res.json()
        assert sw_data["model"] == "Sage-A1.5-Q8_0"
        assert sw_data["provider"] == "lab-sage-fast"

        assert (await client.post("/config/model", json={"profile": "evil-model"}, headers=headers)).status == 400
        # Restore qwen4-fast
        assert (await client.post("/config/model", json={"profile": "qwen4-fast"}, headers=headers)).status == 200

        # 6. WS handshake sends mandatory status=connected and handles turn + non-dict JSON safely
        async with client.ws_connect("/ws", headers=headers) as ws:
            handshake = await ws.receive_json(timeout=2)
            assert handshake == {"type": "status", "status": "connected"}

            # Non-dict JSON must not drop the socket
            await ws.send_str("[]")

            b64 = base64.b64encode(make_jpeg(800, 600)).decode()
            await ws.send_json({
                "id": "ios-1",
                "text": "[Mode: General] English prompt...\n\nUser: Τι βλέπεις;",
                "source": "rayban",
                "image": b64,
            })

            thinking = await ws.receive_json(timeout=2)
            assert thinking["type"] == "thinking"
            reply = await ws.receive_json(timeout=2)
            assert reply["type"] == "reply"
            assert reply["id"] == "ios-1"
            assert "κόκκινο τετράγωνο" in reply["text"]
            assert "audio_url" not in reply

            call_kwargs = bridge._call_hermes_stream.call_args.kwargs
            assert call_kwargs["text"] == "Τι βλέπεις;"
            assert call_kwargs["source"] == "rayban"
            assert call_kwargs["image_jpeg"] is not None

            # 7. POST /upload returns EXACT 204 No Content
            form = aiohttp.FormData()
            form.add_field("id", "ios-2")
            form.add_field("text", "Τι κρατάω;")
            form.add_field("source", "iphone")
            form.add_field("image", make_jpeg(1200, 900), filename="frame.jpg", content_type="image/jpeg")
            up = await client.post("/upload", data=form, headers=headers)
            assert up.status == 204

            ev1 = await ws.receive_json(timeout=2)
            assert ev1["type"] == "thinking"
            ev2 = await ws.receive_json(timeout=2)
            assert ev2["type"] == "reply"
            assert ev2["id"] == "ios-2"

            # 8. Path traversal source rejected with 400
            bad_form = aiohttp.FormData(quote_fields=False)
            bad_form.add_field("text", "hi")
            bad_form.add_field("source", "../../../etc")
            bad_form.add_field("image", make_jpeg(64, 64), filename="f.jpg", content_type="image/jpeg")
            assert (await client.post("/upload", data=bad_form, headers=headers)).status == 400

            # 9. Non-multipart /upload cleanly returns 400
            assert (await client.post("/upload", data={"text": "hi"}, headers=headers)).status == 400

            # 10. Session reset rotates Hermes session ID
            old_sid = bridge.sessions["rayban"]
            await ws.send_json({"type": "reset", "source": "rayban"})
            reset_ev = await ws.receive_json(timeout=2)
            assert reset_ev == {"type": "status", "status": "session_reset"}
            assert bridge.sessions["rayban"] != old_sid
