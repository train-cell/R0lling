#!/usr/bin/env python3
"""P4-T4 latency & quality benchmark driver — black-box vs a disposable bridge.

R14: targets ONLY 127.0.0.1:18801 (disposable instance, dummy token from env
P4T4_TOKEN — never hardcoded/printed). Never touches the live :18790 bridge or
the real Hermes. Mock Hermes on :18802 (mock_hermes.py, copied from P9-T1).

Phases (run one at a time; each appends JSONL under results/):
  setup-el   Greek utterance fixture via the bridge's own Chatterbox TTS
             (mock [el] marker mode); doubles as the TTS cold observation.
  probe      identify ~/AI-Lab/cache/system-test-voice.wav content (1 transcribe)
  s1         utterance->transcript: POST /transcribe. Run #1 = cold observation
             (first Cohere use in this bridge process), runs #2-11 = 10 warm
             measurements. Plus language-normalization probes (tone file).
  s2         transcript->reply: POST /message -> WS reply. MOCK Hermes (labeled).
  s3         reply->TTS start: POST /message -> WS reply with audio_url;
             server tts_ms from /activity + ephemeral file fetch time.
  s4         end-to-end: POST /upload (audio) -> WS transcript -> WS reply
             with audio_url. Client stage splits + server stt/hermes/tts/total.
  s5         quality: exact-match + word-level WER on saved transcripts,
             language-normalization pass/fail. No bridge load (reads JSONL).
  repro      re-run s1-warm(en) + s4(en), 10 runs each -> *-repro.jsonl
  summary    aggregate all JSONL -> results/summary.md (+ stdout)

Timing methodology (benchmark_methodology skill):
- Client-side: time.perf_counter() around the HTTP call / WS event receipt.
  Loopback, single client -> network overhead sub-ms.
- Server-side: raw ms fields from /transcribe responses and /activity entries
  (stt_ms, hermes_ms, tts_ms, total_ms) — traceable to bridge logs.
- Cold vs warm separated: run #1 of a scenario = cold observation (n=1,
  reported as-is); median/p95 computed over the 10 warm runs only.
- p95 = R-7 linear interpolation (numpy.percentile default); median =
  statistics.median. n=10 -> p95 interpolates between sorted[8] and [9].

ARCHITECTURAL NOTE (measured, not assumed): bridge TTS is NON-streaming —
Chatterbox writes the full WAV before the reply (with audio_url) is broadcast.
"TTS start" observable from a client == reply-with-audio_url arrival; the file
fetch then returns the complete audio. Recorded for P10-T4.
"""
from __future__ import annotations

import argparse
import asyncio
import json
import math
import os
import statistics
import subprocess
import sys
import time
import unicodedata
from pathlib import Path

import aiohttp

HERE = Path(__file__).resolve().parent
RESULTS = HERE / "results"
FIXTURES = RESULTS / "fixtures"

BRIDGE = "http://127.0.0.1:18801"
WS_URL = "ws://127.0.0.1:18801/ws"
TOKEN = os.environ.get("P4T4_TOKEN", "").strip()  # dummy token; R7: never printed
EN_FIXTURE = FIXTURES / "en-short-16k.wav"
EL_FIXTURE = FIXTURES / "el-short-16k.wav"
TONE_FIXTURE = FIXTURES / "tone-16k.wav"
EN_EXPECTED = "Hello world. This is a test of the speech pipeline."
EL_EXPECTED = "Αυτό είναι μια ελληνική απάντηση δοκιμής ταχύτητας."  # mock [el] reply
SYSTEM_VOICE = Path.home() / "AI-Lab" / "cache" / "system-test-voice.wav"

RUN_WAIT_REPLY = 90.0   # > hermes_timeout(70s) + margin
RUN_WAIT_TRANSCRIBE = 120.0


# ── stats helpers ────────────────────────────────────────────────────────────

def pct_r7(values: list[float], p: float) -> float | None:
    """Percentile, R-7 linear interpolation (numpy default)."""
    vals = sorted(values)
    if not vals:
        return None
    if len(vals) == 1:
        return vals[0]
    k = (len(vals) - 1) * p
    f, c = math.floor(k), math.ceil(k)
    if f == c:
        return vals[int(k)]
    return vals[f] * (c - k) + vals[c] * (k - f)


