# P12-T1 · Bridge HTTP/WS Pentest — FINAL REPORT

- **Task:** P12-T1 (plan §8) — Έλεγχος της επιφάνειας του Python bridge
- **Agent / Role:** PENTESTER sub-agent (R13: attack & find ONLY — no fixes; fixes → P12-T6)
- **Branch / base:** `merge/vision-bridge` @ `ac11853` (suite 898/898 green at dispatch; no code changed by this task)
- **Target under test:** disposable bridge instances on :18801/:18803/:18805 (R14), dummy tokens,
  byte-identical `bridge/server.py` (sha256 `e8f434a6…ab695c` verified for the TTL copy).
  Live bridge :18790 (PID 935) NEVER touched — verified LISTEN before AND after.
- **Date:** 2026-12-09 · **R7:** all tokens in this report are dummies; host IPs masked.

---

## 1. Checklist verdict table (16/16 items — attempt + result + severity)

| # | Item | Exploit attempt (evidence file) | Observed result | Severity |
|---|------|--------------------------------|-----------------|----------|
| 1 | **Auth bypass** | 65-probe matrix: unauth ×8 endpoints, 7 header variants (wrong/lowercase-scheme/no-prefix/Basic/empty/double/suffix), query-token, case/trailing-slash routing, WS unauth (`attack_http.py`, `g4_reverify.py` A) | ALL rejected: 401 (clean matrix re-verified on fresh limiter), 429 post-threshold, 404 no-route. Zero bypass. `hmac.compare_digest` constant-time (server.py:555) | **NONE — secure** |
| 2 | **Token leak (logs/timing/errors)** | Full-log grep for dummy token; `?token=` requests; error-body inspection; startup banner; static timing review (`static_review.md`) | Token appears in logs ONLY in the aiohttp access-log line of `?token=` requests (**F-6 confirmed**, 1 occurrence/run). Banner: `Token: [configured]` ✓. 401/400 bodies contain no token. Constant-time compare; no timing oracle | **Low (F-6)** |
| 3 | **Host/Origin validation** | `/token` with foreign Host, subdomain-rebind Host, 4 proxy-header classes (incl. `Tailscale-User-*`), `Sec-Fetch-Site: cross-site`, foreign Origin, localhost-any-port Origin/Host (`attack_http.py`) | Foreign host/rebind/proxy/cross-site/foreign-origin → 403 ✓. Loopback Host/Origin with ANY port → 200 (**F-11 family**, any-port allowlist) | **Low (F-11 hardening)** |
| 4 | **CSWSH** | WS upgrade with foreign Origin + VALID token; `Origin: null`; no-Origin ± token (`attack_ws.py`, G4 E) | Foreign + null Origin → 403 (origin gate runs BEFORE auth) ✓. No-Origin requires Bearer (401 without) ✓. Native no-Origin + token allowed BY DESIGN (documented) | **NONE — secure** |
| 5 | **Path traversal `/files/{filename}`** | 7 raw/encoded/double-encoded/null-byte variants + regex-boundary names + unauth; body-level disambiguation handler-404 vs router-404 (`diag_traversal.py`) | ALL 404, zero content. Encoded → handler regex-reject (`{"error":"not found"}`); raw `../` → router no-route (single-segment `{filename}` route). No FS path derived from user input — dict lookup only | **NONE — secure** |
| 6 | **Upload size/format bombs (PIL)** | 5MB image / 15MB audio / 21MB `client_max_size` caps; 30MP + 56MP PIL bombs (37KB/69KB files); invalid bytes; ext-spoof (`attack_uploads.py`) | Caps → 413 ✓. 56MP (>2×cap) → 400 DecompressionBombError ✓. **30MP (37KB) → 204 DECODED, +164MB RSS** — warning zone (25–50MP) allowed: `MAX_IMAGE_PIXELS=25M` intent NOT a hard cap (Pillow errors only >2×). Ext-spoof → re-encoded clean JPEG ✓ | **Medium (H-1 amplification + cap-intent mismatch)** |
| 7 | **Malformed JSON/depth** | HTTP ×8 (invalid/empty/array/string/10k+100k nest/huge-number/null-byte); WS battery (non-JSON/array/string/number/binary/empty/deep-nest 1k+50k) (`attack_http.py`, `attack_ws.py`) | HTTP: all clean 400, no crash. WS: benign payloads ignored, conn survives; **deep-nest 50k → unhandled `RecursionError` kills the WS connection + full traceback in stderr** (server.py:1034 catches only `JSONDecodeError`) | **Low (NF-1: self-DoS + log noise; server survives)** |
| 8 | **WS flood** | 25 concurrent conns (bounded) + 300-msg burst + /health responsiveness + cleanup count (`attack_ws.py`, G4 E4) | **25/25 accepted — NO per-client/per-IP cap (F-4 confirmed)**. Burst: barge-in cancels prior turn per source → server responsive; clients back to 0 after close | **Low (F-4; bounded impact, no cap)** |
| 9 | **Slowloris** | 3 raw partial-header conns, 8s hold, 1B/s dribble (bounded) (`attack_slowloris.py`) | Conns held WITHOUT header timeout; event loop fully responsive throughout (impact = socket exhaustion only at volume) | **Low (no header timeout; bounded)** |
| 10 | **Temp file race/symlink** | Static `NamedTemporaryFile`/O_EXCL/0700 analysis; runtime dir mode 0700 ✓ + file mode 0644; handler-level symlink demo (`/etc/hosts` target → **200, link followed**); transcribe temp-write→unlink verified (`static_review.md`, `attack_symlink_demo.py`, TTL log) | Race-resistant (random names, O_EXCL, 0700 dir). Symlink WOULD be served — but entries are created only internally (`token_hex(32)` names) + dir 0700 ⇒ same-user/root threat model only, no remote path. Transcribe temps unlinked (dir empty after) | **Info (defense-in-depth: realpath+containment note; WAV 0644-in-0700 note → P12-T5 F-7 sibling)** |
| 11 | **TTL cleanup** | LIVE full lifecycle on :18805: TTS→`/files/<64hex>.wav` (no-token 401 → token 200 `audio/x-wav` RIFF) → deterministic GC-race orphan (expiry aligned just-after 30s sweep) → post-expiry 404 + **file still on disk** (`attack_files_ttl.py`); handler R1 + e2e GC-wait R2 (`retest_p11t2.py`) | **F-1 CONFIRMED ×3 (handler, e2e, LIVE)**: expired request pops dict entry WITHOUT unlink; GC iterates dict only → orphan unreclaimable until restart. Control file reclaimed, orphan not (e2e). Unbounded disk growth for authenticated attacker | **Medium (F-1 confirmed — retest plan satisfied)** |
| 12 | **MIME sniffing** | Header audit: status page, /health, 404s, /files WAV (`attack_http.py`, TTL log) | `X-Content-Type-Options: nosniff` on all non-WS ✓; `X-Frame-Options: DENY` ✓; CSP on status page (with `unsafe-inline` — Low hardening note); WAV served `audio/x-wav`; generic plain 404 | **NONE — secure (CSP unsafe-inline = Low hardening)** |
| 13 | **Error verbosity** | Bad base64 / bad image bytes / invalid source (curl) / non-multipart / unknown profile; log inspection for tracebacks (`attack_http.py`, curl repro) | JSON 400s, NO stack traces to clients. Echoes: PIL exception text incl. `<_io.BytesIO object at 0x…>` (Info), user input in `unknown profile: <input>` (JSON, no HTMLi). Hermes upstream body (`body[:300]`) → LOGS ONLY; client gets fixed generic message (server.py:1236-1242) ✓. stderr tracebacks for unhandled WS errors (NF-1) | **Low (log verbosity; F-5/P12-T5 territory cross-ref)** |
| 14 | **Plaintext `ws://` + Bearer** | Static: no TLS option in `parse_args()`; `host=0.0.0.0` default (server.py:137,1373). Runtime: `*:1880x` wildcard binds (lsof). iOS: `useHTTPS=false` default → `ws://` (`CaptureConfig.swift`) | CONFIRMED as documented tradeoff (A3 / F-KN-6 / F-14): LAN eavesdropper recovers Bearer + transcripts + frames in default config. Token static (no expiry/rotation — P12-T3 pairing-reuse scope) | **Medium (DOCUMENTED accepted-risk; P12-T3 quantifies sniffing — not re-litigated per F-14)** |
| 15 | **Tailscale serve exposure** | Static review of `enable-tailscale-serve.sh` (tailscale NOT run per dispatch); runtime proxy-header rejection on `/token` | Serve-only, funnel explicitly OFF (line 43) ✓. `/token` rejects `Tailscale-User-*` → 403 (runtime-confirmed) ✓ — token unreadable via serve. Residual: unauth `/health`+`/` extend to tailnet (F-2 class); `--show-pair-link` prints token to stdout (F-KN-4 design class) | **Low (hardening notes; design-class items owned elsewhere)** |
| 16 | **Default configs** | Full defaults audit + runtime verification (`static_review.md` §Item 16) | Secure defaults: `allow_query_token=False` ✓ (runtime 401), 256-bit token 0600/0700 ✓, model allowlist ✓, 21MB cap ✓, WS 10MB frame cap ✓ (runtime 1009), rate limiter ✓. Exposure: `0.0.0.0` default bind (= item 14, documented), CSP `unsafe-inline` | **Low (hardening) + Medium bind (documented A3)** |

