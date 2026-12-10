# P11-T2 · Adversarial code review — Findings register (G5)

- **Reviewer:** independent RED-TEAM sub-agent (did not write the reviewed code — R13: findings only, no fixes applied)
- **Base:** `merge/vision-bridge` @ `8e6fefb` (P10-T4). Bridge pytest baseline re-run fresh: 10/10 exit 0. Resume-session check (HEAD `386244a`): `git diff 8e6fefb..HEAD -- Sources bridge Apps/R0llingApp/Info.plist` is EMPTY — review base still valid at finalization.
- **Scope read (fresh eyes):** Sources/RollingCaptureKit/{Transport,DAT,Camera,Audio,Configuration,Modes}/**, Sources/R0lling/AI/** (18 files), bridge/server.py (1417 L), bridge/audio_worker.py (307 L), Apps/R0llingApp/Info.plist. Cross-boundary reads (no writes): Session/CaptureSessionViewModel, bridge/status.html, bridge/test_bridge.py, Tests/**, docs/MERGE_THREAT_MODEL.md.
- **Method:** static read of every in-scope file + 3 fresh probe scripts (e2e TestServer, handler-level, live process+curl) on disposable ports 18801/18802/18804 with dummy tokens (R14; :18790 never touched). Full commands+exit codes: `g4-independent.log`.

## Severity × count

| Severity | Count | IDs |
|---|---|---|
| Critical | 0 | — |
| High | 0 | — |
| Medium | 1 | F-1 |
| Low | 13 | F-2 … F-13, F-15 |
| Info (documented design) | 1 | F-14 |
| Hypotheses (labeled, not repro'd) | 2 | H-1, H-2 |

**No Critical/High.** The capture/bridge stack is genuinely hardened: constant-time auth, loopback-pinned /token, CSWSH gate, typed fail-closed errors, Keychain-only tokens, header-only Bearer, bounded uploads/responses, redirect rejection, PII redaction, [weak self] everywhere (zero retain cycles found in the closure sweep).

---

## Findings register (one line each)

- **F-1 · Medium · bridge/server.py:842-845** — Expired `/files/<name>` request pops the `ephemeral_files` dict entry WITHOUT unlinking the file; the GC loop (:520-532) only reclaims files still in the dict → authenticated attacker orphans TTS WAVs on disk (unbounded growth until restart). **REPRO'D ×2** (p1 e2e exit 0, p1b handler-level exit 0). Not pinned by any existing test (test_bridge.py:303-304 asserts only the 404).
- **F-2 · Low · bridge/server.py:602-623** — `/health` and `/` (status page) are unauthenticated: LAN peers learn model name/profile, provider, client count, Hermes status, uptime. REPRO'D (p2 B1/B2 exit 0).
- **F-3 · Low · bridge/server.py:179-188** — `AuthRateLimiter` FIFO-evicts the oldest IP entry when the 2048-IP table is full with fresh entries: an attacker rotating ≥2048 source IPs evicts legitimate clients' active blocks; relatedly, the per-IP block locks out legit clients sharing an IP after 12 failed auths (REPRO'D p2 E3: correct token → 429 while blocked).
- **F-4 · Low · bridge/server.py:1007-1029, 1282-1341** — No cap on concurrent WS clients per token/IP and no per-client message rate limit; Hermes SSE reply accumulation (`parts`) is unbounded in bytes (time-bounded only by the 70s hermes_timeout). Authenticated DoS surface; P12-T1 "WS flood" overlap.
- **F-5 · Low · bridge/server.py:1158-1165, 1199-1212; VisionBridgeClient.swift:341,384; CameraManager.swift:243** — Transcript/reply fragments in logs: server logs `user_text[:80]` per turn and the `/activity` deque retains `user_text[:200]`+`reply_text[:300]` (auth-gated); iOS `print()` logs reply prefix(80)/sent text prefix(60)/QR value prefix(100) to device console. Spoken secrets land in bridge logs. P11-T4 overlap.
- **F-6 · Low · bridge/server.py:552-553 + aiohttp access log** — Any `?token=…` request target is logged verbatim by the aiohttp access logger REGARDLESS of `--allow-query-token` state (flag off → ignored/401 but still logged; flag on → accepted AND logged). **REPRO'D live** (p3 R11: dummy token appeared in access-log line; absent from all other log lines — p3 R10). No current first-party client uses query tokens (header-only, pinned by TransportTests), so exposure is legacy-flag/third-party-client only.
- **F-7 · Low · bridge/server.py:280-292** — `load_or_create_token`: an existing but short (<24 char) token file is truncated via O_TRUNC while KEEPING its old mode (0600 applies only at creation) → a user-created 0644 short-token file stays world-readable after regeneration; existing valid token files are never re-chmod'ed.
- **F-8 · Low · RayBanManager.swift:83, 517-540** — `captureHighResPhoto()` continuation leak on deinit: `pendingPhotoContinuation` is resumed only by the photo listener, the stream-error listener, `stop()`, or the 3.5s fallback Task — all `[weak self]`; there is no `deinit`. If the manager deallocates mid-capture, the awaiting task hangs forever. Trigger requires deallocation during capture (app-lifetime object → unlikely); static code-path fact, not probed (iOS-only MWDAT build).
- **F-9 · Low · CameraManager.swift:149-164** — start/stop race: `start()` sets `isRunning=true` only after an async `session.startRunning()` hop; a `stop()` inside that window no-ops (`guard isRunning`) → zombie running camera session until the next `CaptureSourceCoordinator.activate()` teardown check catches it. Narrow window; static (no simulator probe — DEV-3 VM policy noted, race not worth device time).
- **F-10 · Low · CaptureSettingsStore.swift:80-87** — `KeychainCaptureSecretStore.save` ignores the `SecItemAdd` status → silent token-persistence failure (pairing reports success, token lost; downstream fails closed: empty token → no header → 401 → typed auth-rejection UX). Contrast: `KeychainSecretStore.store` (AI side) checks statuses and throws.
- **F-11 · Low (hardening) · bridge/server.py:342-347, 362-377** — Origin allowlists accept ANY localhost port (`http://127.0.0.1:<any>` → allowed for both `/token` and `/ws`). REPRO'D (p2 A6: 200; C2: WS connects). Modern browsers are blocked on `/token` by `Sec-Fetch-Site: same-site`→403 (p2 A7) and WS still requires the Bearer token; residual exposure = local-process/very-old-browser only. Suggested: match origin port against the serving port, or drop port-agnostic localhost acceptance.
- **F-12 · Low (hardening) · bridge/audio_worker.py:146-150, 196-238** — Worker trusts its stdin completely: `output_path` = arbitrary file write (mkdir parents + soundfile), `audio_path`/`reference` = arbitrary file read into ffmpeg/model. Only the server process connects (pipe), so exploit requires server compromise first; defense-in-depth gap (no path jail to the TTS temp dir / no op allowlist on paths).
- **F-13 · Low (hardening) · VisionBridgeTransport.swift:103** — WS session uses `URLSessionConfiguration.default` (disk cache + cookie storage) while every other network path in the stack uses `.ephemeral`. No token exposure found (headers not cached; bridge sets no cookies), but inconsistent with the stated no-cache posture.
- **F-14 · Info (documented design) · CaptureConfig.swift:88-113; Info.plist:148-152** — Plaintext `ws://`/`http://` + Bearer on LAN (`NSAllowsLocalNetworking=true`; TLS auto only for .ts.net/443/explicit). Local-first design tradeoff, Tailscale/wss path available; covered by MERGE_THREAT_MODEL (F-KN-4, B2 boundary) and P12-T3 checklist. App-layer `HermesEndpointAsfaleia` cleartext allowlist (RFC1918/loopback/CGNAT only, leading-zero rejection) is the effective control — verified static.
- **F-15 · Low (error path; currently unreachable) · VisionBridgeClient.swift:355-358** — `sendMessage` non-channel (`.gateway` legacy REST) branch: `Task { try? await chatREST(...) }` silently swallows errors, never invokes the caller's `onFailure`, and discards the reply (no `onReply`). Contract violation if ever reached: `CaptureSessionViewModel` passes an `onFailure` closure at :365/:576/:582 expecting it to fire. Reachability: NONE today — `bridge.mode` is pinned `.channel` (CaptureSessionViewModel.swift:300); no code assigns `.gateway`; the ViewModel's own `send()` handles gateway mode separately with proper do/catch → `errorMessage` (:588-604). Even if reached, the 75s processing-guard timeout (:139-150) prevents an `isProcessing` deadlock, but the user gets no reply and no error. Static code-path fact; not probed (iOS-only, unreachable config). Suggested fix: in the REST branch, `do/catch` → forward to `onFailure`/`onError`, and deliver the response via `onReply` (or delete the dead branch with the legacy mode).

## Hypotheses (labeled per R9 — NOT reproduced)

- **H-1 · bridge/server.py:49, 389-411** — `MAX_IMAGE_PIXELS=25M` bounds per-image decode (~75-100MB RAM peak) but concurrent authenticated `/upload`s amplify memory (default executor thread pool bounds concurrency; `client_max_size=21MB` bounds buffers). Load test NOT run (R14 scope: no DoS load beyond caps check). Verify in P12-T1 "upload bombs" with a bounded concurrency probe.
- **H-2 · VisionBridgeTransport.swift:95-133** — `URLSessionVisionBridgeTransport` has no internal lock; `connect/cancel/send/ping` assume main-thread confinement. All reviewed callers are @MainActor-confined (CaptureSessionViewModel, ClaudeBridge main-queue marshalling), so no race demonstrated. Would matter only if a future caller invokes off-main.

---

## Top-3 findings — full repro

### F-1 (Medium) · Orphaned ephemeral TTS files — authenticated unbounded disk growth

**Location:** `bridge/server.py:836-846` (`handle_file`) + `:520-532` (`_gc_ephemeral_loop`).

**Mechanism:** `handle_file` on an expired entry executes `self.ephemeral_files.pop(filename, None)` and returns 404 — **without `entry.path.unlink()`**. The GC loop iterates `self.ephemeral_files` and unlinks only entries it finds there. Once popped, the file is invisible to GC forever (until `_on_cleanup` rmtree at process shutdown, :518). Window: every expiry moment until the next 30s sweep; an attacker simply requests expired files repeatedly (or races every turn's TTL+120s..TTL+150s window).

**Attacker prerequisite:** valid Bearer token + LAN reachability (same bar as any bridge API).

**Impact:** each turn's Chatterbox WAV (up to ~24kHz×2B×~60s ≈ 3MB) is orphaned per request; repeated turns + orphan requests → unbounded growth of `$TMPDIR/vision-bridge-tts-*` on the system volume until bridge restart. Disk-exhaustion DoS against the Mac.

**Repro (executed, exit 0 ×2):**
1. `probes/p1_orphaned_ephemeral_files.py` — boots the REAL `VisionBridgeApp` (TestServer :18801, dummy token; on_startup starts the real GC task). Registers two files exactly like `_synthesize_local_tts` (expires +1s): "orphan" (requested after expiry) and "control" (never requested). Waits past TTL but before the first GC sweep → `GET /files/<orphan>` → **404**; dict-popped=True, still-on-disk=True. Waits for the real GC sweep → **control-unlinked=True** (GC works), **orphan-still-on-disk=True, orphan-absent-from-dict=True** → CONFIRMED.
2. `probes/p1b_handler_level.py` (G4 different invocation) — direct `await bridge.handle_file(FakeRequest(...))` with an expired entry, no HTTP/GC: status=404, dict-popped=True, still-on-disk=True → CONFIRMED at handler level.

**Exact output (p1):** `[p1] after GC sweep: control-unlinked=True orphan-still-on-disk=True orphan-absent-from-dict=True` / `[p1] CONFIRMED: expired-file request orphaned the WAV; GC cannot reclaim it.`

**Not covered by existing tests:** `test_bridge.py::test_security_and_wire_contract` (:302-304) pins expired→404 but never checks the disk state.

**Suggested fix (DO NOT apply — R13):** in `handle_file`'s expired/missing branch, `entry.path.unlink(missing_ok=True)` before pop; alternatively make GC sweep the temp dir for untracked `*.wav` older than TTL. Add a regression test asserting the file is gone after an expired request.

### F-6 (Low) · Query-string tokens leak into bridge logs verbatim

**Location:** `bridge/server.py:552-553` (query-token read) + aiohttp default access logging (`web.run_app`, :1413; `logging.basicConfig` INFO, :42-45).

**Mechanism:** aiohttp's access logger records the full request target including query string. Any client that puts `?token=…` in a URL leaks it to the bridge log — even with `--allow-query-token` OFF (the token is ignored → 401, but the log line still contains it). With the legacy flag ON, every authenticated request would also leak.

**Repro (executed live, exit 0):** `probes/p3_g4_live_curl.sh` — real `python bridge/server.py --port 18804` with dummy env token; `curl "$BASE/activity?token=$TOKEN"` → 401 (R6); server log line 10: `"GET /activity?token=[REDACTED-DUMMY] HTTP/1.1" 401` (R11 NOTE). R10: token absent from every non-access log line (startup banner says `Token: [configured]` ✓).

**Exposure today:** no first-party client uses query tokens (iOS header-only — pinned by `TransportTests.testConnectRequestKeepsTokenOutOfURL` / `testConnectEstablishesSessionWithBearerHeaderAndTokenFreeURL`; p2 F1 + p3 R6 confirm the server ignores them by default). Risk materializes if `--allow-query-token` is enabled or a third-party/integration client uses `?token=`.

**Suggested fix (DO NOT apply):** never accept tokens from query strings (remove the flag or deprecate hard); if kept, redact `token=` values in an access-log filter; document the log-leak consequence in the flag help text.

### F-2 (Low) · Unauthenticated LAN information disclosure via /health and /

**Location:** `bridge/server.py:602-623` (`handle_health`, `handle_status_page`), routes :470-471.

**Mechanism:** `/health` returns model, model_profile, provider, tts/stt engines, WS client count, Hermes reachability, uptime with no auth; `/` serves the status page (which then guides a loopback browser to `/token`). Any LAN peer (bridge binds 0.0.0.0 by default, :1373) can fingerprint the setup pre-auth — useful recon for token brute-force (rate-limited, but the limiter's IP-eviction F-3 and lockout behavior interact).

**Repro (executed, exit 0):** `probes/p2_auth_origin_matrix.py` B1/B2 — unauthenticated `GET /health` → 200 with keys `[clients, hermes, mode, model, model_profile, provider]`.

**Suggested fix (DO NOT apply):** require auth on `/health` (the iOS `checkHealth()` path can add the header), or reduce the unauthenticated payload to `{status:"ok"}`.

---

## Verified-mitigated (already defended — cited, NOT findings)

| # | Mitigation | Evidence / test cite |
|---|---|---|
| 1 | Constant-time token compare (`hmac.compare_digest`) | server.py:555 (static; no timing probe run) |
| 2 | `/token` loopback hardening: peer-IP + proxy-header reject + Host + Sec-Fetch-Site + Origin + no-store | test_bridge.py `test_security_and_wire_contract` #2, `test_tailscale_proxy_security_and_cswsh` #1; p2 A1-A7; p3 R1-R5 |
| 3 | WS CSWSH Origin gate (foreign Origin 403 even with valid token; checked before auth) | test_bridge.py `test_tailscale_proxy_security_and_cswsh` #3; p2 C1/C4; p3 R8 |
| 4 | Auth rate limiter: 12 fails/60s → 429; per-Tailscale-user isolation | test_bridge.py `test_rate_limiter_blocks_and_evicts`, `test_tailscale…` #4; p2 E1-E3; p3 R9 |
| 5 | `/files/{filename}`: 64-hex regex fullmatch + dict lookup (no FS path from user input) → traversal impossible | test_bridge.py `test_security_and_wire_contract` #4 (`../../etc/passwd`→404); p2 D (5 encoded variants → 404) |
| 6 | Upload caps: 5MB image / 15MB audio mid-stream 413; `client_max_size` 21MB | p2 G1/G2; p3 R7 (first pinned evidence — no prior test) |
| 7 | Query-token auth disabled by default | test_bridge.py :285; p2 F1; p3 R6 |
| 8 | iOS Bearer token: headers ONLY, never URL/logs/errors; empty token omits header | TransportTests `testConnectRequestKeepsTokenOutOfURL`, `testConnectEstablishesSessionWithBearerHeaderAndTokenFreeURL`, `testEmptyTokenOmitsAuthorizationHeader`, `testTransportErrorNoActiveSessionDescriptionIsTokenFree`; static grep over Sources |
| 9 | Pairing host policy: decoded-host normalization (F-KN-2), userinfo/subdomain/unicode/percent-residue rejection, RFC1918+loopback+CGNAT+.ts.net allowlist, static token-free reasons | PairingTests (20 tests incl. `testFailureReasonsNeverContainToken`, `testDoubleEncodedHostIsRejected`, `testUserinfoHostSpoofRejected`, `testSubdomainSpoofRejected`) |
| 10 | Pairing/DAT-callback URL logging redacted to `scheme://host` | CaptureLifecycleURLRoutingTests `testRedactedLogStringOmitsTokenFromPairingURL`, `testRedactedLogStringOmitsQueryFromDATCallbackURL`; CaptureLifecycle.swift:71-73 |
| 11 | Channel token Keychain-only (`AfterFirstUnlockThisDeviceOnly`, neutral service); UserDefaults payload excludes it via CodingKeys; legacy migration never touches secrets | CaptureConfig.swift:38-42, CaptureSettingsStore.swift:67-105, 316-324; ConfigMigrationTests |
| 12 | AI secrets Keychain-only; UserDefaults fallback DEBUG+env-gated (never Release) | KeychainSecretStore.swift:97-103; KeychainSecretStoreTests |
| 13 | AI endpoint validation: HTTPS mandatory (Direct) / cleartext allowlist RFC1918+loopback+CGNAT (Hermes), no credentials/query in base URL, leading-zero IPv4 rejection, redirects rejected | HermesEndpointAsfaleia.swift; AIHTTPClient.swift:71-88; AIHTTPClientTests / AIFailureBehaviorTests |
| 14 | Bounded AI request/response bodies (10MB/8MB), status-only errors (SEC-005), bounded retry (3 attempts, capped backoff), typed 7xxx errors | AIHTTPClient.swift:28-164, 246-349; AIRetryPolicy.swift; AIErrorTaxonomy.swift |
| 15 | Outbound PII redaction on every provider-bound text field (checksum-gated IBAN/card/AFM) | OpenAIChatRequestBuilder.swift:46-72; PIIRedactionBypassTests |
| 16 | Audio session single-owner with recursive-lock semantics; interruption/media-reset fixes F-P4T3-1/2/3 | AudioSessionManager.swift:136-258; AudioSessionSequenceTests, AudioSessionTests |
| 17 | Capture-source exclusivity + zombie-teardown guard (`.teardownIncomplete`) | CaptureSourceCoordinator.swift:99-126; CameraSourceSwitchingTests, FrameSourceContractTests |
| 18 | Audio worker stdout-desync protection: any cancel/timeout/framing error resets the subprocess | server.py:239-255; test_bridge.py `test_audio_worker_resets_on_cancellation` |
| 19 | Retain cycles: closure sweep — all escaping closures/Tasks capture `[weak self]` (VisionBridgeClient, RayBanManager listeners, SpeechManager tap/recognition/remoteAudioTask, pairing observer, ViewModel callbacks); deinit cancels transport/timers | static sweep (no findings) |
| 20 | Status page XSS → /token chain blocked: status.html renders exclusively via `textContent` (no innerHTML) | static grep bridge/status.html (26/26 textContent) |
| 21 | STT/TTS failover never fakes audio: typed outcomes, cancellation-silent, empty-audio rejection | SpeechPipeline.swift:318-386; SpeechPipelineTests |
| 22 | Apple STT on-device-only hard rule (no silent cloud speech) | SpeechManager.swift:399-405 |

## Cross-references (other red-team tasks)

- F-5 (log transcripts) + F-14 (plaintext LAN) → P11-T4 privacy/data-flow scope.
- F-3/F-4 (limiter eviction, WS flood) + H-1 (upload bombs) → P12-T1 pentest checklist.
- F-8/F-9 (iOS lifecycle races) → P12-T2 iOS pentest (VM-substituted per DEV-3).
- Token-in-URL pairing design (clipboard/scheme-hijack) → already documented MERGE_THREAT_MODEL F-KN-4 (Medium–High, P12-T2/T3 pending) — NOT re-filed here.

## Resume-session audit of prior-run artifacts (2026-12-09)

The interrupted run's artifacts were audited before reuse (dispatch requirement); nothing completed was redone:

- **Probe scripts** (`probes/p1`, `p1b`, `p2`, `p3`) read in full — sound R14 discipline (disposable ports, dummy tokens, trap-kill), correct exit-code contracts. `p1b`/`p2`/`p3` re-executed fresh this session (exit 0 ×3; g4-independent.log items 10-12). `p1` (31s GC-wait e2e) not re-run — F-1 already re-confirmed fresh at handler level via `p1b` + statically.
- **Key findings re-verified statically against source:** F-1 (server.py:842-845 pop-without-unlink; GC :520-532 iterates dict only) · F-6 (:552-553 query read + aiohttp access log; live re-confirmed p3 R11) · F-7 (:287-291 `O_TRUNC` on existing file preserves old mode; 0600 applies only at creation) · F-10 (CaptureSettingsStore.swift:80-87 `SecItemAdd` status discarded).
- **Info.plist full read** (prior pass cited only :148-152): no new findings. `MWDAT.ClientToken` empty + `MetaAppID=0` (dev placeholders, no secret material) · only ATS exception is `NSAllowsLocalNetworking` (F-14, stands) · `visionbridge://` scheme = F-KN-4 (threat-model documented, not re-filed) · background modes/EAA protocols match DAT requirements · all privacy usage strings present.
- **Error-path sweep of bridge:** 18 broad `except Exception` sites in server.py + 3 in audio_worker.py reviewed — all fail-safe best-effort (Hermes probe → "unreachable"; dead-WS discard; STT failover logging; worker op errors typed `{"ok": false}`). No silent-swallow finding beyond F-12/F-15.
- **Concurrency confirmations:** PIL decode/resize offloaded via `asyncio.to_thread` (server.py:956/998/1079 — corroborates H-1 executor note) · temp files via `tempfile.NamedTemporaryFile` (O_EXCL, 0600) in `mkdtemp` 0700 dir · CaptureKit: 8 files with actor/@MainActor isolation; `AIRouter` is an actor · upload contract: iOS expects 204, server returns 204 (server.py:975) — cross-boundary check clean.
- **Cross-task observation (flagged, not acted on — R12):** orphaned P11-T4 disposable proxy (PID 5884) bound :18801 since 16:11; left untouched, this pass used :18802/:18804 only. Orchestrator should have P11-T4 owner reap it.

## Coverage & limits

- Every in-scope file read line-by-line (9.5k LOC) across both passes; resume pass added F-15 + Info.plist full read + bridge error-path/concurrency sweeps. Probes: 3 scripts re-executed fresh (exit 0 ×3) + prior-run p1 evidence; 5+ findings re-attempted with 2 different invocations each (g4-independent.log, both sessions).
- NOT probed: Swift runtime behavior (no simulator probes — static findings F-8/F-9/F-10/F-15 labeled with trigger conditions), timing side-channels (constant-time compare is static-verified), load/DoS beyond caps (H-1 → P12-T1), real Hermes/audio-worker interaction (MLX models out of probe scope; worker framing pinned by existing test).
- R7: all tokens in this report/probes are dummy values; real token file (`~/.config/vision-bridge/token`) never read or printed.