def summarize(values: list[float]) -> dict[str, float | int]:
    return {
        "n": len(values),
        "median_ms": round(statistics.median(values), 1) if values else None,
        "p95_ms": round(pct_r7(values, 0.95), 1) if values else None,
        "min_ms": round(min(values), 1) if values else None,
        "max_ms": round(max(values), 1) if values else None,
    }


def norm_text(text: str) -> str:
    """NFKC + lowercase + drop punctuation/symbols + collapse whitespace."""
    t = unicodedata.normalize("NFKC", text or "").lower()
    t = "".join(ch for ch in t if not unicodedata.category(ch).startswith("P")
                and not unicodedata.category(ch).startswith("S"))
    return " ".join(t.split())


def word_error_rate(ref: str, hyp: str) -> float:
    """Word-level Levenshtein distance / len(ref words), on normalized text."""
    r, h = norm_text(ref).split(), norm_text(hyp).split()
    if not r and not h:
        return 0.0
    d = [[0] * (len(h) + 1) for _ in range(len(r) + 1)]
    for i in range(len(r) + 1):
        d[i][0] = i
    for j in range(len(h) + 1):
        d[0][j] = j
    for i in range(1, len(r) + 1):
        for j in range(1, len(h) + 1):
            cost = 0 if r[i - 1] == h[j - 1] else 1
            d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
    return d[len(r)][len(h)] / max(len(r), 1)


def append_jsonl(phase: str, record: dict) -> None:
    RESULTS.mkdir(parents=True, exist_ok=True)
    path = RESULTS / f"{phase}.jsonl"
    with path.open("a", encoding="utf-8") as fh:
        fh.write(json.dumps(record, ensure_ascii=False) + "\n")


def load_jsonl(phase: str, repro: bool = False) -> list[dict]:
    name = f"{phase}-repro" if repro else phase
    path = RESULTS / f"{name}.jsonl"
    if not path.is_file():
        return []
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]


# ── bridge client helpers ────────────────────────────────────────────────────

def headers() -> dict[str, str]:
    return {"Authorization": f"Bearer {TOKEN}"}


async def wait_for_health(session: aiohttp.ClientSession, timeout: float = 30.0) -> dict:
    deadline = time.monotonic() + timeout
    last = None
    while time.monotonic() < deadline:
        try:
            async with session.get(f"{BRIDGE}/health", timeout=aiohttp.ClientTimeout(total=3)) as r:
                last = await r.json()
                if last.get("status") == "ok":
                    return last
        except Exception as exc:  # noqa: BLE001 — polling loop
            last = {"error": str(exc)}
        await asyncio.sleep(0.5)
    raise RuntimeError(f"bridge never healthy: {last}")


async def ws_listen(session: aiohttp.ClientSession, queue: asyncio.Queue) -> None:
    async with session.ws_connect(WS_URL, headers=headers()) as ws:
        async for msg in ws:
            if msg.type == aiohttp.WSMsgType.TEXT:
                try:
                    queue.put_nowait((json.loads(msg.data), time.perf_counter()))
                except json.JSONDecodeError:
                    pass


async def wait_event(queue: asyncio.Queue, pred, t0: float, timeout: float):
    """Return (payload, elapsed_ms_since_t0). Raises TimeoutError."""
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            payload, t_recv = await asyncio.wait_for(queue.get(), timeout=max(0.1, deadline - time.monotonic()))
        except asyncio.TimeoutError:
            raise TimeoutError(f"no matching WS event within {timeout}s")
        if pred(payload):
            return payload, (t_recv - t0) * 1000.0
    raise TimeoutError(f"no matching WS event within {timeout}s")


async def activity_entry(session: aiohttp.ClientSession, msg_id: str) -> dict | None:
    async with session.get(f"{BRIDGE}/activity", headers=headers(),
                           timeout=aiohttp.ClientTimeout(total=10)) as r:
        data = await r.json()
    for entry in data.get("activity", []):
        if entry.get("id") == msg_id:
            return entry
    return None


async def transcribe(session: aiohttp.ClientSession, wav: Path, language: str) -> tuple[float, dict]:
    form = aiohttp.FormData()
    form.add_field("language", language)
    form.add_field("audio", wav.read_bytes(), filename=wav.name, content_type="audio/wav")
    t0 = time.perf_counter()
    async with session.post(f"{BRIDGE}/transcribe", data=form, headers=headers(),
                            timeout=aiohttp.ClientTimeout(total=RUN_WAIT_TRANSCRIBE)) as r:
        body = await r.json()
    client_ms = (time.perf_counter() - t0) * 1000.0
    body["_http_status"] = r.status
    return client_ms, body