**Zero unattempted items. Zero Critical. Zero High.** (Plan §8 accept: «Critical/High απαγορεύουν release» — gate satisfied.)

---

## 2. P11-T2 open-findings retest (all against LIVE bridge code, fresh implementations)

| Finding | Retest method (this task) | Verdict |
|---|---|---|
| **F-1** (Medium, orphaned TTS WAVs) | R1 handler-level (`retest_p11t2.py`) + R2 e2e GC-wait (real GC task, TestClient :18811) + LIVE HTTP orphan with deterministic sweep-aligned expiry (`attack_files_ttl.py`) | **CONFIRMED ×3** — pop-without-unlink; orphan survives GC sweep while control reclaimed. Still open → P12-T6 |
| **F-2** (Low, unauth /health) | Unauth GET /health on :18801 | **CONFIRMED** — 200 with `model, model_profile, provider, clients, hermes, uptime, tts/stt engines`. Still open → P12-T6 |
| **F-3** (Low, limiter lockout) | Live: 12 fails → correct token → **429** (legit client locked out). Unit: AuthRateLimiter FIFO eviction — 5 blocked IPs, rotation → oldest evicted (5→4 blocked) | **CONFIRMED ×2** — lockout + IP-rotation eviction. Still open → P12-T6 |
| **F-4** (Low, WS caps) | 25 conns accepted (no cap); 300-msg burst → responsive; G4 re-run 10 conns on :18803 | **CONFIRMED** — no per-client/per-IP cap; bounded impact via barge-in. Still open → P12-T6 |
| **F-6** (Low, ?token= access-log leak) | Live curl `?token=<dummy>` → 401 + token verbatim in access-log line (R4 on :18803; G4 C: 4 cumulative occurrences); absent from ALL other log lines | **CONFIRMED** — regardless of `--allow-query-token` state. Still open → P12-T6 |
| **F-11** (Low, origin allowlist ports) | `/token` Origin `http://127.0.0.1:54321` → 200; `/ws` Origin `http://localhost:9999` + valid token → upgrade accepted; Host `localhost:65000` → 200 | **CONFIRMED** — any-port localhost acceptance (Bearer still required for WS; Sec-Fetch-Site blocks modern browsers on /token). Still open → P12-T6 |
| **H-1** (hypothesis, concurrent-upload memory) | Bounded probe: 3 concurrent /upload of 37KB→30MP PNGs, RSS sampled 0.2s | **CONFIRMED** — base 250MB → peak 626MB (**+376MB** from 111KB of uploads); single 30MP = +164MB. Executor pool + client_max_size bound it, but amplification is real → P12-T6 |

