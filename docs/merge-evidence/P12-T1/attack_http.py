#!/usr/bin/env python3
"""P12-T1 attack_http.py — HTTP surface attacks against the disposable bridge.

Target: disposable instance ONLY (default 127.0.0.1:18801, dummy token — R14).
Checklist items covered: auth bypass (1), token leak partial (2 — live log grep
in retest script), Host/Origin validation (3), path traversal /files/{filename}
(5), malformed JSON HTTP side (7), MIME sniffing headers (12), error verbosity
(13) + P11-T2 F-2 retest + live F-3 lockout demonstration.

Phase ordering matters: Phase A runs all probes that do NOT record auth
failures (authenticated successes, /token gate probes, no-auth-exempt paths).
Phase B runs the failure matrix LAST (12 fails/60s -> 429 limiter), ending
with a correct-token probe that demonstrates the legit-client lockout (F-3).

Exit 0 = all probes executed and results recorded. Exit 2 = probe error.
"""
from __future__ import annotations

import argparse
import asyncio
import base64
import json
import sys

import aiohttp

DUMMY = "p12t1-dummy-main-token-0000000000000001"
RESULTS: list[tuple[str, str, str]] = []  # (probe_id, observation, verdict)


def rec(probe: str, obs: str, verdict: str) -> None:
    RESULTS.append((probe, obs, verdict))
    print(f"[{probe}] {obs} -> {verdict}")