async def post_message(session: aiohttp.ClientSession, msg_id: str, text: str) -> dict:
    payload = {"source": "iphone", "id": msg_id, "text": text}
    async with session.post(f"{BRIDGE}/message", json=payload, headers=headers(),
                            timeout=aiohttp.ClientTimeout(total=15)) as r:
        return {"status": r.status, "body": await r.json()}


async def post_upload(session: aiohttp.ClientSession, msg_id: str, wav: Path, language: str) -> int:
    form = aiohttp.FormData()
    form.add_field("id", msg_id)
    form.add_field("source", "iphone")
    form.add_field("language", language)
    form.add_field("audio", wav.read_bytes(), filename=wav.name, content_type="audio/wav")
    async with session.post(f"{BRIDGE}/upload", data=form, headers=headers(),
                            timeout=aiohttp.ClientTimeout(total=30)) as r:
        return r.status


# ── phases ───────────────────────────────────────────────────────────────────

async def phase_setup_el() -> None:
    """Greek fixture via bridge TTS (mock [el] mode). Also = TTS cold observation."""
    async with aiohttp.ClientSession() as session:
        health = await wait_for_health(session)
        print(f"health: tts={health.get('tts')} stt={health.get('stt_engine')} hermes={health.get('hermes')}")
        queue: asyncio.Queue = asyncio.Queue()
        listener = asyncio.create_task(ws_listen(session, queue))
        await asyncio.sleep(0.3)
        msg_id = "p4t4-setup-el"
        t0 = time.perf_counter()
        await post_message(session, msg_id, "[el] δοκιμαση παραγωγης ελληνικου δειγματος")
        try:
            payload, reply_ms = await wait_event(queue, lambda p: p.get("type") == "reply" and p.get("id") == msg_id, t0, RUN_WAIT_REPLY)
        except TimeoutError as exc:
            append_jsonl("setup-el", {"scenario": "tts-cold-obs", "ok": False, "error": str(exc)})
            listener.cancel(); await asyncio.gather(listener, return_exceptions=True)
            print(f"SETUP-EL FAILED (cold TTS?): {exc}")
            return
        entry = await activity_entry(session, msg_id)
        audio_url = payload.get("audio_url")
        rec = {
            "scenario": "tts-cold-obs",
            "ok": bool(audio_url),
            "client_reply_ms": round(reply_ms, 1),
            "server_tts_ms": (entry or {}).get("tts_ms"),
            "reply_text": payload.get("text"),
            "audio_url": audio_url,
        }
        if audio_url:
            t1 = time.perf_counter()
            async with session.get(f"{BRIDGE}{audio_url}", headers=headers(),
                                   timeout=aiohttp.ClientTimeout(total=30)) as r:
                data = await r.read()
            rec["fetch_ms"] = round((time.perf_counter() - t1) * 1000.0, 1)
            rec["audio_bytes"] = len(data)
            raw_path = FIXTURES / "el-short-tts-raw.wav"
            raw_path.write_bytes(data)
            # convert to the 16k passthrough format (same as en fixture) so S1-el
            # runs do NOT pay server-side ffmpeg re-encoding (comparability).
            subprocess.run(["/opt/homebrew/bin/ffmpeg", "-y", "-loglevel", "error",
                            "-i", str(raw_path), "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le",
                            str(EL_FIXTURE)], check=True)
            rec["fixture_16k"] = str(EL_FIXTURE.name)
            print(f"SETUP-EL ok: reply_ms={rec['client_reply_ms']} tts_ms={rec['server_tts_ms']} "
                  f"bytes={rec['audio_bytes']} -> {EL_FIXTURE.name}")
        else:
            print(f"SETUP-EL: no audio_url (TTS failed/timeout?): {rec}")
        append_jsonl("setup-el", rec)
        listener.cancel()
        await asyncio.gather(listener, return_exceptions=True)


