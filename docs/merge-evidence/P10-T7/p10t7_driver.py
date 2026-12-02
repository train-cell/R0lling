#!/usr/bin/env python3
"""P10-T7 backend functional validation driver (black-box, disposable instances).

Orchestrates the full contract sequence from plan §8 P10-T7 against a REAL
bridge (run.sh launch) + MOCK Hermes, then kills everything and verifies ports:

  A  public endpoints (no auth): /health, / status page
  B  WS auth battery: no-token 401 / wrong-token 401 / correct upgrade+connected
  C  image upload turn: POST /upload (JPEG) -> 204 -> WS thinking+reply (image seen)
  D  audio upload turn: POST /upload (16kHz WAV) -> 204 -> WS transcript (REAL Cohere STT)+reply
  E  direct POST /transcribe (REAL Cohere) -> 200 {ok,engine,text,language,ms};
     explicit en-US -> 'en' normalization (E1b); no-auth 401. The auto-path
     language echo is the pre-existing P4-T4 finding (recorded, not fixed).
  F  WS text turn -> reply with audio_url (Chatterbox TTS, preloaded) -> GET /files/<hex>.wav 200 RIFF; no-auth 401
  G  status endpoints: /activity (turns recorded, has_image), /models, /hermes/info
  H  no-token slice: protected endpoints 401 (activity/models/message/upload/files), /health + / 200
  I  Hermes-down slice: kill mock mid-session -> WS turn -> graceful typed reply, bridge alive, /health hermes=unreachable

R14: disposable ports only (args), dummy tokens via env, live :18790 never
contacted (lsof inspection only). R7: token values are never printed.
Exit 0 only when every step verdict is PASS (FALLBACK on TTS = deviation, exit 1).
"""
from __future__ import annotations

import argparse
import asyncio
import io
import json
import os
import signal
import socket
import subprocess
import sys
import time
from pathlib import Path

import aiohttp
from PIL import Image, ImageDraw

REPO = Path(__file__).resolve().parents[3]
BRIDGE_DIR = REPO / "bridge"
VENV_PY = BRIDGE_DIR / ".venv" / "bin" / "python"
RUN_SH = BRIDGE_DIR / "run.sh"
MOCK_HERMES = Path(__file__).resolve().parent / "mock_hermes.py"
WAV_FIXTURE = Path(__file__).resolve().parent / "fixtures" / "en-short-16k.wav"
EVIDENCE = Path(__file__).resolve().parent

DUMMY_TOKEN = "p10t7-dummy-token-not-real"
DUMMY_HERMES_KEY = "p10t7-dummy-hermes-key-not-real"
WRONG_TOKEN = "p10t7-definitely-wrong-token"
LIVE_BRIDGE_PORT = 18790

GRACEFUL_HERMES_DOWN_TEXT = "Υπήρξε ένα πρόβλημα σύνδεσης με το Hermes"
STEP_TIMEOUT = 90.0

_results: list[tuple[str, str, str, str]] = []  # (step, name, verdict, detail)


def record(step: str, name: str, ok: bool | str, detail: str) -> None:
    verdict = "PASS" if ok is True else ("FAIL" if ok is False else str(ok))
    _results.append((step, name, verdict, detail))
    print(f"STEP {step} | {name} | {verdict} | {detail}", flush=True)


def port_free(port: int) -> bool:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.settimeout(1.0)
        return s.connect_ex(("127.0.0.1", port)) != 0


def live_bridge_pid() -> str:
    """Read-only lsof inspection of the user's live bridge — NEVER contacted."""
    try:
        out = subprocess.run(
            ["lsof", "-nP", "-iTCP:%d" % LIVE_BRIDGE_PORT, "-sTCP:LISTEN", "-t"],
            capture_output=True, text=True, timeout=5,
        ).stdout.strip()
    except Exception:
        return "?"
    return out or "none"