---

## 3. New findings (not in P11 register)

| ID | Sev | Finding | Location | Fix suggestion (P12-T6) |
|---|---|---|---|---|
| **NF-1** | Low | Deep-nested JSON over WS raises unhandled `RecursionError` (only `JSONDecodeError` caught) → sender's connection killed + full traceback in stderr logs. Self-DoS only; server survives (verified: subsequent attacks fine) | server.py:1031-1039 `_handle_ws_text` | catch `(json.JSONDecodeError, RecursionError, ValueError)`; optionally cap nesting depth pre-parse |
| **NF-2** | Medium (with item 6/H-1) | PIL warning zone: images >25MP ≤50MP DECODE (~164MB RAM per 37KB upload) — `MAX_IMAGE_PIXELS=25M` is advisory, hard error only >2× (50MP). Concurrent uploads amplify (H-1) | server.py:49 + `process_image_bytes` | enforce hard cap at 25MP (explicit pixel check before decode) and/or bound concurrent decodes |
| **NF-3** | Info | TTS WAV files created mode 0644 inside 0700 dir (dir is the effective protection; F-7 sibling for P12-T5) | audio worker write path | umask/0600 on ephemeral WAVs |
| **NF-4** | Info | `/local-ip` loopback-exempt: any local process reads LAN IPs without auth (status-page design; LAN peers DO need auth) | server.py:625-630 | none required (documented design); note for threat model |
| **NF-5** | Low (hardening) | Status-page CSP allows `'unsafe-inline'` scripts/styles | server.py:436 | nonce/hash-based CSP if page evolves |