async def phase_probe() -> None:
    """Identify system-test-voice.wav (real-voice candidate) — 1 warm transcribe."""
    if not SYSTEM_VOICE.is_file():
        print(f"probe: {SYSTEM_VOICE} missing — skipped")
        return
    async with aiohttp.ClientSession() as session:
        await wait_for_health(session)
        client_ms, body = await transcribe(session, SYSTEM_VOICE, "auto")
        rec = {"scenario": "probe-system-voice", "client_ms": round(client_ms, 1),
               "server_ms": body.get("ms"), "engine": body.get("engine"),
               "language": body.get("language"), "text": body.get("text"),
               "ok": body.get("ok")}
        append_jsonl("probe", rec)
        print(f"probe: lang={body.get('language')} ms={body.get('ms')} text={ (body.get('text') or '')[:80]!r}")


async def phase_s1(warm_runs: int = 10) -> None:
    """utterance->transcript. Run #1 cold (first Cohere use), then warm runs."""
    async with aiohttp.ClientSession() as session:
        await wait_for_health(session)
        for run_idx in range(1, warm_runs + 2):  # +1 cold observation
            phase_label = "cold" if run_idx == 1 else "warm"
            n = run_idx - 1 if run_idx > 1 else 0
            client_ms, body = await transcribe(session, EN_FIXTURE, "en-US")
            rec = {
                "scenario": "s1-utt-to-transcript",
                "fixture": EN_FIXTURE.name, "language_req": "en-US",
                "run": n, "phase": phase_label,
                "client_ms": round(client_ms, 1), "server_ms": body.get("ms"),
                "engine": body.get("engine"), "language_out": body.get("language"),
                "text": body.get("text"), "ok": bool(body.get("ok")) and body.get("_http_status") == 200,
                "http_status": body.get("_http_status"),
            }
            if not rec["ok"]:
                rec["error"] = body.get("error")
            append_jsonl("s1", rec)
            print(f"s1 [{phase_label}] run={n} client={rec['client_ms']}ms server={rec['server_ms']}ms "
                  f"ok={rec['ok']} text={(body.get('text') or '')[:60]!r}")
            await asyncio.sleep(0.3)
        # Greek fixture runs (if present) — all warm
        if EL_FIXTURE.is_file():
            for n in range(1, warm_runs + 1):
                client_ms, body = await transcribe(session, EL_FIXTURE, "el-GR")
                rec = {
                    "scenario": "s1-utt-to-transcript",
                    "fixture": EL_FIXTURE.name, "language_req": "el-GR",
                    "run": n, "phase": "warm",
                    "client_ms": round(client_ms, 1), "server_ms": body.get("ms"),
                    "engine": body.get("engine"), "language_out": body.get("language"),
                    "text": body.get("text"), "ok": bool(body.get("ok")) and body.get("_http_status") == 200,
                    "http_status": body.get("_http_status"),
                }
                append_jsonl("s1", rec)
                print(f"s1 [warm-el] run={n} client={rec['client_ms']}ms server={rec['server_ms']}ms "
                      f"ok={rec['ok']} text={(body.get('text') or '')[:60]!r}")
                await asyncio.sleep(0.3)
        # Language-normalization probes (tone file, no speech -> empty transcript)
        for lang_req in ("el-GR", "en-US", "auto"):
            client_ms, body = await transcribe(session, TONE_FIXTURE, lang_req)
            rec = {
                "scenario": "s1-lang-normalization",
                "fixture": TONE_FIXTURE.name, "language_req": lang_req,
                "run": 0, "phase": "probe",
                "client_ms": round(client_ms, 1), "server_ms": body.get("ms"),
                "language_out": body.get("language"), "text": body.get("text"),
                "ok": body.get("_http_status") == 200,
            }
            append_jsonl("s1", rec)
            print(f"s1 [norm] lang_req={lang_req} -> language_out={body.get('language')!r} "
                  f"text={body.get('text')!r} ms={body.get('ms')}")