def make_test_frame() -> bytes:
    """simulator.py make_test_frame pattern (P9-T1 proven): 800x600 JPEG, red rectangle + blue circle."""
    img = Image.new("RGB", (800, 600), color=(245, 247, 250))
    d = ImageDraw.Draw(img)
    d.rectangle([60, 60, 320, 260], fill=(220, 45, 45), outline=(10, 10, 10), width=5)
    d.ellipse([420, 90, 690, 360], fill=(35, 115, 230), outline=(10, 10, 10), width=5)
    d.text((80, 410), "P10T7 TEST FRAME", fill=(15, 15, 15))
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=80)
    return buf.getvalue()


async def wait_health(session: aiohttp.ClientSession, port: int, timeout: float = 45.0) -> dict:
    url = f"http://127.0.0.1:{port}/health"
    deadline = time.monotonic() + timeout
    last = ""
    while time.monotonic() < deadline:
        try:
            async with session.get(url) as r:
                if r.status == 200:
                    return await r.json()
                last = f"status={r.status}"
        except Exception as exc:
            last = type(exc).__name__
        await asyncio.sleep(0.5)
    raise RuntimeError(f"bridge /health not ready within {timeout}s ({last})")


async def collect_until_reply(ws: aiohttp.ClientWebSocketResponse, msg_id: str) -> list[dict]:
    frames: list[dict] = []
    deadline = time.monotonic() + STEP_TIMEOUT
    while time.monotonic() < deadline:
        msg = await ws.receive(timeout=min(10.0, max(0.5, deadline - time.monotonic())))
        if msg.type != aiohttp.WSMsgType.TEXT:
            continue
        data = json.loads(msg.data)
        frames.append(data)
        if data.get("type") == "reply" and data.get("id") == msg_id:
            return frames
    raise RuntimeError(f"no reply frame for id={msg_id} within {STEP_TIMEOUT}s; got {[f.get('type') for f in frames]}")