---

## 4. Top-3 attacks (full repros)

### 4.1 F-1 LIVE orphan — deterministic GC-race (Medium)
**Mechanism:** `handle_file` pops expired dict entries without unlink; GC reclaims only dict-resident files.
**Repro (deterministic):** `attack_files_ttl.py` — parses bridge start time from log, computes 30s sweep
times S = t₀+30k, schedules the turn so the WAV (TTL 120s) expires ~1.5s AFTER a sweep → request lands in
the (expiry, next-sweep) window:
```
POST /message (Bearer dummy) → WS reply audio_url=/files/<64hex>.wav
GET /files/<name>  (no token)   → 401
GET /files/<name>  (token, pre-expiry) → 200 audio/x-wav RIFF
GET /files/<name>  (token, post-expiry, pre-next-sweep) → 404 {"error":"expired"}
ls temp_dir/<name> → STILL EXISTS  ⇒ orphaned (GC can never see it)
```
**Result:** `attack-files-ttl-run1.log:8-9` — LIVE ORPHAN CONFIRMED. Plus R1 (handler) + R2 (e2e: control
reclaimed, orphan not). **Impact:** authenticated attacker orphans ~TTS-sized WAVs per request → unbounded
disk growth until restart.

### 4.2 H-1 upload memory amplification (Medium)
**Repro:** `attack_uploads.py --bridge-pid <PID>` — 3 concurrent `POST /upload` each with
`fixtures/bomb_30mp.png` (6000×5000 solid PNG, **37,491 bytes**):
```
statuses=[204,204,204] rss_base=250096KB peak=626608KB after=626608KB amplification=376512KB
```
**Result:** +376MB peak RSS from 111KB of uploads; single 30MP = +164MB (0.14s). 56MP blocked (400).
**Impact:** authenticated LAN peer with valid token stacks ~160MB per concurrent decode up to executor
pool size → OOM/DoS risk on memory-constrained hosts co-locating MLX models. Bounded probe (n=3, single
shot) per R14/host constraints — higher concurrency NOT attempted.

