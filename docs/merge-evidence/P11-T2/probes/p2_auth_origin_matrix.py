#!/usr/bin/env python3
"""P11-T2 probe P2 — auth / origin / traversal / rate-limit matrix (F-2..F-7 evidence).

Black-box checks against the REAL VisionBridgeApp on a disposable port (R14):
  A. /token hardening matrix (loopback OK; Host/Origin/Sec-Fetch-Site/proxy rejects;
     documents the localhost-port-origin + missing-header gap precisely).
  B. /health unauthenticated info disclosure (F-2).
  C. WS Origin matrix: foreign rejected; localhost-any-port accepted WITH token (gap);
     no-Origin native client accepted.
  D. /files traversal variants (encoded dots/slashes, backslash) -> 401/404 only.
  E. Rate limiter: default 12 failures -> 13th request 429 (F-3 baseline).
  F. Query-token disabled by default: /activity?token=<correct> -> 401 (F-6).
  G. Upload caps: >5MB image part -> 413; >15MB audio part -> 413 (bounded reads).

Exit 0 = all expectations met. Exit 1 = a behavior expectation FAILED (finding).
Exit 2 = probe error.
"""
from __future__ import annotations

import asyncio
import sys
from pathlib import Path

BRIDGE_DIR = Path(__file__).resolve().parents[4] / "bridge"
sys.path.insert(0, str(BRIDGE_DIR))

from aiohttp.test_utils import TestClient, TestServer  # noqa: E402

from server import BridgeConfig, VisionBridgeApp  # noqa: E402

DUMMY_TOKEN = "p11-t2-probe-dummy-token-0002"
FAILURES: list[str] = []


def check(name: str, cond: bool, detail: str = "") -> None:
    mark = "OK  " if cond else "FAIL"
    print(f"[p2][{mark}] {name}{(' — ' + detail) if detail else ''}")
    if not cond:
        FAILURES.append(name)


