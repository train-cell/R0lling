# P12-T1 Static Review — plaintext ws:// + bearer · Tailscale serve · default configs · race/timing

> Static (read-only) analysis complementing the runtime attacks. No code modified (R13).
> Source: `bridge/server.py` (sha256 e8f434a6…ab695c), `bridge/enable-tailscale-serve.sh`,
> `bridge/run.sh`, `Sources/RollingCaptureKit/Configuration/CaptureConfig.swift`,
> `docs/MERGE_THREAT_MODEL.md`.

## Item 14 — plaintext `ws://` + Bearer token

**Attempt (static + runtime bind evidence):**
- `server.py:137` `BridgeConfig.host = "0.0.0.0"`; `server.py:1373` CLI default
  `--host` = env `VISION_BRIDGE_HOST` or `"0.0.0.0"`. **No TLS option exists** in
  `parse_args()` (server.py:1371-1381) — the bridge cannot serve HTTPS itself.
- Runtime: disposable instances listen on `*:18801/:18803/:18805` (IPv4 wildcard =
  all interfaces; `lsof -nP -iTCP:1880x -sTCP:LISTEN`). Live :18790 likewise `*:18790`.
- iOS client default: `CaptureConfig.swift` `useHTTPS = false` default; `wsURL` uses
  `scheme = tls ? "wss" : "ws"` → **default LAN path is plaintext `ws://`** with the
  Bearer token, transcripts and frames in cleartext. TLS only when host is `.ts.net` /
  port 443 / explicit toggle (threat model A3, `MERGE_THREAT_MODEL.md:22`).
- Auth header is the only credential carrier (no cookie/session); token is a static
  256-bit secret — once sniffed on LAN, replayable until rotated (no expiry/rotation
  mechanism; pairing-token reuse/expiry is P12-T3 scope per F-KN-4).

**Result:** CONFIRMED as documented design tradeoff (A3 / F-KN-6 / F-14). Not a new
undocumented defect; the exposure is real for any LAN eavesdropper (TA3) in default config.
**Severity:** Medium (documented accepted-risk; P12-T3 quantifies sniffing; fix = user
opt-in TLS, per F-14 disposition — do NOT re-litigate here).

## Item 15 — Tailscale serve exposure (static; tailscale NOT run per dispatch)

`bridge/enable-tailscale-serve.sh` review:
1. **Serve, never funnel** — line 43 explicitly `tailscale funnel --https=443 off`,
   line 46 `tailscale serve --bg http://127.0.0.1:${BRIDGE_PORT}` → tailnet-only HTTPS
   reverse proxy. Public-internet exposure NOT enabled by this script. ✓
2. **`/token` is serve-safe** — `server.py:78-87` `_PROXY_HEADERS` includes
   `Tailscale-User-Login/Name`; `handle_token` (server.py:636-637) rejects any request
   carrying them → **the token cannot be read through Tailscale Serve** (runtime-confirmed:
   `PROXYHDR-tailscale-user → 403` in attack-http-run1.log). Peer-IP check
   (`request.remote not in ("127.0.0.1","::1") → 403`) adds a second gate — though note
   tailscale serve proxies from the local tsnet so remote appears as loopback; the
   proxy-header + Sec-Fetch-Site + Origin gates are the effective protection there. ✓
3. **Residual exposure via serve:** all OTHER endpoints become tailnet-reachable:
   unauth `/health` + `/` status page (F-2 info disclosure extends to every tailnet
   device/user), and Bearer-gated endpoints (brute-force surface = rate-limited 12/60s/IP).
   Severity: Low (tailnet is private + authenticated by Tailscale itself; F-2 remains the
   underlying issue).
4. **`--show-pair-link` prints the token** into stdout/terminal (lines 64-68:
   `visionbridge://pair?…&token=${TOK}`) → token in shell scrollback/history + any
   terminal recording. This is the F-KN-4 token-in-URL design class (design-level,
   owned P5-T3/P12-T3), surfaced here for completeness. Severity: Low (local terminal
   only; documented design).
5. Script's own hardening tip (lines 78-80) acknowledges the default `0.0.0.0` bind is
   broader than needed when serve is used (recommends `--host 127.0.0.1` in the
   LaunchAgent). No LaunchAgent plist template ships in-repo (none found) — deployment
   config is user-managed.

**Result:** serve path is correctly private + token-protected; residual = F-2 extension
to tailnet + pair-link token printing (design class). **Severity:** Low (hardening notes).

## Item 16 — default configs