### 4.3 F-6 token access-log leak (Low)
**Repro:** `curl "http://127.0.0.1:18803/activity?token=<DUMMY>"` → 401; bridge log line:
```
INFO [vision-bridge] 127.0.0.1 [...] "GET /activity?token=[REDACTED-DUMMY] HTTP/1.1" 401 280 "-" "curl/8.7.1"
```
**Result:** token logged VERBATIM by aiohttp access logger regardless of `--allow-query-token` state
(retest R4 + G4 C: 4 occurrences, all access-log lines; zero in any other log line).
**Impact:** token persists in log files/console if any client ever uses `?token=` (legacy flag /
third-party integrations). No first-party client does (iOS header-only, pinned by TransportTests).

---

## 5. Bounds documented (no destructive load)

| Probe | Bound |
|---|---|
| WS flood | 25 conns (main) / 10 (G4), loopback; 300 small text frames single burst; all closed after; /health verified responsive between phases |
| Slowloris | 3 conns, 8s hold, 1 byte/s dribble; single responsiveness check after |
| Upload bombs | caps: one shot each (5MB/15MB/21MB); PIL: 1×30MP + 1×56MP sequential; H-1: 3 concurrent × 30MP, RSS sampled 0.2s, single shot — higher concurrency deliberately NOT attempted (memory-constrained host) |
| TTL live | 1 turn, 1 file, ~3.5min bounded wait (sweep-aligned); orphan file unlinked by probe after observation |
| Malformed JSON | ≤100k nesting depth, single requests; WS battery 8 payloads on 1 conn |
| Rate limiter | 12-fail threshold exercised once per instance (that IS the limit); no brute-force volume |

Server health (`/health` 200) verified after every attack phase; all instances shut down cleanly.

---

## 6. Cleanup verification (`cleanup.log`)

- All 6 disposable processes killed (3 bridges + 3 mock Hermesses) — `kill_all.sh` exit 0
- Ports 18801–18806: **ALL FREE** (lsof, post-kill)
- Live bridge :18790: **still LISTEN, PID 935** (unchanged, verified pre-attack and post-cleanup)
- No stray processes (`ps` grep: stub workers, server.py --port 1880x, mock_hermes → none)
- Temp dirs: my 3 instance dirs (23:25) self-cleaned via graceful-shutdown `_on_cleanup`; the one
  probe-crash leftover (g4 run2, content `RIFF----WAVE-g4-orphan`) identified + removed; live bridge's
  dir (`d9a111z4`, Dec 8 21:22 = PID 935 start) and 4 pre-existing task dirs **untouched**
- `bridge/` and all source: NOT modified (R13/R12) — `git status` shows only `docs/merge-evidence/P12-T1/**` additions

---

## 7. Commands run (key ones, with exit codes)