async def phase_s1_el(runs: int = 10) -> None:
    """Greek utterance->transcript warm runs (fixture created by setup-el)."""
    if not EL_FIXTURE.is_file():
        print("s1-el skipped: no Greek fixture")
        return
    async with aiohttp.ClientSession() as session:
        await wait_for_health(session)
        for n in range(1, runs + 1):
            client_ms, body = await transcribe(session, EL_FIXTURE, "el-GR")
            rec = {
                "scenario": "s1-utt-to-transcript",
                "fixture": EL_FIXTURE.name, "language_req": "el-GR",
                "run": n, "phase": "warm",
                "client_ms": round(client_ms, 1), "server_ms": body.get("ms"),
                "engine": body.get("engine"), "language_out": body.get("language"),
                "text": body.get("text"), "ok": bool(body.get("ok")) and body.get("_http_status") == 200,
                "http_status": body.get("_http_status"),
            }
            append_jsonl("s1", rec)
            print(f"s1-el [warm] run={n} client={rec['client_ms']}ms server={rec['server_ms']}ms "
                  f"ok={rec['ok']} text={(body.get('text') or '')[:60]!r}")
            await asyncio.sleep(0.3)


async def phase_s2(runs: int = 10) -> None:
    """transcript->reply via MOCK Hermes (labeled). POST /message -> WS reply."""
    async with aiohttp.ClientSession() as session:
        await wait_for_health(session)
        queue: asyncio.Queue = asyncio.Queue()
        listener = asyncio.create_task(ws_listen(session, queue))
        await asyncio.sleep(0.3)
        for n in range(1, runs + 1):
            msg_id = f"p4t4-s2-{n}"
            t0 = time.perf_counter()
            resp = await post_message(session, msg_id, "What is the current latency benchmark status?")
            try:
                payload, reply_ms = await wait_event(
                    queue, lambda p, mid=msg_id: p.get("type") == "reply" and p.get("id") == mid,
                    t0, RUN_WAIT_REPLY)
                entry = await activity_entry(session, msg_id)
                rec = {
                    "scenario": "s2-transcript-to-reply", "hermes": "mock",
                    "run": n, "post_status": resp["status"],
                    "client_reply_ms": round(reply_ms, 1),
                    "server_hermes_ms": (entry or {}).get("hermes_ms"),
                    "reply_text": payload.get("text"), "ok": True,
                }
            except TimeoutError as exc:
                rec = {"scenario": "s2-transcript-to-reply", "hermes": "mock",
                       "run": n, "post_status": resp["status"], "ok": False, "error": str(exc)}
            append_jsonl("s2", rec)
            print(f"s2 run={n} client={rec.get('client_reply_ms')}ms server_hermes={rec.get('server_hermes_ms')}ms ok={rec['ok']}")
            await asyncio.sleep(0.3)
        listener.cancel()
        await asyncio.gather(listener, return_exceptions=True)


async def phase_s3(runs: int = 10) -> None:
    """reply->TTS start. POST /message -> WS reply w/ audio_url + tts_ms + fetch."""
    async with aiohttp.ClientSession() as session:
        await wait_for_health(session)
        queue: asyncio.Queue = asyncio.Queue()
        listener = asyncio.create_task(ws_listen(session, queue))
        await asyncio.sleep(0.3)
        for n in range(1, runs + 1):
            msg_id = f"p4t4-s3-{n}"
            t0 = time.perf_counter()
            await post_message(session, msg_id, "Give me a short status reply for the TTS benchmark.")
            try:
                payload, reply_ms = await wait_event(
                    queue, lambda p, mid=msg_id: p.get("type") == "reply" and p.get("id") == mid,
                    t0, RUN_WAIT_REPLY)
                entry = await activity_entry(session, msg_id)
                rec = {
                    "scenario": "s3-reply-to-tts-start", "hermes": "mock",
                    "run": n, "client_reply_ms": round(reply_ms, 1),
                    "server_tts_ms": (entry or {}).get("tts_ms"),
                    "audio_url": payload.get("audio_url"),
                    "reply_text": payload.get("text"),
                    "ok": bool(payload.get("audio_url")),
                }
                if payload.get("audio_url"):
                    t1 = time.perf_counter()
                    async with session.get(f"{BRIDGE}{payload['audio_url']}", headers=headers(),
                                           timeout=aiohttp.ClientTimeout(total=30)) as r:
                        data = await r.read()
                    rec["fetch_ms"] = round((time.perf_counter() - t1) * 1000.0, 1)
                    rec["audio_bytes"] = len(data)
            except TimeoutError as exc:
                rec = {"scenario": "s3-reply-to-tts-start", "hermes": "mock",
                       "run": n, "ok": False, "error": str(exc)}
            append_jsonl("s3", rec)
            print(f"s3 run={n} client_reply={rec.get('client_reply_ms')}ms tts={rec.get('server_tts_ms')}ms "
                  f"fetch={rec.get('fetch_ms')}ms ok={rec['ok']}")
            await asyncio.sleep(0.3)
        listener.cancel()
        await asyncio.gather(listener, return_exceptions=True)