| Setting | Default | Source | Verdict |
|---|---|---|---|
| host | `0.0.0.0` (LAN-wide) | server.py:137,1373 | **Medium-class exposure amplifier** (with plaintext = A3/F-KN-6; documented) |
| port | 18790 | server.py:138,1374 | fine (non-privileged, documented) |
| `allow_query_token` | **False** | server.py:149,1378 | ✓ secure default (runtime-confirmed: `?token=` → 401) |
| token generation | 256-bit `secrets.token_hex(32)`, file mode 0600, dir 0700 | server.py:284-293 | ✓ (F-7: regeneration preserves old mode — P12-T5 scope) |
| env token override | `VISION_BRIDGE_TOKEN` honored | server.py:277-279 | ✓ (used by all disposable instances; live token file never read) |
| Hermes key | warns if missing, calls fail loudly | server.py:1388-1389, 1251-1252 | ✓ no silent fallback |
| model profiles | strict allowlist (5 curated) | server.py:90-126, 762-771 | ✓ no arbitrary model/provider injection |
| `client_max_size` | 21MB (audio+image+1MB) | server.py:465 | ✓ bounded request bodies |
| WS `max_msg_size` | 10MB (2× image cap) | server.py:1013 | ✓ bounded frames (runtime-confirmed 1009 close) |
| status page CSP | `script-src 'self' 'unsafe-inline'` | server.py:436 | Low hardening note: `unsafe-inline` weakens CSP (local-only page) |
| rate limiter | 12 fails/60s/IP, 2048-IP table | server.py:158 | ✓ present; F-3 eviction + lockout caveats (retested) |
| `tts_mode` default | chatterbox (local worker) | server.py:145,1377 | ✓ local-first |

**Result:** defaults are security-conscious EXCEPT the `0.0.0.0` bind (documented
tradeoff A3) and the CSP `unsafe-inline` note. **Severity:** Low (hardening) + Medium
bind item already covered under item 14/A3.

## Temp file race / symlink (item 10 — static part; live part in attack-files-ttl-run1.log)

- **Creation:** `_write_bytes_to_temp_file` (server.py:380-386) uses
  `tempfile.NamedTemporaryFile(suffix=…, delete=False, dir=self.temp_dir)` →
  O_CREAT|O_EXCL + random name (tempfile `_RandomNameSequence`), mode 0600 by default;
  temp dir `mkdtemp(prefix="vision-bridge-tts-")` + explicit `chmod 0o700`
  (server.py:449-450). **Race-resistant**: no predictable name, O_EXCL blocks
  symlink-pre-creation races, 0700 dir blocks other local users.
- **Serving:** `handle_file` (server.py:836-846) resolves ONLY via
  `EPHEMERAL_WAV_RE.fullmatch` (64 lowercase hex + `.wav`) + in-memory dict lookup —
  **no filesystem path is derived from user input** → traversal/symlink-via-filename
  impossible (runtime-confirmed: 7 traversal variants → 404).
- **Residual (threat-model bounded):** `FileResponse(entry.path)` follows symlinks —
  an attacker who ALREADY has write access to the 0700 temp dir (i.e. same user or
  root) could swap a registered file for a symlink and have it served. Same-user
  threat model = out of scope (no privilege boundary crossed). Handler-level demo in
  attack-files-ttl-run1.log documents the behavior. **Severity:** Info (defense-in-depth
  note: `os.path.realpath` + containment check would harden).
- **TOCTOU write→register:** file is written, then registered in the dict after TTS
  returns; between write and registration the file exists but is unreachable via
  `/files` (not in dict) — no exposure window. Unlink on every failure path
  (server.py:1358-1367) + `_on_cleanup` rmtree (server.py:518).

## Auth timing side-channel (item 2 — static part)

- `server.py:555` uses `hmac.compare_digest(presented, config.token)` — constant-time
  comparison; no early-exit byte comparison. Timing attack on a 256-bit token is
  infeasible (network jitter >> comparison delta; constant-time primitive anyway).
- Rate limiter records failures per-IP BEFORE returning 401 (server.py:558) — no
  oracle distinguishing "wrong token" from "blocked" beyond the 429 state itself.
- `/token` endpoint: loopback peer-IP + proxy-header + Host + Sec-Fetch-Site + Origin
  gates, all BEFORE the token is returned; `Cache-Control: no-store`. No timing oracle
  (single code path on success).

## Error verbosity / log discipline (item 13 — static part; F-5 overlap noted)

- HTTP error bodies: typed JSON (`{"error": …}`), no stack traces to clients. Two
  echo classes observed at runtime: PIL/base64 exception text in `/message` 400s
  (includes `<_io.BytesIO object at 0x…>` memory address — Info), and user input echo
  in `unknown profile: <input>` (JSON content-type, no HTML injection).
- **Server logs:** `log.exception("Turn failed …")` (server.py:1235) dumps full
  tracebacks to stderr; aiohttp logs "Error handling request" + traceback for unhandled
  WS exceptions (runtime-observed: RecursionError from deep-nest JSON, attack-ws-run1.log).
  Hermes upstream error bodies (`body[:300]`, server.py:1287) go to LOGS only — the
  client-facing broadcast is a fixed generic Greek message (server.py:1236-1242). ✓
- User transcript text IS logged (`Turn start … text=%r` first 80 chars, server.py:1158-1165)
  and stored in the in-memory `/activity` ring (200/300 chars, server.py:1199-1212) —
  this is F-P11T4-1 / F-5 territory (owner: P12-T5 log-discipline retest), noted here
  for cross-reference, NOT re-filed.