async def main() -> int:
    cfg = BridgeConfig(
        token=DUMMY_TOKEN,
        hermes_key="probe-fake-hermes-key",
        tts_mode="ios",
        audio_python=Path("/nonexistent/python"),
    )
    bridge = VisionBridgeApp(cfg)
    auth = {"Authorization": f"Bearer {DUMMY_TOKEN}"}

    async with TestClient(TestServer(bridge.create_web_app(), port=18802)) as client:
        # ── A. /token matrix ──────────────────────────────────────────────
        r = await client.get("/token", headers={"Host": "127.0.0.1:18802"})
        check("A1 /token loopback+Host ok -> 200", r.status == 200, f"got {r.status}")

        r = await client.get("/token", headers={"Host": "evil.example:18802"})
        check("A2 /token spoofed Host (DNS rebinding) -> 403", r.status == 403, f"got {r.status}")

        for hdr in ("X-Forwarded-For", "X-Real-IP", "Forwarded", "Tailscale-User-Login", "Via"):
            r = await client.get("/token", headers={"Host": "127.0.0.1:18802", hdr: "100.64.0.1"})
            check(f"A3 /token proxied ({hdr}) -> 403", r.status == 403, f"got {r.status}")

        r = await client.get("/token", headers={"Host": "127.0.0.1:18802", "Sec-Fetch-Site": "cross-site"})
        check("A4 /token Sec-Fetch-Site cross-site -> 403", r.status == 403, f"got {r.status}")

        r = await client.get("/token", headers={"Host": "127.0.0.1:18802", "Origin": "https://evil.example"})
        check("A5 /token foreign Origin -> 403", r.status == 403, f"got {r.status}")

        # Gap documentation: localhost origin on ANOTHER port, no Sec-Fetch-Site.
        r = await client.get("/token", headers={"Host": "127.0.0.1:18802", "Origin": "http://127.0.0.1:9999"})
        check("A6 /token localhost-other-port Origin, no SFS -> 200 (GAP: any-local-port origin)",
              r.status == 200, f"got {r.status}")

        # Same gap but modern browsers send Sec-Fetch-Site: same-site -> must be 403.
        r = await client.get("/token", headers={
            "Host": "127.0.0.1:18802", "Origin": "http://127.0.0.1:9999", "Sec-Fetch-Site": "same-site"})
        check("A7 /token localhost-other-port + SFS same-site -> 403 (modern browsers blocked)",
              r.status == 403, f"got {r.status}")

        # ── B. /health unauthenticated ────────────────────────────────────
        r = await client.get("/health")
        body = await r.json() if r.status == 200 else {}
        check("B1 /health unauth -> 200 (F-2 info disclosure)", r.status == 200, f"got {r.status}")
        check("B2 /health leaks model/clients/hermes fields",
              all(k in body for k in ("model", "clients", "hermes")), f"keys={sorted(body)[:6]}")

        # ── C. WS Origin matrix ───────────────────────────────────────────
        r = await client.get("/ws", headers={**auth, "Origin": "https://attacker.example"})
        check("C1 /ws foreign Origin + valid token -> 403", r.status == 403, f"got {r.status}")

        try:
            async with client.ws_connect("/ws", headers={**auth, "Origin": "http://127.0.0.1:9999"}) as ws:
                msg = await ws.receive_json(timeout=2)
                check("C2 /ws localhost-any-port Origin + token -> CONNECTS (GAP, needs token)",
                      msg == {"type": "status", "status": "connected"}, f"got {msg}")
        except Exception as exc:  # noqa: BLE001
            check("C2 /ws localhost-any-port Origin + token -> CONNECTS", False, f"{type(exc).__name__}: {exc}")

        try:
            async with client.ws_connect("/ws", headers=auth) as ws:
                msg = await ws.receive_json(timeout=2)
                check("C3 /ws no Origin (native client) + token -> CONNECTS",
                      msg == {"type": "status", "status": "connected"}, f"got {msg}")
        except Exception as exc:  # noqa: BLE001
            check("C3 /ws no Origin + token -> CONNECTS", False, f"{type(exc).__name__}: {exc}")

        r = await client.get("/ws", headers={"Origin": "https://attacker.example"})
        check("C4 /ws foreign Origin, NO token -> 403 (origin checked before auth)", r.status == 403, f"got {r.status}")

        # ── D. /files traversal variants ──────────────────────────────────
        for path in (
            "/files/..%2f..%2f..%2fetc%2fpasswd",
            "/files/%2e%2e%2f%2e%2e%2fetc%2fpasswd",
            "/files/..%5c..%5cetc%5cpasswd",
            "/files/" + "a" * 64 + ".wav/../../etc/passwd",
            "/files/not-64-hex.wav",
        ):
            r = await client.get(path, headers=auth)
            check(f"D /files traversal {path[:48]!r} -> 401/404", r.status in (401, 404), f"got {r.status}")

        # ── F. Query token disabled by default (BEFORE rate-limit section:
        #    the limiter blocks the shared 127.0.0.1 test IP for 60s) ──────
        r = await client.get(f"/activity?token={DUMMY_TOKEN}")
        check("F1 /activity?token=<correct> (allow_query_token off) -> 401", r.status == 401, f"got {r.status}")

        # ── G. Upload caps (also before rate-limit section) ───────────────
        big_image = b"\xff\xd8\xff" + b"x" * (5 * 1024 * 1024)  # >5MB "jpeg"
        data = aiohttp_formdata_image(big_image)
        r = await client.post("/upload", data=data, headers=auth)
        check("G1 /upload image >5MB -> 413", r.status == 413, f"got {r.status}")

        big_audio = b"RIFF" + b"y" * (15 * 1024 * 1024)  # >15MB
        data = aiohttp_formdata_audio(big_audio)
        r = await client.post("/upload", data=data, headers=auth)
        check("G2 /upload audio >15MB -> 413", r.status == 413, f"got {r.status}")

        # ── E. Rate limiter (default 12 failures / 60s) — LAST: it blocks
        #    the shared test IP, so nothing may run after it ───────────────
        # Reset: earlier sections (F1 query-token-as-unauth) legitimately
        # recorded failures against the shared 127.0.0.1 key.
        bridge.rate_limiter._failures.clear()
        bad = {"Authorization": "Bearer wrong-token"}
        statuses = []
        for _ in range(13):
            r = await client.get("/activity", headers=bad)
            statuses.append(r.status)
        check("E1 12 wrong tokens -> all 401", statuses[:12] == [401] * 12, f"got {statuses[:13]}")
        check("E2 13th wrong token -> 429", statuses[12] == 429, f"got {statuses[12]}")
        # Correct token from same IP while blocked -> still 429 (block is per-IP, not per-token)
        r = await client.get("/activity", headers=auth)
        check("E3 correct token while IP blocked -> 429 (lockout includes legit client)", r.status == 429, f"got {r.status}")

    print()
    if FAILURES:
        print(f"[p2] RESULT: {len(FAILURES)} expectation(s) FAILED: {FAILURES}")
        return 1
    print("[p2] RESULT: all expectations met (gaps A6/C2 documented as designed-behavior notes)")
    return 0


def aiohttp_formdata_image(blob: bytes):
    import aiohttp
    f = aiohttp.FormData()
    f.add_field("text", "probe")
    f.add_field("source", "iphone")
    f.add_field("image", blob, filename="frame.jpg", content_type="image/jpeg")
    return f


def aiohttp_formdata_audio(blob: bytes):
    import aiohttp
    f = aiohttp.FormData()
    f.add_field("source", "iphone")
    f.add_field("audio", blob, filename="clip.wav", content_type="audio/wav")
    return f


if __name__ == "__main__":
    try:
        rc = asyncio.run(main())
    except Exception as exc:  # noqa: BLE001
        print(f"[p2] PROBE ERROR: {type(exc).__name__}: {exc}")
        rc = 2
    sys.exit(rc)