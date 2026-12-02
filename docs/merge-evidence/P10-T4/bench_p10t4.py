#!/usr/bin/env python3
"""P10-T4 STT/TTS latency benchmark — black-box vs a disposable bridge.

Consistency check vs the P4-T4 internal baseline (the ONLY numeric baseline that
exists — P4-T4 established there is NO Vision Bridge numeric baseline; see
docs/MERGE_PERFORMANCE.md §Audio (P4-T4) "Baseline status"). Fresh 10-run
measurements per scenario; regression rule: median >10% worse → τεκμηρίωση.

R14: targets ONLY 127.0.0.1:18801 (disposable instance, dummy token from env
P10T4_TOKEN — never hardcoded/printed). Never touches the live :18790 bridge or
the real Hermes. Mock Hermes on :18802 (mock_hermes.py, P4-T4/P9-T1 copy).

Methodology identical to P4-T4 (benchmark_methodology): 16kHz mono pcm_s16le
fixtures (the exact iOS VAD passthrough format), client-side time.perf_counter(),
server-side raw ms fields (/transcribe `ms`, /activity stt_ms/hermes_ms/tts_ms/
total_ms), warm runs only (bridge started with --preload-stt --preload-tts),
p95 = R-7 linear interpolation, median = statistics.median.

Phases: s1-en / s1-el (utterance→transcript), s4-en / s4-el (end-to-end
audio→TTS start), summary (aggregate + P4-T4 baseline comparison).
"""
from __future__ import annotations

import argparse
import asyncio
import json
import math
import os
import statistics
import sys
import time
from pathlib import Path

import aiohttp

HERE = Path(__file__).resolve().parent
RESULTS = HERE / "results"
FIXTURES = RESULTS / "fixtures"

BRIDGE = "http://127.0.0.1:18801"
WS_URL = "ws://127.0.0.1:18801/ws"
TOKEN = os.environ.get("P10T4_TOKEN", "").strip()  # dummy token; R7: never printed
EN_FIXTURE = FIXTURES / "en-short-16k.wav"
EL_FIXTURE = FIXTURES / "el-short-16k.wav"

RUN_WAIT_REPLY = 90.0
RUN_WAIT_TRANSCRIBE = 120.0

# P4-T4 internal baseline (warm medians, client-side ms) — docs/MERGE_PERFORMANCE.md
P4T4_BASELINE = {
    "s1-en-client": 127.2,
    "s1-el-client": 152.4,
    "s4-en-e2e": 1731.5,
    "s4-el-e2e": 1744.8,
    "s3-tts-server": 1553.0,
}


def pct_r7(values: list[float], p: float) -> float | None:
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


def summarize(values: list[float]) -> dict:
    return {
        "n": len(values),
        "median_ms": round(statistics.median(values), 1) if values else None,
        "p95_ms": round(pct_r7(values, 0.95), 1) if values else None,
        "min_ms": round(min(values), 1) if values else None,
        "max_ms": round(max(values), 1) if values else None,
    }


def append_jsonl(phase: str, record: dict) -> None:
    RESULTS.mkdir(parents=True, exist_ok=True)
    with (RESULTS / f"{phase}.jsonl").open("a", encoding="utf-8") as fh:
        fh.write(json.dumps(record, ensure_ascii=False) + "\n")


def load_jsonl(phase: str) -> list[dict]:
    path = RESULTS / f"{phase}.jsonl"
    if not path.is_file():
        return []
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]


def headers() -> dict[str, str]:
    return {"Authorization": f"Bearer {TOKEN}"}


async def wait_for_health(session: aiohttp.ClientSession, timeout: float = 60.0) -> dict:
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


async def post_upload(session: aiohttp.ClientSession, msg_id: str, wav: Path, language: str) -> int:
    form = aiohttp.FormData()
    form.add_field("id", msg_id)
    form.add_field("source", "iphone")
    form.add_field("language", language)
    form.add_field("audio", wav.read_bytes(), filename=wav.name, content_type="audio/wav")
    async with session.post(f"{BRIDGE}/upload", data=form, headers=headers(),
                            timeout=aiohttp.ClientTimeout(total=30)) as r:
        return r.status


