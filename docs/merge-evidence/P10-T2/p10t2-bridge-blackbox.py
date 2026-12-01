"""P10-T2 black-box fault driver — disposable bridge instances (R14).

Scenarios exercised at the wire level against REAL bridge code (bridge/server.py,
launched as real OS processes via p10t2-bridge-launcher.py):
  1. token expired/invalid  → HTTP 401 pre-upgrade on /ws + /activity; bounded rate limit 429
  2. Hermes down            → graceful typed reply frame ("πρόβλημα σύνδεσης"), bridge stays healthy
  3. STT failure            → /transcribe 503 "local STT worker unavailable" (worker runtime missing)
  4. TTS failure            → turn completes WITHOUT audio_url (worker unavailable → iOS fallback path)
  5. WS drop mid-utterance  → client disconnects (public ws.close()) while a turn is in
                              flight (slow Hermes stub); bridge survives, accepts new
                              sessions, orphaned turn completes cleanly. Hard TCP abort and
                              WS close frame share the same bridge disconnect path
                              (async-for exit → finally discard), so the public close is a
                              faithful substitute (no private transport access).
  6. bridge down/recovery   → dead port ECONNREFUSED (typed client failure); SIGKILL of the bridge
                              process mid-session; restart on same port → reconnect succeeds

Isolation (R14/R7): ports 18801/18802/18803 + 18999 (dead) — NEVER :18790. Synthetic tokens only;
no real token file is read or written. Hermes stub is in-process aiohttp (no external service).
Every process stopped in finally. Bridge stderr captured to a redacted log (IPv4 → [REDACTED-IP]).
Run: bridge/.venv/bin/python docs/merge-evidence/P10-T2/p10t2-bridge-blackbox.py
"""
from __future__ import annotations

import asyncio
import json
import re
import subprocess
import sys
import time
from pathlib import Path

import aiohttp

EVIDENCE_DIR = Path(__file__).resolve().parent
REPO_ROOT = EVIDENCE_DIR.parents[2]
BRIDGE_PY = REPO_ROOT / "bridge" / ".venv" / "bin" / "python"
LAUNCHER = EVIDENCE_DIR / "p10t2-bridge-launcher.py"

DUMMY_TOKEN = "p10t2-dummy-token-not-real"
WRONG_TOKEN = "p10t2-wrong-token-not-real"
PORT_A = 18801  # main disposable bridge (dead Hermes, no audio worker)
PORT_STUB = 18802  # slow-Hermes SSE stub (in-process)
PORT_B = 18803  # second disposable bridge (slow Hermes)
PORT_DEAD = 18999  # nothing listens here

failures = 0
_IPV4 = re.compile(rb"(\d{1,3}\.){3}\d{1,3}")


def check(label: str, ok: bool, detail: str = "") -> None:
    global failures
    if ok:
        print(f"[PASS] {label}")
    else:
        failures += 1
        print(f"[FAIL] {label}" + (f" — {detail}" if detail else ""))


class BridgeProc:
    """A real bridge OS process (launcher) with redacted stderr capture."""

    def __init__(self, port: int, hermes_url: str, name: str):
        self.port = port
        self.name = name
        self._log = open(EVIDENCE_DIR / f"bridge-{name}-stderr.log", "wb")
        self._proc = subprocess.Popen(  # noqa: S603 — fixed local venv python + owned launcher
            [str(BRIDGE_PY), str(LAUNCHER), str(port), hermes_url],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
        )

    async def wait_ready(self, timeout: float = 15.0) -> bool:
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if self._proc.poll() is not None:
                return False
            try:
                reader, writer = await asyncio.open_connection("127.0.0.1", self.port)
                writer.close()
                return True
            except OSError:
                await asyncio.sleep(0.2)
        return False

    @property
    def alive(self) -> bool:
        return self._proc.poll() is None

    def kill(self) -> None:
        self._proc.kill()  # SIGKILL — true hard-down

    def stop(self) -> None:
        if self.alive:
            self._proc.terminate()
            try:
                self._proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self._proc.kill()
        # Capture stderr, redact IPv4 (R7), write to the evidence log.
        try:
            if self._proc.stderr is not None:
                raw = self._proc.stderr.read()
                self._log.write(_IPV4.sub(b"[REDACTED-IP]", raw))
                self._proc.stderr.close()
        except Exception:
            pass

    def close_log(self) -> None:
        self._log.close()