async def run_phases(session: aiohttp.ClientSession, bridge_port: int, mock_port: int,
                     label: str, mock_proc: subprocess.Popen, frame_jpeg: bytes) -> None:
    base = f"http://127.0.0.1:{bridge_port}"
    hdrs = {"Authorization": f"Bearer {DUMMY_TOKEN}"}

    # ── Phase A: public endpoints (no auth) ────────────────────────────────
    t0 = time.monotonic()
    async with session.get(f"{base}/health") as r:
        body = await r.json()
        ok = (r.status == 200 and body.get("status") == "ok"
              and body.get("hermes") == "connected"
              and body.get("tts") is True and body.get("stt_engine") == "cohere-transcribe-2"
              and bool(body.get("model")) and isinstance(body.get("uptime"), (int, float)))
        record("A1", "GET /health no-auth", ok,
               f"status={r.status} hermes={body.get('hermes')} tts={body.get('tts')} "
               f"stt={body.get('stt_engine')} model={body.get('model')} profile={body.get('model_profile')} "
               f"uptime={body.get('uptime')} ({time.monotonic()-t0:.2f}s)")

    async with session.get(f"{base}/") as r:
        text = await r.text()
        record("A2", "GET / status page no-auth", r.status == 200 and len(text) > 0,
               f"status={r.status} bytes={len(text)} content-type={r.headers.get('Content-Type')}")

    # ── Phase B: WS auth battery (P9-T1 ws_probe pattern) ─────────────────
    async with session.get(f"{base}/ws") as r:
        record("B1", "WS handshake no-token", r.status == 401, f"status={r.status} (expect 401)")
    async with session.get(f"{base}/ws", headers={"Authorization": f"Bearer {WRONG_TOKEN}"}) as r:
        record("B2", "WS handshake wrong-token", r.status == 401, f"status={r.status} (expect 401)")

    ws = await session.ws_connect(f"ws://127.0.0.1:{bridge_port}/ws", headers=hdrs)
    first = await ws.receive_json(timeout=10)
    record("B3", "WS handshake correct-token", first == {"type": "status", "status": "connected"},
           f"first frame={json.dumps(first, ensure_ascii=False)}")

    # ── Phase C: image upload turn ────────────────────────────────────────
    t0 = time.monotonic()
    form = aiohttp.FormData()
    form.add_field("id", "p10t7-img-1")
    form.add_field("source", "iphone")
    form.add_field("text", "Ti blepeis stin eikona?")
    form.add_field("image", frame_jpeg, filename="frame.jpg", content_type="image/jpeg")
    async with session.post(f"{base}/upload", data=form, headers=hdrs) as r:
        record("C1", "POST /upload image+text (token)", r.status == 204, f"status={r.status} (expect 204 No Content)")
    frames = await collect_until_reply(ws, "p10t7-img-1")
    thinking = [f for f in frames if f.get("type") == "thinking"]
    reply = next(f for f in frames if f.get("type") == "reply")
    ok = (len(thinking) >= 1 and "red rectangle and a blue circle" in reply.get("text", ""))
    record("C2", "WS image turn: thinking+reply (mock saw image)", ok,
           f"thinking={[f.get('text') for f in thinking]} reply_text={reply.get('text')!r} "
           f"audio_url={'yes' if reply.get('audio_url') else 'no'} ({time.monotonic()-t0:.2f}s)")

    # ── Phase D: audio upload turn (REAL Cohere STT inside the turn) ─────
    t0 = time.monotonic()
    wav_bytes = WAV_FIXTURE.read_bytes()
    form = aiohttp.FormData()
    form.add_field("id", "p10t7-aud-1")
    form.add_field("source", "iphone")
    form.add_field("audio", wav_bytes, filename="en-short-16k.wav", content_type="audio/wav")
    async with session.post(f"{base}/upload", data=form, headers=hdrs) as r:
        record("D1", "POST /upload audio (token)", r.status == 204, f"status={r.status} (expect 204 No Content)")
    frames = await collect_until_reply(ws, "p10t7-aud-1")
    transcript = next((f for f in frames if f.get("type") == "transcript"), None)
    reply = next(f for f in frames if f.get("type") == "reply")
    tr_text = (transcript or {}).get("text", "")
    ok = (transcript is not None and "hello world" in tr_text.lower()
          and "text-only turn acknowledged" in reply.get("text", ""))
    record("D2", "WS audio turn: transcript (real STT)+reply", ok,
           f"transcript={tr_text!r} reply_text={reply.get('text')!r} ({time.monotonic()-t0:.2f}s)")

    # ── Phase E: direct /transcribe (REAL Cohere) ─────────────────────────
    # NOTE (R9, source audio_worker.py:148+165): the Cohere branch echoes the
    # NORMALIZED REQUESTED language ("auto" stays "auto"); only the whisper
    # fallback branch returns the detected language. This asymmetry is the
    # PRE-EXISTING documented P4-T4 finding — bridge is DO-NOT-EDIT, so E1
    # asserts the actual contract (transcription correctness + engine) and
    # records the language field; E1b pins the explicit-language normalization
    # path (P4-T2: en-US -> en).
    t0 = time.monotonic()
    form = aiohttp.FormData()
    form.add_field("language", "auto")
    form.add_field("audio", wav_bytes, filename="en-short-16k.wav", content_type="audio/wav")
    async with session.post(f"{base}/transcribe", data=form, headers=hdrs) as r:
        body = await r.json()
        ok = (r.status == 200 and body.get("ok") is True
              and body.get("engine") == "cohere-transcribe-2"
              and "hello world" in str(body.get("text", "")).lower()
              and isinstance(body.get("ms"), (int, float)))
        lang_note = "" if body.get("language") == "en" else (
            f" | language field={body.get('language')!r} echoes requested 'auto' — PRE-EXISTING P4-T4 "
            f"finding (audio_worker.py:165), documented, bridge DO-NOT-EDIT")
        record("E1", "POST /transcribe WAV auto (token)", ok,
               f"status={r.status} engine={body.get('engine')} text={body.get('text')!r} "
               f"ms={body.get('ms')} ({time.monotonic()-t0:.2f}s){lang_note}")
    form = aiohttp.FormData()
    form.add_field("language", "en-US")
    form.add_field("audio", wav_bytes, filename="en-short-16k.wav", content_type="audio/wav")
    async with session.post(f"{base}/transcribe", data=form, headers=hdrs) as r:
        body = await r.json()
        ok = (r.status == 200 and body.get("ok") is True
              and "hello world" in str(body.get("text", "")).lower()
              and body.get("language") == "en")
        record("E1b", "POST /transcribe WAV explicit en-US (token)", ok,
               f"status={r.status} language={body.get('language')!r} (expect 'en' — P4-T2 normalization) "
               f"text={body.get('text')!r}")
    async with session.post(f"{base}/transcribe", data=aiohttp.FormData()) as r:
        record("E2", "POST /transcribe no-auth", r.status == 401, f"status={r.status} (expect 401)")

    # ── Phase F: text turn + TTS file (Chatterbox, preloaded) ─────────────
    t0 = time.monotonic()
    await ws.send_json({"id": "p10t7-tts-1", "text": "Kalimera", "source": "iphone"})
    frames = await collect_until_reply(ws, "p10t7-tts-1")
    reply = next(f for f in frames if f.get("type") == "reply")
    audio_url = reply.get("audio_url")
    if audio_url:
        async with session.get(f"{base}{audio_url}", headers=hdrs) as r:
            data = await r.read()
            ok = (r.status == 200 and data[:4] == b"RIFF" and len(data) > 1000)
            out = EVIDENCE / f"{label}-tts-reply.wav"
            if ok:
                out.write_bytes(data)
            record("F1", "WS text turn -> TTS file fetch", ok,
                   f"reply_text={reply.get('text')!r} audio_url={audio_url} fetch_status={r.status} "
                   f"bytes={len(data)} riff={data[:4] == b'RIFF'} saved={out.name if ok else 'n/a'} "
                   f"({time.monotonic()-t0:.2f}s)")
        async with session.get(f"{base}{audio_url}") as r:
            record("F2", "GET TTS file no-auth", r.status == 401, f"status={r.status} (expect 401)")
    else:
        record("F1", "WS text turn -> TTS file fetch", "FALLBACK",
               f"reply WITHOUT audio_url (iOS-fallback path): reply_text={reply.get('text')!r} "
               f"({time.monotonic()-t0:.2f}s) — documented deviation, see README")
        record("F2", "GET TTS file no-auth", "N/A", "no audio_url to test")

    # ── Phase G: status endpoints ─────────────────────────────────────────
    async with session.get(f"{base}/activity", headers=hdrs) as r:
        body = await r.json()
        acts = body.get("activity") or []
        img_entry = next((a for a in acts if a.get("id") == "p10t7-img-1"), None)
        aud_entry = next((a for a in acts if a.get("id") == "p10t7-aud-1"), None)
        ok = (r.status == 200 and len(acts) >= 3
              and img_entry is not None and img_entry.get("has_image") is True
              and aud_entry is not None and aud_entry.get("stt_ms", 0) > 0)
        record("G1", "GET /activity (token)", ok,
               f"status={r.status} entries={len(acts)} img_entry_has_image={img_entry and img_entry.get('has_image')} "
               f"aud_stt_ms={aud_entry and aud_entry.get('stt_ms')}")
    async with session.get(f"{base}/models", headers=hdrs) as r:
        body = await r.json()
        ok = (r.status == 200 and bool(body.get("profiles")) and bool(body.get("active_profile")))
        record("G2", "GET /models (token)", ok,
               f"status={r.status} active={body.get('active_profile')}/{body.get('active_model')} "
               f"profiles={len(body.get('profiles') or [])}")
    async with session.get(f"{base}/hermes/info", headers=hdrs) as r:
        body = await r.json()
        ok = (r.status == 200 and body.get("ok") is True and body.get("hermes_reachable") is True)
        record("G3", "GET /hermes/info (token)", ok,
               f"status={r.status} ok={body.get('ok')} reachable={body.get('hermes_reachable')} "
               f"version={body.get('version')!r} model={body.get('active_model')}")

    # ── Phase H: no-token slice ───────────────────────────────────────────
    hex64 = "0" * 64
    noauth_checks = [
        ("H1", "GET /activity no-auth", session.get(f"{base}/activity")),
        ("H2", "GET /models no-auth", session.get(f"{base}/models")),
        ("H3", "POST /message no-auth", session.post(f"{base}/message", json={"text": "x", "source": "iphone"})),
        ("H4", "POST /upload no-auth", None),  # built below (multipart)
        ("H5", f"GET /files/<64hex>.wav no-auth", session.get(f"{base}/files/{hex64}.wav")),
    ]
    form = aiohttp.FormData()
    form.add_field("image", frame_jpeg, filename="frame.jpg", content_type="image/jpeg")
    for step, name, coro in noauth_checks:
        if coro is None:
            async with session.post(f"{base}/upload", data=form) as r:
                record(step, name, r.status == 401, f"status={r.status} (expect 401)")
        else:
            async with coro as r:
                record(step, name, r.status == 401, f"status={r.status} (expect 401)")
    async with session.get(f"{base}/health") as r:
        record("H6", "GET /health no-auth (public)", r.status == 200, f"status={r.status} (expect 200)")
    async with session.get(f"{base}/") as r:
        record("H7", "GET / no-auth (public)", r.status == 200, f"status={r.status} (expect 200)")

    # ── Phase I: Hermes-down slice (kill mock mid-session) ────────────────
    mock_proc.send_signal(signal.SIGTERM)
    deadline = time.monotonic() + 15.0
    while time.monotonic() < deadline and not port_free(mock_port):
        await asyncio.sleep(0.3)
    mock_down = port_free(mock_port)
    t0 = time.monotonic()
    await ws.send_json({"id": "p10t7-down-1", "text": "Eisai ekei?", "source": "iphone"})
    frames = await collect_until_reply(ws, "p10t7-down-1")
    reply = next(f for f in frames if f.get("type") == "reply")
    bridge_alive = False
    hermes_state = ""
    try:
        async with session.get(f"{base}/health") as r:
            body = await r.json()
            bridge_alive = r.status == 200
            hermes_state = str(body.get("hermes"))
    except Exception:
        pass
    ok = (mock_down and GRACEFUL_HERMES_DOWN_TEXT in reply.get("text", "")
          and bridge_alive and hermes_state == "unreachable")
    record("I1", "Hermes-down: graceful typed reply + bridge alive", ok,
           f"mock_port_free={mock_down} reply_text={reply.get('text')!r} bridge_health_200={bridge_alive} "
           f"hermes={hermes_state} ({time.monotonic()-t0:.2f}s)")

    await ws.close()