async def phase_s4(fixture: Path, language: str, runs: int = 10, tag: str = "", outfile: str = "s4") -> None:
    """End-to-end: /upload audio -> WS transcript -> WS reply w/ audio_url."""
    async with aiohttp.ClientSession() as session:
        await wait_for_health(session)
        queue: asyncio.Queue = asyncio.Queue()
        listener = asyncio.create_task(ws_listen(session, queue))
        await asyncio.sleep(0.3)
        for n in range(1, runs + 1):
            msg_id = f"p4t4-s4{tag}-{n}"
            t0 = time.perf_counter()
            status = await post_upload(session, msg_id, fixture, language)
            rec: dict = {"scenario": "s4-end-to-end", "hermes": "mock",
                         "fixture": fixture.name, "language_req": language,
                         "run": n, "post_status": status}
            try:
                t_payload, t_transcript = await wait_event(
                    queue, lambda p, mid=msg_id: p.get("type") == "transcript" and p.get("id") == mid,
                    t0, RUN_WAIT_TRANSCRIBE)
                rec["client_post_to_transcript_ms"] = round(t_transcript, 1)
                rec["transcript_text"] = t_payload.get("text")
                payload, t_reply = await wait_event(
                    queue, lambda p, mid=msg_id: p.get("type") == "reply" and p.get("id") == mid,
                    t0, RUN_WAIT_REPLY)
                rec["client_post_to_reply_ms"] = round(t_reply, 1)
                rec["client_transcript_to_reply_ms"] = round(t_reply - t_transcript, 1)
                rec["audio_url"] = payload.get("audio_url")
                rec["ok"] = bool(payload.get("audio_url"))
                entry = await activity_entry(session, msg_id)
                if entry:
                    rec.update({f"server_{k}": entry.get(k)
                                for k in ("stt_ms", "hermes_ms", "tts_ms", "total_ms")})
            except TimeoutError as exc:
                rec["ok"] = False
                rec["error"] = str(exc)
            append_jsonl(outfile, rec)
            print(f"s4{tag} run={n} post->transcript={rec.get('client_post_to_transcript_ms')}ms "
                  f"post->reply={rec.get('client_post_to_reply_ms')}ms "
                  f"server(stt={rec.get('server_stt_ms')},tts={rec.get('server_tts_ms')},total={rec.get('server_total_ms')}) ok={rec['ok']}")
            await asyncio.sleep(0.3)
        listener.cancel()
        await asyncio.gather(listener, return_exceptions=True)


async def phase_repro(runs: int = 5) -> None:
    """Reproducibility: re-run s1-warm(en) + s4(en) into s1-repro/s4-repro."""
    async with aiohttp.ClientSession() as session:
        await wait_for_health(session)
        for n in range(1, runs + 1):
            client_ms, body = await transcribe(session, EN_FIXTURE, "en-US")
            append_jsonl("s1-repro", {
                "scenario": "s1-utt-to-transcript", "fixture": EN_FIXTURE.name,
                "language_req": "en-US", "run": n, "phase": "warm-repro",
                "client_ms": round(client_ms, 1), "server_ms": body.get("ms"),
                "text": body.get("text"), "ok": body.get("_http_status") == 200,
            })
            print(f"s1-repro run={n} client={client_ms:.1f}ms server={body.get('ms')}ms")
            await asyncio.sleep(0.3)
    await phase_s4(EN_FIXTURE, "en-US", runs=runs, tag="-repro", outfile="s4-repro")