async def phase_s1(fixture: Path, language: str, runs: int, outfile: str, warmup: int = 0) -> None:
    """utterance→transcript, warm runs (bridge preloaded).

    `warmup` discarded runs precede the measured ones: the first request in a fresh
    bridge process carries a one-time overhead (worker wake / connection init — observed
    in P10-T4 s1-en run#1: client 1457.9ms vs server 172ms). P4-T4 separated cold from
    warm; this isolates that effect so the 10 measured runs are clean-warm (benchmark_methodology).
    """
    async with aiohttp.ClientSession() as session:
        await wait_for_health(session)
        for w in range(1, warmup + 1):
            client_ms, body = await transcribe(session, fixture, language)
            append_jsonl(outfile, {"scenario": "s1-utt-to-transcript", "fixture": fixture.name,
                                   "language_req": language, "run": 0, "phase": "warmup",
                                   "client_ms": round(client_ms, 1), "server_ms": body.get("ms"),
                                   "ok": bool(body.get("ok"))})
            print(f"{outfile} [warmup {w}] client={client_ms:.1f}ms server={body.get('ms')}ms (discarded)")
            await asyncio.sleep(0.3)
        for n in range(1, runs + 1):
            client_ms, body = await transcribe(session, fixture, language)
            rec = {
                "scenario": "s1-utt-to-transcript", "fixture": fixture.name,
                "language_req": language, "run": n, "phase": "warm",
                "client_ms": round(client_ms, 1), "server_ms": body.get("ms"),
                "engine": body.get("engine"), "language_out": body.get("language"),
                "text": body.get("text"),
                "ok": bool(body.get("ok")) and body.get("_http_status") == 200,
            }
            append_jsonl(outfile, rec)
            print(f"{outfile} run={n} client={rec['client_ms']}ms server={rec['server_ms']}ms "
                  f"ok={rec['ok']} text={(body.get('text') or '')[:50]!r}")
            await asyncio.sleep(0.3)


async def phase_s4(fixture: Path, language: str, runs: int, outfile: str, warmup: int = 0) -> None:
    """end-to-end: /upload audio → WS transcript → WS reply w/ audio_url.

    `warmup` discarded E2E turns precede the measured ones (isolates first-request
    overhead; see phase_s1 docstring)."""
    async with aiohttp.ClientSession() as session:
        await wait_for_health(session)
        queue: asyncio.Queue = asyncio.Queue()
        listener = asyncio.create_task(ws_listen(session, queue))
        await asyncio.sleep(0.3)
        for w in range(1, warmup + 1):
            msg_id = f"p10t4-{outfile}-warmup-{w}"
            t0 = time.perf_counter()
            await post_upload(session, msg_id, fixture, language)
            try:
                await wait_event(queue, lambda p, mid=msg_id: p.get("type") == "transcript" and p.get("id") == mid, t0, RUN_WAIT_TRANSCRIBE)
                await wait_event(queue, lambda p, mid=msg_id: p.get("type") == "reply" and p.get("id") == mid, t0, RUN_WAIT_REPLY)
                print(f"{outfile} [warmup {w}] E2E turn ok (discarded)")
            except TimeoutError as exc:
                print(f"{outfile} [warmup {w}] timeout (discarded): {exc}")
            await asyncio.sleep(0.3)
        for n in range(1, runs + 1):
            msg_id = f"p10t4-{outfile}-{n}"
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
                payload, t_reply = await wait_event(
                    queue, lambda p, mid=msg_id: p.get("type") == "reply" and p.get("id") == mid,
                    t0, RUN_WAIT_REPLY)
                rec["client_post_to_reply_ms"] = round(t_reply, 1)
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
            print(f"{outfile} run={n} post->transcript={rec.get('client_post_to_transcript_ms')}ms "
                  f"post->reply={rec.get('client_post_to_reply_ms')}ms "
                  f"server(stt={rec.get('server_stt_ms')},tts={rec.get('server_tts_ms')},total={rec.get('server_total_ms')}) ok={rec['ok']}")
            await asyncio.sleep(0.3)
        listener.cancel()
        await asyncio.gather(listener, return_exceptions=True)