| # | Command | Exit |
|---|---|---|
| 1 | `bridge/.venv/bin/python docs/merge-evidence/P12-T1/gen_fixtures.py` | 0 |
| 2 | `bash docs/merge-evidence/P12-T1/launch_all.sh` (3 bridges + 3 mock Hermesses, :1880x, dummy tokens) | 0 (TTL relaunch after venv-wrapper fix: 0) |
| 3 | `attack_http.py --port 18801` → `attack-http-run1.log` (65 probes) | 0 |
| 4 | `attack_ws.py --port 18801` → `attack-ws-run1.log` (17 probes) | 0 |
| 5 | `attack_uploads.py --port 18801 --bridge-pid <PID>` → `attack-uploads-run1.log` (9 probes + H-1) | 0 |
| 6 | `attack_slowloris.py --port 18801` → `attack-slowloris-run1.log` | 0 |
| 7 | `retest_p11t2.py` → `retest-p11t2-run1.log` (R1–R4 all CONFIRMED) | 0 |
| 8 | `attack_files_ttl.py --port 18805` → `attack-files-ttl-run1.log` (LIVE orphan) | 0 |
| 9 | `diag_traversal.py` → `diag-traversal.log` (handler vs router 404) | 0 |
| 10 | `attack_symlink_demo.py` → `attack-symlink-demo.log` (200 follows link) | 0 |
| 11 | curl transcribe/upload probes on :18805/:18801 (see §4.3, item 13) | 0 |
| 12 | `g4_reverify.py` → `g4-independent.log` (5 classes A/B/C/D/E, fresh port 18803 + token + script) | 0 |
| 13 | `bash docs/merge-evidence/P12-T1/kill_all.sh` → `cleanup.log` | 0 |

(Full command list incl. intermediate diagnostics: this table + evidence logs.)

---

## 8. Gates

- **G1 Contract:** pass — README IN_PROGRESS created before any attack work (DEV-9 lesson applied)
- **G2 TDD:** n/a — pentest task, no code change (R13 forbids fixes)
- **G3 Checklist coverage:** pass — 16/16 items attempt+result+severity (§1), zero unattempted
- **G4 Independent:** pass — `g4_reverify.py` (different script/port/token) re-ran 5 attack classes
  fresh, results consistent with main run, exit 0 logged (`g4-independent.log`)
- **G5 Adversarial:** n/a — this task IS the adversarial review

## 9. Deviations / notes

- **Gate interpretation:** dispatch redefined G3 as checklist coverage (not suite re-run) and G2 as n/a;
  followed dispatch. Suite state at dispatch (898/898) unchanged — no source modified.
- **attack_http.py run1:** 4 late variants evaluated in blocked state (429 = limiter working, not a
  bypass); clean 401-matrix re-verified via G4 A2 on fresh limiter (:18803).
- **Symlink demo first attempt:** false negative (target `/etc/hostname` absent on macOS → dangling
  symlink → 404). Fixed with `/etc/hosts` + standalone re-run (1 correction iteration, R11 budget OK).
- **g4_reverify.py iterations:** 2 script-side fixes (limiter ordering; nested `asyncio.run`) before
  clean exit-0 run — probe-harness issues, not product findings.
- **Evidence logs (R7/PD-1):** `run-*.log` contain the host LAN IP in startup banners + `/Users/…`
  paths in tracebacks (PD-1 class, same as P11-T3 precedent) — flagged for the push-gate (P13-T4);
  this report uses masked previews only. All tokens in evidence are dummies.
- **Cross-references (not re-filed):** F-5/F-P11T4-1 log-discipline (P12-T5), F-7 token-file mode
  (P12-T5; NF-3 sibling), F-KN-4 token-in-URL pairing (P5-T3/P12-T3), F-14 plaintext design
  (P12-T3 sniffing quantification), H-2 iOS transport (P12-T2).

## 10. Handoff to P12-T6 (fixes land there per R13 — this agent does NOT fix)

Priority order suggested by severity:
1. **F-1 (Medium):** unlink on expired-entry pop in `handle_file` (or GC-sweep the temp dir, not just dict)
2. **NF-2/H-1 (Medium):** hard 25MP pixel check before decode + bound concurrent image processing
3. **F-14/A3 (Medium, documented):** user decision only — default TLS or accept LAN-plaintext risk
4. **F-2/F-3/F-4/F-6/F-11/NF-1 (Low):** auth minimization on /health; limiter fairness (per-token
   accounting or longer window for correct-token retries); WS conn cap per IP; access-log query-string
   redaction; port-specific Origin allowlist; RecursionError catch in `_handle_ws_text`
5. **NF-3/NF-4/NF-5 (Info/Low hardening):** as listed §3