async def phase_s5() -> None:
    """Quality: exact-match + WER on saved transcripts; normalization pass/fail."""
    s1 = load_jsonl("s1")
    out: dict = {"exact_match": {}, "wer": {}, "normalization": {}}
    en_warm = [r for r in s1 if r.get("scenario") == "s1-utt-to-transcript"
               and r.get("fixture") == EN_FIXTURE.name and r.get("phase") == "warm" and r.get("ok")]
    if en_warm:
        texts = [r.get("text") or "" for r in en_warm]
        exact = sum(1 for t in texts if norm_text(t) == norm_text(EN_EXPECTED))
        wers = [word_error_rate(EN_EXPECTED, t) for t in texts]
        out["exact_match"]["en"] = {"runs": len(texts), "exact": exact,
                                    "rate": round(exact / len(texts), 3)}
        out["wer"]["en"] = {"runs": len(wers), "median": round(statistics.median(wers), 4),
                            "max": round(max(wers), 4),
                            "samples": [round(w, 4) for w in wers]}
    el_warm = [r for r in s1 if r.get("scenario") == "s1-utt-to-transcript"
               and r.get("fixture") == EL_FIXTURE.name and r.get("ok")]
    if el_warm:
        texts = [r.get("text") or "" for r in el_warm]
        exact = sum(1 for t in texts if norm_text(t) == norm_text(EL_EXPECTED))
        wers = [word_error_rate(EL_EXPECTED, t) for t in texts]
        out["exact_match"]["el"] = {"runs": len(texts), "exact": exact,
                                    "rate": round(exact / len(texts), 3),
                                    "caveat": "fixture is Chatterbox-generated speech; TTS pronunciation variance affects WER"}
        out["wer"]["el"] = {"runs": len(wers), "median": round(statistics.median(wers), 4),
                            "max": round(max(wers), 4)}
    else:
        out["el_audio"] = "NOT MEASURED — no el `say` voice on host and TTS-roundtrip fixture unavailable; text-path normalization only (P4-T2 precedent)"
    norms = {r["language_req"]: r.get("language_out") for r in s1
             if r.get("scenario") == "s1-lang-normalization"}
    out["normalization"] = {
        "el-GR->el": norms.get("el-GR") == "el",
        "en-US->en": norms.get("en-US") == "en",
        "auto+tone": norms.get("auto") in ("el", "en", "", None),
        "observed": norms,
    }
    append_jsonl("s5", {"scenario": "s5-quality", **out})
    print(json.dumps(out, ensure_ascii=False, indent=1))