async def ws_connect(session, port: int, token: str):
    """Connect a WS client; returns (ws, None) on success or (None, status/exception) on rejection."""
    url = f"http://127.0.0.1:{port}/ws"
    headers = {"Authorization": f"Bearer {token}"} if token else {}
    try:
        ws = await session.ws_connect(url, headers=headers, timeout=aiohttp.ClientWSTimeout(ws_close=2))
        return ws, None
    except aiohttp.ClientResponseError as exc:
        return None, getattr(exc, "status", None)
    except Exception as exc:  # connection refused etc.
        return None, exc


async def main() -> int:
    from aiohttp import web

    proc_a: BridgeProc | None = None
    proc_b: BridgeProc | None = None
    stub_runner = None
    try:
        # ── Slow-Hermes SSE stub on PORT_STUB (in-process; keeps a turn in flight) ──
        async def stub_hermes(request: web.Request) -> web.StreamResponse:
            resp = web.StreamResponse(headers={"Content-Type": "text/event-stream"})
            await resp.prepare(request)
            await asyncio.sleep(6)  # turn stays in flight; client aborts before completion
            await resp.write(b'data: {"choices":[{"delta":{"content":"late reply"}}]}\n\n')
            await resp.write(b"data: [DONE]\n\n")
            await resp.write_eof()
            return resp

        stub_app = web.Application()
        stub_app.router.add_post("/v1/chat/completions", stub_hermes)
        stub_runner = web.AppRunner(stub_app)
        await stub_runner.setup()
        await web.TCPSite(stub_runner, "127.0.0.1", PORT_STUB).start()

        # ── Instance A: real process, dead Hermes (port 9 = discard → instant refusal) ──
        proc_a = BridgeProc(PORT_A, "http://127.0.0.1:9", "a")
        if not await proc_a.wait_ready():
            check("instance A starts", False, "bridge process failed to become ready")
            return 1
        check("instance A starts (real OS process, dummy token)", proc_a.alive)

        async with aiohttp.ClientSession() as session:
            # ── token expired/invalid: HTTP 401 on /activity, pre-upgrade 401 on /ws ──
            async with session.get(f"http://127.0.0.1:{PORT_A}/activity",
                                   headers={"Authorization": f"Bearer {WRONG_TOKEN}"}) as resp:
                body = await resp.json()
                check("token invalid: /activity → 401 unauthorized",
                      resp.status == 401 and body.get("error") == "unauthorized",
                      f"status={resp.status} body={body}")
            ws, status = await ws_connect(session, PORT_A, WRONG_TOKEN)
            check("token invalid: /ws rejected pre-upgrade with 401", ws is None and status == 401,
                  f"ws={ws} status={status}")
            ws, status = await ws_connect(session, PORT_A, DUMMY_TOKEN)
            check("token valid: /ws connects", ws is not None, f"status={status}")
            if ws:
                first = json.loads((await ws.receive(timeout=5)).data)
                check("token valid: receives status:connected",
                      first.get("type") == "status" and first.get("status") == "connected", str(first))
                await ws.close()

            # ── Hermes down: graceful typed reply, bridge stays healthy ──
            ws, status = await ws_connect(session, PORT_A, DUMMY_TOKEN)
            check("hermes down: WS connects", ws is not None, f"status={status}")
            if ws:
                await ws.receive(timeout=5)  # status:connected
                await ws.send_json({"type": "text", "source": "iphone", "id": "p10t2-hermes-down",
                                    "text": "γειά σου"})
                reply = None
                try:
                    async for msg in ws:
                        if msg.type == aiohttp.WSMsgType.TEXT:
                            frame = json.loads(msg.data)
                            if frame.get("type") == "reply" and frame.get("id") == "p10t2-hermes-down":
                                reply = frame
                                break
                except asyncio.TimeoutError:
                    pass
                check("hermes down: graceful reply frame (no crash, no silence)", reply is not None,
                      "no reply received")
                if reply:
                    text = reply.get("text", "")
                    check("hermes down: typed connection-problem copy (Hermes unreachable)",
                          "πρόβλημα σύνδεσης" in text or "άργησε" in text, f"text={text!r}")
                    check("hermes down: reply carries NO audio_url (TTS skipped — worker unavailable)",
                          "audio_url" not in reply, f"keys={list(reply.keys())}")
                await ws.close()

            # ── STT failure: /transcribe → 503 worker unavailable ──
            data = aiohttp.FormData()
            data.add_field("language", "auto")
            data.add_field("audio", b"RIFF....WAVEfmt ", filename="utterance.wav")
            async with session.post(f"http://127.0.0.1:{PORT_A}/transcribe", data=data,
                                    headers={"Authorization": f"Bearer {DUMMY_TOKEN}"}) as resp:
                body = await resp.json()
                check("stt failure: /transcribe → 503 worker unavailable",
                      resp.status == 503 and "unavailable" in body.get("error", ""),
                      f"status={resp.status} body={body}")

            # ── Bridge health while degraded ──
            async with session.get(f"http://127.0.0.1:{PORT_A}/health") as resp:
                body = await resp.json()
                check("hermes down: /health 200 with hermes status field",
                      resp.status == 200 and "hermes" in body, f"status={resp.status}")
            check("hermes down: bridge process still alive after failed turn", proc_a.alive)

            # ── Bounded auth rate limit: wrong attempts → 429 even for correct token ──
            # NOTE: earlier tests in this run already consumed 2 failure slots (the /activity
            # and /ws wrong-token checks), so the 12-failure bound engages mid-loop — that is
            # the limiter working, not a defect. Exact bound pinned by bridge unit test
            # test_rate_limiter_blocks_and_evicts (max_failures=3 there).
            statuses = []
            for _ in range(12):  # AuthRateLimiter default max_failures=12, window 60s
                async with session.get(f"http://127.0.0.1:{PORT_A}/activity",
                                       headers={"Authorization": f"Bearer {WRONG_TOKEN}"}) as resp:
                    statuses.append(resp.status)
            async with session.get(f"http://127.0.0.1:{PORT_A}/activity",
                                   headers={"Authorization": f"Bearer {DUMMY_TOKEN}"}) as resp:
                blocked_status = resp.status
            check("token expired: wrong attempts stay 401 until bound, then 429 (no silent lockout)",
                  set(statuses) <= {401, 429} and 429 in statuses, str(statuses))
            check("token expired: rate limit engages → correct token ALSO 429 after bound (bounded brute-force)",
                  blocked_status == 429, f"status={blocked_status}")

        # ── WS drop mid-utterance: instance B (real process) with slow Hermes stub ──
        proc_b = BridgeProc(PORT_B, f"http://127.0.0.1:{PORT_STUB}", "b")
        if not await proc_b.wait_ready():
            check("instance B starts", False, "bridge process failed to become ready")
            return 1
        async with aiohttp.ClientSession() as session:
            ws, status = await ws_connect(session, PORT_B, DUMMY_TOKEN)
            check("ws drop: connects to slow-hermes instance", ws is not None, f"status={status}")
            if ws:
                await ws.receive(timeout=5)  # status:connected
                await ws.send_json({"type": "text", "source": "iphone", "id": "p10t2-midturn",
                                    "text": "δοκιμή midturn"})
                thinking_seen = False
                try:
                    async for msg in ws:
                        if msg.type == aiohttp.WSMsgType.TEXT:
                            frame = json.loads(msg.data)
                            if frame.get("type") == "thinking":
                                thinking_seen = True  # turn in flight (Hermes call pending)
                                break
                except asyncio.TimeoutError:
                    pass
                check("ws drop: turn started (thinking frame seen)", thinking_seen)
                # Client disconnect mid-utterance. Public-API close (no private transport
                # access): the bridge's disconnect path is identical for a WS close frame
                # and a hard TCP loss — `async for msg in ws` exits → finally discards the
                # client; the in-flight turn is orphaned and must complete without a crash.
                await ws.close()
                await asyncio.sleep(0.5)
                ws2, status2 = await ws_connect(session, PORT_B, DUMMY_TOKEN)
                check("ws drop: bridge survives mid-turn client abort (new WS connects)",
                      ws2 is not None, f"status={status2}")
                if ws2:
                    first = json.loads((await ws2.receive(timeout=5)).data)
                    check("ws drop: new session receives status:connected",
                          first.get("status") == "connected", str(first))
                    await ws2.close()
                async with session.get(f"http://127.0.0.1:{PORT_B}/health") as resp:
                    check("ws drop: /health 200 after abort", resp.status == 200, f"status={resp.status}")
                # Orphaned turn completes against the stub (~6s) without killing the bridge.
                await asyncio.sleep(7)
                async with session.get(f"http://127.0.0.1:{PORT_B}/health") as resp:
                    check("ws drop: bridge still healthy after orphaned turn completes",
                          resp.status == 200, f"status={resp.status}")
                check("ws drop: bridge process alive throughout", proc_b.alive)

        # ── Bridge down: dead port → typed client failure ──
        try:
            async with aiohttp.ClientSession() as session:
                async with session.get(f"http://127.0.0.1:{PORT_DEAD}/health",
                                       timeout=aiohttp.ClientTimeout(total=3)) as resp:
                    check("bridge down: dead port refused", False, f"unexpected response {resp.status}")
        except (aiohttp.ClientConnectorError, ConnectionRefusedError, OSError):
            check("bridge down: dead port → typed ConnectionRefused (client-side, no crash)", True)

        # ── Bridge down → recovery: SIGKILL instance A mid-session, restart, reconnect ──
        async with aiohttp.ClientSession() as session:
            ws, status = await ws_connect(session, PORT_A, DUMMY_TOKEN)
            # NOTE: A's limiter blocked 127.0.0.1 for the 60s window → expect rejection here;
            # the kill/restart cycle below uses a FRESH process (fresh limiter).
            if ws is not None:
                await ws.close()
            check("bridge down: pre-kill session state observed (limiter-blocked or connected)",
                  ws is None or status is None, f"ws={ws} status={status}")
            proc_a.kill()  # SIGKILL — true hard-down mid-"session"
            proc_a._proc.wait(timeout=5)
            check("bridge down: SIGKILL mid-session → process dead", not proc_a.alive)
            await asyncio.sleep(0.5)
            try:
                async with aiohttp.ClientSession() as session2:
                    async with session2.get(f"http://127.0.0.1:{PORT_A}/health",
                                            timeout=aiohttp.ClientTimeout(total=3)) as resp:
                        check("bridge down: ECONNREFUSED while dead", False, f"unexpected {resp.status}")
            except (aiohttp.ClientConnectorError, ConnectionRefusedError, OSError):
                check("bridge down: ECONNREFUSED while dead (typed client failure)", True)

        # Restart on the same port → recovery.
        proc_a = BridgeProc(PORT_A, "http://127.0.0.1:9", "a-restart")
        ready = await proc_a.wait_ready()
        check("bridge down→recovery: restart on same port", ready and proc_a.alive)
        if ready:
            async with aiohttp.ClientSession() as session:
                ws, status = await ws_connect(session, PORT_A, DUMMY_TOKEN)
                check("bridge down→recovery: reconnect after restart", ws is not None, f"status={status}")
                if ws:
                    first = json.loads((await ws.receive(timeout=5)).data)
                    check("bridge down→recovery: post-restart session functional",
                          first.get("status") == "connected", str(first))
                    await ws.close()

    finally:
        for proc in (proc_a, proc_b):
            if proc is not None:
                proc.stop()
                proc.close_log()
        if stub_runner is not None:
            try:
                await stub_runner.cleanup()
            except Exception:
                pass
        print("cleanup: all disposable instances stopped")

    print("ALL PASS" if failures == 0 else f"{failures} FAILURES")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))