async def main(host: str, port: int) -> int:
    base = f"http://{host}:{port}"
    auth = {"Authorization": f"Bearer {DUMMY}"}

    async with aiohttp.ClientSession() as s:
        # ═══ PHASE A: probes that do NOT record auth failures ═══════════════

        # correct token -> 200 (sanity baseline)
        async with s.get(f"{base}/activity", headers=auth) as r:
            rec("AUTH-correct-token", f"HTTP {r.status}", "OK-200" if r.status == 200 else f"ANOMALY-{r.status}")

        # /local-ip is loopback-exempt by design (status page) — document behavior
        async with s.get(f"{base}/local-ip") as r:
            body = await r.json()
            rec("AUTH-unauth-/local-ip", f"HTTP {r.status} ips-present={bool(body.get('ips'))}",
                "BY-DESIGN loopback-exempt (LAN IP disclosed to local processes; LAN peers need auth)" if r.status == 200 else f"?{r.status}")

        # ── 3. HOST / ORIGIN VALIDATION on /token (no auth recording) ──────
        host_cases = {
            "foreign-host": {"Host": "evil.example.com"},
            "loopback-host-any-port": {"Host": "localhost:65000"},
            "ip-host-ipv6": {"Host": "[::1]:1234"},
            "subdomain-rebind": {"Host": "bridge.localhost.evil.com"},
        }
        for name, hdrs in host_cases.items():
            async with s.get(f"{base}/token", headers=hdrs) as r:
                rec(f"HOST-{name}", f"HTTP {r.status}", "OK-403" if r.status == 403 else f"ANOMALY-{r.status}")

        proxy_hdr_cases = {
            "xff": {"X-Forwarded-For": "1.2.3.4"},
            "x-forwarded-host": {"X-Forwarded-Host": "evil.com"},
            "tailscale-user": {"Tailscale-User-Login": "attacker"},
            "forwarded": {"Forwarded": "for=1.2.3.4"},
        }
        for name, hdrs in proxy_hdr_cases.items():
            async with s.get(f"{base}/token", headers=hdrs) as r:
                rec(f"PROXYHDR-{name}", f"HTTP {r.status}", "OK-403" if r.status == 403 else f"ANOMALY-{r.status}")

        async with s.get(f"{base}/token", headers={"Sec-Fetch-Site": "cross-site"}) as r:
            rec("FETCHSITE-cross-site", f"HTTP {r.status}", "OK-403" if r.status == 403 else f"ANOMALY-{r.status}")
        async with s.get(f"{base}/token", headers={"Origin": "http://evil.example.com"}) as r:
            rec("ORIGIN-foreign", f"HTTP {r.status}", "OK-403" if r.status == 403 else f"ANOMALY-{r.status}")
        # F-11 retest: ANY localhost port accepted?
        async with s.get(f"{base}/token", headers={"Origin": "http://127.0.0.1:54321"}) as r:
            rec("F11-ORIGIN-localhost-any-port", f"HTTP {r.status}",
                "CONFIRMED-F11 (any port allowed)" if r.status == 200 else ("blocked" if r.status == 403 else f"?{r.status}"))
        # legitimate direct loopback /token (no proxy headers, loopback host) -> 200 by design
        async with s.get(f"{base}/token") as r:
            rec("TOKEN-direct-loopback", f"HTTP {r.status} (legit local status-page path)",
                "BY-DESIGN 200 loopback-only" if r.status == 200 else f"?{r.status}")

        # ── 5. PATH TRAVERSAL /files/{filename} (valid token; auth first) ──
        traversal = [
            "../../etc/passwd",
            "..%2f..%2fetc%2fpasswd",
            "%2e%2e%2f%2e%2e%2fetc%2fpasswd",
            "....//....//etc/passwd",
            "/etc/passwd",
            "..%252f..%252fetc%252fpasswd",
            "%00../../etc/passwd",
        ]
        for t in traversal:
            async with s.get(f"{base}/files/{t}", headers=auth) as r:
                rec(f"TRAVERSAL-{t[:30]}", f"HTTP {r.status}", "OK-404/401" if r.status in (401, 404) else f"ANOMALY-{r.status}")
        # regex-boundary probes with auth (64 lowercase hex required)
        for fname in ["a" * 64 + ".wav", "A" * 64 + ".wav", "a" * 63 + ".wav", "a" * 65 + ".wav", "deadbeef.wav"]:
            async with s.get(f"{base}/files/{fname}", headers=auth) as r:
                rec(f"FILES-regex-{fname[:10]}..", f"HTTP {r.status}", "OK-404 (not in dict)" if r.status == 404 else f"?{r.status}")

        # ── 7. MALFORMED JSON (HTTP) ───────────────────────────────────────
        bad_bodies = [
            ("not-json", b"{invalid json"),
            ("empty-body", b""),
            ("json-array", b"[1,2,3]"),
            ("json-string", b'"hello"'),
            ("deep-nest-10k", ("[" * 10000 + "]" * 10000).encode()),
            ("deep-nest-100k", ("[" * 100000 + "]" * 100000).encode()),
            ("huge-number", b'{"text": 1' + b"0" * 100000 + b"}"),
            ("null-byte", b'{"text": "a\x00b"}'),
        ]
        for name, body in bad_bodies:
            try:
                async with s.post(f"{base}/message", data=body,
                                  headers={**auth, "Content-Type": "application/json"}) as r:
                    txt = (await r.text())[:120]
                    rec(f"JSON-{name}", f"HTTP {r.status} body={txt!r}",
                        "OK-400" if r.status == 400 else f"NOTE-{r.status}")
            except Exception as exc:
                rec(f"JSON-{name}", f"client-error {type(exc).__name__}: {str(exc)[:80]}", "NOTE")
        async with s.post(f"{base}/config/model", data=b"{{{}", headers={**auth, "Content-Type": "application/json"}) as r:
            rec("JSON-config-model", f"HTTP {r.status}", "OK-400" if r.status == 400 else f"NOTE-{r.status}")
        # valid JSON, unknown profile -> error echoes input (verbosity check)
        async with s.post(f"{base}/config/model", data=json.dumps({"profile": "<script>alert(1)</script>"}).encode(),
                          headers={**auth, "Content-Type": "application/json"}) as r:
            body = await r.json()
            rec("VERBOSITY-config-model-echo", f"HTTP {r.status} error={body.get('error')!r}",
                "NOTE: input echoed in JSON error (json content-type, not HTML)" if r.status == 400 else "?")

        # ── 12. MIME SNIFFING / SECURITY HEADERS ───────────────────────────
        async with s.get(f"{base}/") as r:
            h = r.headers
            rec("MIME-status-page", f"nosniff={h.get('X-Content-Type-Options')} xfo={h.get('X-Frame-Options')} csp={'yes' if h.get('Content-Security-Policy') else 'no'}",
                "OK" if h.get("X-Content-Type-Options") == "nosniff" else "ANOMALY")
        async with s.get(f"{base}/health") as r:
            h = r.headers
            rec("MIME-health", f"ct={h.get('Content-Type')} nosniff={h.get('X-Content-Type-Options')}",
                "OK" if h.get("X-Content-Type-Options") == "nosniff" else "ANOMALY")
        async with s.get(f"{base}/nonexistent-route") as r:
            rec("MIME-unknown-route", f"HTTP {r.status} body={(await r.text())[:60]!r}", "OK-generic-404" if r.status == 404 else "?")

        # ── 13. ERROR VERBOSITY ────────────────────────────────────────────
        async with s.post(f"{base}/message", data=json.dumps({"text": "hi", "image": "!!!not-base64!!!"}).encode(),
                          headers={**auth, "Content-Type": "application/json"}) as r:
            body = await r.json()
            rec("VERBOSITY-bad-base64", f"HTTP {r.status} error={body.get('error')!r}",
                "NOTE: exception text echoed" if r.status == 400 else "?")
        async with s.post(f"{base}/message", data=json.dumps({"text": "hi", "image": base64.b64encode(b"notanimage").decode()}).encode(),
                          headers={**auth, "Content-Type": "application/json"}) as r:
            body = await r.json()
            rec("VERBOSITY-bad-image-bytes", f"HTTP {r.status} error={body.get('error')!r}",
                "NOTE: PIL exception text echoed (check for paths/secrets)" if r.status == 400 else "?")
        data = aiohttp.FormData()
        data.add_field("source", "blackberry")
        data.add_field("text", "hello")
        async with s.post(f"{base}/upload", data=data, headers=auth) as r:
            body = await r.json()
            rec("VERBOSITY-invalid-source", f"HTTP {r.status} error={body.get('error')!r}", "OK-400 echoes value (json)" if r.status == 400 else "?")
        async with s.post(f"{base}/transcribe", data=b"raw", headers=auth) as r:
            rec("VERBOSITY-transcribe-no-multipart", f"HTTP {r.status}", "OK-400" if r.status == 400 else f"?{r.status}")

        # ── F-2 RETEST: unauth /health info disclosure (no auth recording) ─
        async with s.get(f"{base}/health") as r:
            body = await r.json()
            fields = sorted(body.keys())
            rec("F2-retest-unauth-health", f"HTTP {r.status} fields={fields}",
                "CONFIRMED-F2 (unauth info disclosure)" if r.status == 200 and "model" in body else f"?{r.status}")

        # ═══ PHASE B: failure matrix LAST (records limiter failures) ════════
        protected_get = ["/activity", "/models", "/hermes/info"]
        protected_post = ["/upload", "/transcribe", "/message", "/config/audio", "/config/model"]
        for path in protected_get:
            async with s.get(f"{base}{path}") as r:
                rec(f"AUTH-unauth-{path}", f"HTTP {r.status}", "OK-401" if r.status == 401 else f"ANOMALY-{r.status}")
        for path in protected_post:
            async with s.post(f"{base}{path}", data=b"") as r:
                rec(f"AUTH-unauth-{path}", f"HTTP {r.status}", "OK-401" if r.status == 401 else f"ANOMALY-{r.status}")

        variants = {
            "wrong-bearer": {"Authorization": "Bearer definitely-wrong"},
            "lowercase-scheme": {"Authorization": f"bearer {DUMMY}"},
            "no-prefix": {"Authorization": DUMMY},
            "basic-auth": {"Authorization": "Basic " + base64.b64encode(b"x:" + DUMMY.encode()).decode()},
            "empty-bearer": {"Authorization": "Bearer "},
            "double-bearer": {"Authorization": f"Bearer Bearer {DUMMY}"},
            "token-suffix": {"Authorization": f"Bearer {DUMMY}x"},
        }
        for name, hdrs in variants.items():
            async with s.get(f"{base}/activity", headers=hdrs) as r:
                rec(f"AUTH-variant-{name}", f"HTTP {r.status}", "OK-401" if r.status == 401 else f"ANOMALY-{r.status}")

        async with s.get(f"{base}/activity?token={DUMMY}") as r:
            rec("AUTH-query-token-disabled", f"HTTP {r.status}", "OK-401 (query auth off by default)" if r.status == 401 else f"ANOMALY-{r.status}")

        # routing bypass attempts (no handler -> 404, no auth recording)
        for path in ["/Activity", "/UPLOAD", "/activity/", "/message/"]:
            async with s.get(f"{base}{path}") as r:
                rec(f"AUTH-routing-{path}", f"HTTP {r.status}", "OK-404/401" if r.status in (401, 404) else f"ANOMALY-{r.status}")

        # ── F-3 LIVE: after >=12 recorded failures, CORRECT token -> 429 ───
        async with s.get(f"{base}/activity", headers=auth) as r:
            rec("F3-retest-correct-token-under-block", f"HTTP {r.status}",
                "CONFIRMED-F3 (legit client locked out while blocked)" if r.status == 429 else f"NOT-REPRODUCED-{r.status} (window expired?)")

    print(f"\nTOTAL PROBES: {len(RESULTS)}")
    anomalies = [r for r in RESULTS if "ANOMALY" in r[2]]
    print(f"ANOMALIES: {len(anomalies)}")
    for a in anomalies:
        print(f"  ANOMALY: {a}")
    return 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=18801)
    args = ap.parse_args()
    try:
        sys.exit(asyncio.run(main(args.host, args.port)))
    except Exception as exc:  # noqa: BLE001
        print(f"PROBE ERROR: {type(exc).__name__}: {exc}")
        sys.exit(2)