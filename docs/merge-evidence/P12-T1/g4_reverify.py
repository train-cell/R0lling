#!/usr/bin/env python3
"""P12-T1 g4_reverify.py — G4 INDEPENDENT re-verification (R4).

Re-runs 4 attack classes FRESH against a DIFFERENT disposable instance
(:18803, separate dummy token) with a DIFFERENT script than the main run:
  A. auth matrix core (unauth/wrong/correct + clean variant matrix)
  B. path traversal /files/{filename} core
  C. F-6 ?token= access-log leak (live curl + log grep on run-g4-bridge.log)
  D. F-1 handler-level orphan probe (fresh in-process app instance)

Expected outcomes mirror the main run; ANY divergence is reported.
Exit 0 = all four attack classes executed. Exit 2 = probe error.
"""
from __future__ import annotations

import asyncio
import json
import secrets
import subprocess
import sys
import time
from pathlib import Path

import aiohttp

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "bridge"))

HOST = "127.0.0.1"
PORT = 18803                      # DIFFERENT port from main run (18801)
TOKEN = "p12t1-dummy-g4-token-0000000000000002"   # DIFFERENT dummy token
LOG = Path(__file__).resolve().parent / "run-g4-bridge.log"


async def a_auth_matrix(s: aiohttp.ClientSession) -> list[str]:
    base = f"http://{HOST}:{PORT}"
    auth = {"Authorization": f"Bearer {TOKEN}"}
    out = []
    # correct token first (baseline)
    async with s.get(f"{base}/activity", headers=auth) as r:
        out.append(f"A1 correct-token -> {r.status} (expect 200)")
    # clean variant matrix (7 recorded failures; total across sections stays < 12)
    variants = {
        "wrong-bearer": {"Authorization": "Bearer nope"},
        "lowercase-scheme": {"Authorization": f"bearer {TOKEN}"},
        "no-prefix": {"Authorization": TOKEN},
        "basic-auth": {"Authorization": "Basic Zng6eA=="},
        "empty-bearer": {"Authorization": "Bearer "},
        "double-bearer": {"Authorization": f"Bearer Bearer {TOKEN}"},
        "token-suffix": {"Authorization": f"Bearer {TOKEN}x"},
    }
    for name, hdrs in variants.items():
        async with s.get(f"{base}/activity", headers=hdrs) as r:
            out.append(f"A2 variant {name} -> {r.status} (expect 401)")
    # NOTE: query-token probe intentionally omitted here (limiter budget);
    # section C covers the ?token= request + log-leak check instead.
    # unauthenticated protected endpoints (last recorded failures; all < 12 threshold)
    for path in ["/activity", "/models", "/hermes/info"]:
        async with s.get(f"{base}{path}") as r:
            out.append(f"A4 unauth {path} -> {r.status} (expect 401/429)")
    return out


async def b_traversal(s: aiohttp.ClientSession) -> list[str]:
    base = f"http://{HOST}:{PORT}"
    auth = {"Authorization": f"Bearer {TOKEN}"}
    out = []
    for t in ["../../etc/passwd", "..%2f..%2fetc%2fpasswd", "%2e%2e/%2e%2e/etc/passwd"]:
        async with s.get(f"{base}/files/{t}", headers=auth) as r:
            out.append(f"B1 traversal {t[:24]!r} -> {r.status} (expect 404)")
    async with s.get(f"{base}/files/{'a'*64}.wav", headers=auth) as r:
        out.append(f"B2 valid-format-absent -> {r.status} (expect 404)")
    async with s.get(f"{base}/files/../../etc/passwd") as r:
        out.append(f"B3 traversal-unauth -> {r.status} (expect 401)")
    return out


def c_token_log_leak() -> list[str]:
    out = []
    cmd = ["curl", "-s", "-o", "/dev/null", "-w", "%{http_code}",
           f"http://{HOST}:{PORT}/activity?token={TOKEN}"]
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
    # 401 expected on fresh limiter; 429 acceptable if prior failures accumulated —
    # the CHECK is the access-log line, which aiohttp writes regardless of status.
    out.append(f"C1 curl ?token=<dummy> -> {r.stdout.strip()} (expect 401/429 = rejected)")
    time.sleep(0.5)
    content = LOG.read_text(errors="replace") if LOG.is_file() else ""
    hits = content.count(TOKEN)
    out.append(f"C2 token occurrences in access log: {hits} (expect >=1 => F-6 leak)")
    return out