def phase_summary(runs: int) -> None:
    lines = ["# P10-T4 results summary (auto-generated from raw JSONL)", "",
             "Consistency check vs P4-T4 internal baseline (warm medians, client-side ms).",
             "Regression rule: median >10% worse → τεκμηρίωση (docs/MERGE_PERFORMANCE.md).", ""]
    lines.append("| scenario | fixture | lang | metric | n | median | p95 | min | max | P4-T4 baseline | Δ% | verdict |")
    lines.append("|---|---|---|---|---|---|---|---|---|---|---|---|")

    def med(recs: list[dict], field: str) -> float | None:
        vals = [r[field] for r in recs if isinstance(r.get(field), (int, float))]
        return round(statistics.median(vals), 1) if vals else None

    def verdict(delta: float | None) -> str:
        if delta is None:
            return "n/a"
        if delta < 0:
            return f"IMPROVED ({delta:+.1f}%)"
        return "WITHIN ≤10%" if delta <= 10.0 else f">10% WORSE ({delta:+.1f}%) — explain"

    scenarios = [
        ("s1-en", "s1-en.jsonl", "s1-utt-to-transcript", "en-short-16k.wav", "en-US",
         [("client_ms", "s1-en-client"), ("server_ms", None)]),
        ("s1-el", "s1-el.jsonl", "s1-utt-to-transcript", "el-short-16k.wav", "el-GR",
         [("client_ms", "s1-el-client"), ("server_ms", None)]),
        ("s4-en", "s4-en.jsonl", "s4-end-to-end", "en-short-16k.wav", "en-US",
         [("client_post_to_reply_ms", "s4-en-e2e"), ("server_total_ms", None),
          ("server_tts_ms", "s3-tts-server")]),
        ("s4-el", "s4-el.jsonl", "s4-end-to-end", "el-short-16k.wav", "el-GR",
         [("client_post_to_reply_ms", "s4-el-e2e"), ("server_total_ms", None)]),
    ]
    for label, fname, scen, fix, lang, fields in scenarios:
        recs = [r for r in load_jsonl(fname.replace(".jsonl", ""))
                if r.get("ok") and r.get("phase") != "warmup"]
        for field, baseline_key in fields:
            vals = [r[field] for r in recs if isinstance(r.get(field), (int, float))]
            if not vals:
                continue
            s = summarize(vals)
            base = P4T4_BASELINE.get(baseline_key) if baseline_key else None
            delta = round((s["median_ms"] - base) / base * 100.0, 1) if base else None
            lines.append(f"| {scen} | {fix} | {lang} | {field} | {s['n']} | {s['median_ms']} | "
                         f"{s['p95_ms']} | {s['min_ms']} | {s['max_ms']} | "
                         f"{base if base else '—'} | {('' + str(delta) + '%') if delta is not None else '—'} | "
                         f"{verdict(delta) if delta is not None else '— (no baseline for this field)'} |")
    RESULTS.mkdir(parents=True, exist_ok=True)
    (RESULTS / "summary.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("\n".join(lines))


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("phase", choices=["s1-en", "s1-el", "s4-en", "s4-el", "summary"])
    ap.add_argument("--runs", type=int, default=10)
    ap.add_argument("--warmup", type=int, default=0,
                    help="discarded warmup runs before the measured ones (isolates first-request overhead)")
    args = ap.parse_args()
    if not TOKEN:
        print("FATAL: P10T4_TOKEN env (dummy token) required", file=sys.stderr)
        sys.exit(2)
    RESULTS.mkdir(parents=True, exist_ok=True)
    if args.phase == "s1-en":
        asyncio.run(phase_s1(EN_FIXTURE, "en-US", args.runs, "s1-en", args.warmup))
    elif args.phase == "s1-el":
        asyncio.run(phase_s1(EL_FIXTURE, "el-GR", args.runs, "s1-el", args.warmup))
    elif args.phase == "s4-en":
        asyncio.run(phase_s4(EN_FIXTURE, "en-US", args.runs, "s4-en", args.warmup))
    elif args.phase == "s4-el":
        asyncio.run(phase_s4(EL_FIXTURE, "el-GR", args.runs, "s4-el", args.warmup))
    elif args.phase == "summary":
        phase_summary(args.runs)


if __name__ == "__main__":
    main()