async def main_async(args: argparse.Namespace) -> int:
    label = args.label
    bridge_port, mock_port = args.bridge_port, args.mock_port
    print(f"== P10-T7 driver label={label} bridge=:{bridge_port} mock-hermes=:{mock_port} ==", flush=True)

    live_pid_before = live_bridge_pid()
    print(f"live bridge :{LIVE_BRIDGE_PORT} PID before run: {live_pid_before} (read-only inspection; NEVER contacted)", flush=True)
    for p in (bridge_port, mock_port):
        if not port_free(p):
            print(f"ABORT: port {p} NOT free — refusing to launch (R14)", flush=True)
            return 2

    env = os.environ.copy()
    env["VISION_BRIDGE_TOKEN"] = DUMMY_TOKEN      # dummy — real token file never read/created
    env["API_SERVER_KEY"] = DUMMY_HERMES_KEY      # dummy — ~/.hermes/.env never read
    env["PYTHONDONTWRITEBYTECODE"] = "1"

    mock_log = open(EVIDENCE / f"{label}-mock-hermes.log", "wb")
    bridge_log = open(EVIDENCE / f"{label}-bridge.log", "wb")
    mock_proc = subprocess.Popen(
        [str(VENV_PY), "-u", str(MOCK_HERMES), "--port", str(mock_port)],
        stdout=mock_log, stderr=subprocess.STDOUT, env=env,
    )
    bridge_proc = subprocess.Popen(
        ["bash", str(RUN_SH), "--host", "127.0.0.1", "--port", str(bridge_port),
         "--hermes-url", f"http://127.0.0.1:{mock_port}",
         "--tts-mode", "chatterbox", "--preload-stt", "--preload-tts"],
        stdout=bridge_log, stderr=subprocess.STDOUT, env=env,
    )
    print(f"launched mock Hermes PID={mock_proc.pid}, bridge PID={bridge_proc.pid} (run.sh)", flush=True)

    exit_code = 1
    cleanup_ok = False
    try:
        async with aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=STEP_TIMEOUT)) as session:
            await wait_health(session, bridge_port)
            print("bridge /health ready — running phases A–I", flush=True)
            frame_jpeg = make_test_frame()
            (EVIDENCE / f"{label}-frame.jpg").write_bytes(frame_jpeg)
            await run_phases(session, bridge_port, mock_port, label, mock_proc, frame_jpeg)
    except Exception as exc:
        print(f"DRIVER ERROR: {type(exc).__name__}: {exc}", flush=True)
        import traceback
        traceback.print_exc()
    finally:
        # cleanup: kill bridge + mock, verify ports free, live bridge untouched
        for proc, name in ((bridge_proc, "bridge"), (mock_proc, "mock-hermes")):
            if proc.poll() is None:
                proc.send_signal(signal.SIGTERM)
        for proc, name in ((bridge_proc, "bridge"), (mock_proc, "mock-hermes")):
            try:
                proc.wait(timeout=15)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=5)
            print(f"{name} PID={proc.pid} exited rc={proc.returncode}", flush=True)
        mock_log.close()
        bridge_log.close()
        bridge_free = port_free(bridge_port)
        mock_free = port_free(mock_port)
        live_pid_after = live_bridge_pid()
        print(f"ports after cleanup: bridge:{bridge_port} free={bridge_free} mock:{mock_port} free={mock_free}", flush=True)
        print(f"live bridge :{LIVE_BRIDGE_PORT} PID after run: {live_pid_after} (before={live_pid_before})", flush=True)
        cleanup_ok = bridge_free and mock_free and live_pid_after == live_pid_before and live_pid_after != "none"
        print(f"CLEANUP: {'PASS' if cleanup_ok else 'FAIL'}", flush=True)

    fails = [r for r in _results if r[2] != "PASS"]
    print(f"\n== SUMMARY label={label}: {len(_results)} steps, {len(_results)-len(fails)} PASS, {len(fails)} non-PASS ==", flush=True)
    for step, name, verdict, detail in _results:
        if verdict != "PASS":
            print(f"  NON-PASS {step} {name}: {verdict} — {detail}", flush=True)
    exit_code = 0 if (not fails and cleanup_ok) else 1
    print(f"DRIVER_EXIT={exit_code}", flush=True)
    return exit_code


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--bridge-port", type=int, required=True)
    ap.add_argument("--mock-port", type=int, required=True)
    ap.add_argument("--label", default="run")
    args = ap.parse_args()
    sys.exit(asyncio.run(main_async(args)))


if __name__ == "__main__":
    main()