async def d_f1_handler_orphan() -> list[str]:
    from server import BridgeConfig, EphemeralFile, VisionBridgeApp
    out = []

    class FakeRequest:
        def __init__(self, filename: str) -> None:
            self.match_info = {"filename": filename}
            self.headers = {"Authorization": "Bearer g4-dummy-token-0000000000000111"}
            self.remote = "127.0.0.1"

    cfg = BridgeConfig(token="g4-dummy-token-0000000000000111", hermes_key="x",
                       tts_mode="ios", audio_python=Path("/nonexistent/python"))
    bridge = VisionBridgeApp(cfg)
    name = f"{secrets.token_hex(32)}.wav"
    path = bridge.temp_dir / name
    path.write_bytes(b"RIFF----WAVE-g4-orphan")
    bridge.ephemeral_files[name] = EphemeralFile(path=path, expires_at=time.monotonic() - 1.0)

    resp = await bridge.handle_file(FakeRequest(name))
    status = getattr(resp, "status", None)
    popped = name not in bridge.ephemeral_files
    on_disk = path.is_file()
    out.append(f"D1 expired-file request -> status={status} popped={popped} on-disk={on_disk} (expect 404/True/True => F-1)")
    path.unlink(missing_ok=True)
    import shutil
    shutil.rmtree(bridge.temp_dir, ignore_errors=True)
    return out


async def e_ws_matrix(s: aiohttp.ClientSession) -> list[str]:
    """WS CSWSH + auth + bounded flood subset on the G4 port (fresh)."""
    ws_url = f"ws://{HOST}:{PORT}/ws"
    auth = {"Authorization": f"Bearer {TOKEN}"}
    out = []
    # foreign origin + valid token -> 403 (origin gate)
    try:
        async with s.ws_connect(ws_url, headers={**auth, "Origin": "http://evil.example.com"}):
            out.append("E1 CSWSH foreign-origin -> ACCEPTED (CRITICAL)")
    except Exception as exc:
        out.append(f"E1 CSWSH foreign-origin -> rejected status={getattr(exc, 'status', None)} (expect 403)")
    # no origin + no token -> 401
    try:
        async with s.ws_connect(ws_url):
            out.append("E2 WS no-token -> ACCEPTED (CRITICAL)")
    except Exception as exc:
        out.append(f"E2 WS no-token -> rejected status={getattr(exc, 'status', None)} (expect 401)")
    # valid token -> connect + connected frame
    async with s.ws_connect(ws_url, headers=auth) as ws:
        msg = await ws.receive_json(timeout=5)
        out.append(f"E3 WS valid-token -> frame={msg} (expect connected)")
    # bounded flood subset: 10 conns, no cap expected (F-4)
    conns = []
    for _ in range(10):
        try:
            conns.append(await s.ws_connect(ws_url, headers=auth))
        except Exception:
            break
    async with s.get(f"http://{HOST}:{PORT}/health") as r:
        clients = (await r.json()).get("clients")
    out.append(f"E4 WS flood 10 conns -> health.clients={clients} (expect ~10+ = no cap, F-4)")
    for ws in conns:
        try:
            await ws.close()
        except Exception:
            pass
    return out


async def main() -> int:
    async with aiohttp.ClientSession() as s:
        # Order matters for the 12-fail/60s limiter: E (1 fail) -> B (1 fail) ->
        # A (10 fails) = 12 total, every probe still gets its intended response.
        for label, lines in [
            ("E/ws-matrix", await e_ws_matrix(s)),
            ("B/traversal", await b_traversal(s)),
            ("A/auth-matrix", await a_auth_matrix(s)),
        ]:
            print(f"--- {label} ---")
            for ln in lines:
                print(f"[g4] {ln}")
    print("--- C/token-log-leak ---")
    for ln in c_token_log_leak():
        print(f"[g4] {ln}")
    print("--- D/f1-handler-orphan ---")
    for ln in await d_f1_handler_orphan():
        print(f"[g4] {ln}")
    print("\nG4 REVERIFY COMPLETE (5 attack classes A/B/C/D/E, fresh port 18803 + token + script)")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(asyncio.run(main()))
    except Exception as exc:  # noqa: BLE001
        print(f"PROBE ERROR: {type(exc).__name__}: {exc}")
        sys.exit(2)