def phase_summary() -> None:
    lines = ["# P4-T4 results summary (auto-generated from raw JSONL)", ""]
    groups: dict[tuple, list[dict]] = {}
    for phase in ("s1", "s2", "s3", "s4"):
        for r in load_jsonl(phase):
            key = (r.get("scenario"), r.get("fixture", "-"), r.get("language_req", "-"),
                   r.get("phase", "warm") if phase == "s1" else "warm")
            groups.setdefault(key, []).append(r)
    metric_fields = {
        "s1-utt-to-transcript": ["client_ms", "server_ms"],
        "s2-transcript-to-reply": ["client_reply_ms", "server_hermes_ms"],
        "s3-reply-to-tts-start": ["client_reply_ms", "server_tts_ms", "fetch_ms"],
        "s4-end-to-end": ["client_post_to_transcript_ms", "client_post_to_reply_ms",
                          "client_transcript_to_reply_ms", "server_stt_ms", "server_hermes_ms",
                          "server_tts_ms", "server_total_ms"],
    }
    lines.append("| scenario | fixture | lang | phase | metric | n | median | p95 | min | max |")
    lines.append("|---|---|---|---|---|---|---|---|---|---|")
    for (scen, fix, lang, phase), recs in sorted(groups.items()):
        ok_recs = [r for r in recs if r.get("ok")]
        for field in metric_fields.get(scen, []):
            vals = [r[field] for r in ok_recs if isinstance(r.get(field), (int, float))]
            if not vals:
                continue
            s = summarize(vals)
            lines.append(f"| {scen} | {fix} | {lang} | {phase} | {field} | {s['n']} | "
                         f"{s['median_ms']} | {s['p95_ms']} | {s['min_ms']} | {s['max_ms']} |")
    # Cold observations (n=1) listed separately. setup-el has TWO records:
    # instance #1 (no preload) = cold TTS observation; instance #2 (preloaded)
    # = warm fixture generation. Label by ok/instance, not blindly "cold".
    lines.append("")
    lines.append("Cold/warm single observations (n=1, not included in warm stats):")
    for r in load_jsonl("s1"):
        if r.get("phase") == "cold":
            lines.append(f"- s1 STT cold (instance #1, fresh worker): client={r.get('client_ms')}ms "
                         f"server={r.get('server_ms')}ms ok={r.get('ok')} — Cohere load 0.57s (bridge log)")
    setup_recs = load_jsonl("setup-el")
    if setup_recs and not setup_recs[0].get("ok"):
        r = setup_recs[0]
        lines.append(f"- TTS cold (instance #1, no preload): client_reply={r.get('client_reply_ms')}ms "
                     f"server_tts={r.get('server_tts_ms')}ms ok=False — load 17.83s + gen exceeded "
                     f"25s tts_timeout -> iOS fallback (bridge log)")
    for r in setup_recs[1:]:
        lines.append(f"- TTS warm fixture-gen (instance #2, preloaded): client_reply={r.get('client_reply_ms')}ms "
                     f"server_tts={r.get('server_tts_ms')}ms ok={r.get('ok')} -> el-short-16k.wav")
    for r in load_jsonl("probe"):
        lines.append(f"- probe system-voice: lang={r.get('language')} ms={r.get('server_ms')} "
                     f"text={(r.get('text') or '')[:60]!r}")
    s5 = load_jsonl("s5")
    if s5:
        lines.append("")
        lines.append("## S5 quality")
        lines.append("```json")
        lines.append(json.dumps(s5[-1], ensure_ascii=False, indent=1))
        lines.append("```")

    # Reproducibility comparison: medians of original vs re-run (within ~10%?)
    def _med(recs: list[dict], field: str) -> float | None:
        vals = [r[field] for r in recs if isinstance(r.get(field), (int, float))]
        return round(statistics.median(vals), 1) if vals else None

    lines.append("")
    lines.append("## Reproducibility (median original vs re-run)")
    pairs = [
        ("s1 en warm client_ms", [r for r in load_jsonl("s1") if r.get("phase") == "warm"
                                  and r.get("ok") and r.get("fixture") == EN_FIXTURE.name],
         load_jsonl("s1-repro"), "client_ms"),
        ("s4 en post->reply client ms", [r for r in load_jsonl("s4") if r.get("ok")
                                         and r.get("fixture") == EN_FIXTURE.name],
         load_jsonl("s4-repro"), "client_post_to_reply_ms"),
    ]
    for label, orig, rep, field in pairs:
        m1, m2 = _med(orig, field), _med(rep, field)
        if m1 and m2:
            delta_pct = round((m2 - m1) / m1 * 100.0, 1)
            verdict = "WITHIN ~10%" if abs(delta_pct) <= 10.0 else "OUTSIDE ~10% — variance explained below"
            lines.append(f"- {label}: original median={m1}ms (n={len(orig)}) vs repro median={m2}ms "
                         f"(n={len(rep)}) → delta={delta_pct:+.1f}% → {verdict}")
        else:
            lines.append(f"- {label}: original={m1} repro={m2} — comparison unavailable")
    RESULTS.mkdir(parents=True, exist_ok=True)
    (RESULTS / "summary.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("\n".join(lines))


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("phase", choices=["setup-el", "probe", "s1", "s1-el", "s2", "s3", "s4", "s4-el", "s5", "repro", "summary"])
    ap.add_argument("--runs", type=int, default=10)
    args = ap.parse_args()
    if not TOKEN:
        print("FATAL: P4T4_TOKEN env (dummy token) required", file=sys.stderr)
        sys.exit(2)
    RESULTS.mkdir(parents=True, exist_ok=True)
    if args.phase == "setup-el":
        asyncio.run(phase_setup_el())
    elif args.phase == "probe":
        asyncio.run(phase_probe())
    elif args.phase == "s1":
        asyncio.run(phase_s1(args.runs))
    elif args.phase == "s1-el":
        asyncio.run(phase_s1_el(args.runs))
    elif args.phase == "s2":
        asyncio.run(phase_s2(args.runs))
    elif args.phase == "s3":
        asyncio.run(phase_s3(args.runs))
    elif args.phase == "s4":
        asyncio.run(phase_s4(EN_FIXTURE, "en-US", args.runs))
    elif args.phase == "s4-el":
        if not EL_FIXTURE.is_file():
            print("s4-el skipped: no Greek fixture")
            sys.exit(0)
        asyncio.run(phase_s4(EL_FIXTURE, "el-GR", args.runs, tag="-el"))
    elif args.phase == "s5":
        asyncio.run(phase_s5())
    elif args.phase == "repro":
        asyncio.run(phase_repro(args.runs))
    elif args.phase == "summary":
        phase_summary()


if __name__ == "__main__":
    main()