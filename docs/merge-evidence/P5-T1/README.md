# Evidence — P5-T1

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, tdd_guide, api_design, security_reviewer]
- **Owned Paths Touched:**
  - `Sources/RollingCaptureKit/Transport/VisionBridgeClient.swift` (MODIFIED — 593 → 565 lines: channel logic rewired onto the seam; delegate conformance + inline builders removed)
  - `Sources/RollingCaptureKit/Transport/VisionBridgeTransport.swift` (NEW, 156 — protocol + request/event/error types + URLSession implementation)
  - `Sources/RollingCaptureKit/Transport/BridgeMessage.swift` (NEW, 75 — pure inbound parser)
  - `Sources/RollingCaptureKit/Transport/BridgeOutbound.swift` (NEW, 45 — pure outbound payload builders)
  - `Sources/RollingCaptureKit/Transport/BridgeMultipart.swift` (NEW, 60 — pure multipart body builders, injectable boundary)
  - `Sources/RollingCaptureKit/Transport/ReconnectBackoff.swift` (NEW, 31 — pure capped-exponential schedule)
  - `Tests/RollingCaptureKitTests/TransportTests.swift` (NEW, 826 — 44 tests + fake transport/scheduler doubles)
  - `docs/merge-evidence/P5-T1/**` (this folder: README.md, g2-tdd.log, g3-regression.log, g4-independent.log, g5-review.md, p5t1_session_probe.py, p5t1_upload_probe.py, ws_probe.py + mock_hermes.py copied read-only from P9-T1)

  Nothing else touched — `git status --short` scoped to owned paths proves it. Session/**, Configuration/**, Package.swift, ledger, other evidence dirs and parallel agents' in-flight files (P3-T1 Glasses/DAT, P4-T1 Audio/Speech) untouched (R12).
- **Commit Hash (local):** N/A — orchestrator commits (R1). Suggested: `git add Sources/RollingCaptureKit/Transport Tests/RollingCaptureKitTests/TransportTests.swift docs/merge-evidence/P5-T1`

## Contract (G1)

Master plan §8 P5-T1 (lines 486-494): isolate networking from logic. Contract: Protocol `VisionBridgeTransport` · pure message parser · reconnect backoff · cancel/reset · token from Keychain. TDD red: every message type, invalid JSON, disconnect, duplicate connect → green → refactor. Independent check: black-box against a local bridge instance. Accept: tests + black-box. Task-prompt design requirements 1-6 (protocol seam, pure parser with typed errors + safe unknown handling, deterministic injectable backoff, cancel/reset semantics, token only via config/Keychain seam never in logs/errors/URLs, type-name decision).

Oracle cross-check (read-only, R10): `~/vision-bridge/bridge/server.py` — 14 routes (:470-483); WS inbound `status/transcript/reply/thinking` (:1018,:1049,:1062,:1140,:1156,:1193-1196); outbound chat has NO `type` field (:1065-1085), `cancel/reset/set_model` typed (:1042-1063); Bearer header-only auth (:548-559); upload multipart + exact 204 (:898-975); `audio_url` = `/files/<hex>.wav` path (:1356). Full diff table in `g4-independent.log` §G4e.

## Architecture (what was built)

- **`VisionBridgeTransport` protocol** (public): `connect(request:handler:)` / `send(text:completion:)` / `ping(completion:)` / `cancel()` — the network seam. Contract documented on the type: connect supersedes (stale events undeliverable), send/ping total (noActiveSession error without a session), cancel idempotent, connect-after-cancel fresh. `URLSessionVisionBridgeTransport` (internal) is the production implementation: fresh session per connect, task-identity stale guards (pre-P5 `task === webSocket` pattern), delegate close events, ping liveness.
- **Pure parser** `BridgeMessageParser.parse(_:) throws -> BridgeInboundMessage` (`.status/.transcript/.reply(text:audioURLPath:)/.thinking/.unknown`) — zero URLSession/Network deps; typed errors `invalidJSON` (unparseable, `.allowFragments` taxonomy) / `notAnObject` (parsed-wrong-shape) / `missingType`; field coercion faithful to pre-P5 `as? String ?? ""`; empty/absent `audio_url` → nil. Client ignores parse errors exactly like the old silent guard-else.
- **Pure outbound builders** `BridgeOutboundMessage.chat/cancel/reset/encodeJSON` (chat carries NO `type` — server contract) + `BridgeMultipartBody.imageBody/audioBody` with injectable boundary, byte-exact pre-P5 layout (total `Data(String.utf8)` helper — no force-unwraps).
- **Reconnect backoff** `ReconnectBackoff` — pure capped-exponential [2,4,8,15,30]s + `persistentFailureAttempt = 5` hint; jitter policy as implemented: NONE (deterministic; P5-T4 seam). Client schedules retries through the injectable `RetryScheduler` typealias (production: main-queue asyncAfter; tests: synchronous fake) with a UUID-token pending-reconnect slot replacing DispatchWorkItem cancellation.
- **Cancel/reset** — `handleSessionLost` unified path (dedup per generation, dead-session teardown = no zombies, onDisconnect/onError ordering faithful to pre-P5), `disconnect()` (manual flag + transport.cancel + token clear), `resetConversation` idempotent, `deinit` cancels transport. Generation bookkeeping drops superseded-session events.
- **Token from Keychain** — unchanged seam: `TokenKeychain` (service `com.johnak.visionbridge`, deliberately NOT renamed — P5-T2/P13-T4) → `ClaudeConfig.channelToken` → `VisionBridgeConnectRequest.headers["Authorization"]` (WS) / `setValue(...forHTTPHeaderField:)` (REST). Never in URLs, logs or error strings. Service-name flag preserved for P5-T2.
- **Type-name decision (documented):** concrete type stays `ClaudeBridge`; added `public typealias VisionBridgeClient = ClaudeBridge` (VisionBridgeClient.swift:560-565). Zero breakage for the Session consumer (`CaptureSessionViewModel` untouched — compiles + all suites green). Full rename = P6-T1.

## New tests (44; RollingCaptureKitTests 104 → 148 incl. parallel-agent additions)

- **Parser (12):** every inbound type valid; status variants; reply audio_url present/absent/empty→nil; thinking; unknown-type safe; invalid/truncated/empty JSON → typed error; non-object shapes (array/scalar/null) → notAnObject; missing/wrong-typed `type` → missingType; missing text fields → empty strings (pre-P5 coercion); structural-only error descriptions.
- **Builders (7):** chat shape (no `type` key, optional base64 image); cancel/reset shapes (source presence rules); JSON round-trip; multipart image/audio byte-exact pins (independently constructed expectations); audio+image part ordering; boundary injectability.
- **Backoff (4):** schedule pins 2/4/8/15/30 + cap at attempt 6/100; hint-attempt constant; custom schedule injection; non-positive clamp.
- **Seam types (2):** token-out-of-URL in connect request; noActiveSession description token-free.
- **Lifecycle vs fake transport (19):** Bearer header + token-free URL on connect; empty-token omits header; status→connected; reply audio_url resolution against baseURL; empty transcript ignored (canary); invalid/unknown frames ignored, session survives; **disconnect mid-utterance** (transcript delivered → fail → torn down + onDisconnect + "Connection lost" + 2s schedule); **full backoff schedule through the real client path** (attempts 1-5 → 2/4/8/15/30 + attempt-5 hint); disconnect cancels pending reconnect; **duplicate connect supersedes** (stale handler event dropped, current session works); disconnect characterization (onDisconnect per call, idempotent transport cancel, post-disconnect send → notConnected); cancel/reset frames + idempotent resetConversation; send-while-disconnected error path; outbound chat frame shape; **token leak sweep** across full lifecycle (token ONLY in connect headers); session-lost dedup per generation (.failure+.closed race); foreground ping probe failure → reconnect.

Doubles: `FakeVisionBridgeTransport` (supersession parks stale handlers; total send/ping; idempotent cancel) + `FakeRetryScheduler` (captures delays, synchronous fire) + runloop-spinning `waitUntil` (events marshal to main).

## Gates
- **G1 Contract:** pass — README opened IN_PROGRESS before any code edit; goal/owned/acceptance from master plan §8 + task prompt.
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — RED-A: tests written FIRST against unchanged sources → exit 1 (API absent). RED-B runs 1-2: stub phase; run 1 exposed test-side compile bugs (iteration 1/3); run 2 blocked by parallel P3-T1's in-flight R0llingTests file (transient, documented). RED-B runs 3-4: isolated per-target build + `xcrun xctest` (R12 — no foreign files touched); run 3 crashed on a test-side force-unwrap (iteration 2/3 index guards + iteration 3/3 UTF-8 fixture); run 4 = full assertion-level RED: 148 executed, 101 assertion failures + 1 timeout, 39 failing cases — ALL in TransportTests, other 88 green against stubs. GREEN: implementation → 148/148 exit 0 (one parser taxonomy fix found by the pre-written test — `.allowFragments`; test NOT weakened). R11 budget: 3/3 iterations, all test-side, zero product findings from red.
- **G3 Regression:** pass (`g3-regression.log`) — FULL `swift test --scratch-path .build-p5t1` (own scratch path; .build-p3t1/.build-p4t1/.build-p4t3 untouched): **550/550, 0 failures, exit 0** — RollingCaptureKitTests **148/148** + R0llingTests **402/402**. Baseline delta vs 463 (P2-T3): +87 = my 44 + parallel-agent additions (P3-T1 MetaGlassesLiveAdapterTests etc.; P4-T1 AudioSessionSequenceTests + CaptureConfigCharacterizationTests + others) — all green. 5/5 python guards exit 0 (each separately). iOS sim build SKIPPED with justification: Transport is library-only, no iOS-specific API introduced (Foundation/Network only — same imports as pre-P5); the full macOS suite compiled and exercised every changed code path including the Session consumer's compile surface; RAM-capped host (3-agent concurrency). Warnings: 114 warning lines in the full build log — v5 language mode + StrictConcurrency upcoming feature; same Sendable-capture class as pre-existing sites (SpeechManager, CaptureConfig) and the pre-P5 ClaudeBridge closure patterns; no errors. (P2-T3's "0 warnings" was an incremental-build artifact.)
- **G4 Independent Check:** pass (`g4-independent.log`) — black-box vs a REAL bridge instance independent of unit tests (R4/D7): repo `bridge/` (P9-T1) on 127.0.0.1:**18799** with dummy token via env (R14: live :18790 NEVER touched) + mock Hermes on :18798 (P9-T1 tool, copied read-only) + `--tts-mode ios` (no MLX worker spawn, RAM-capped host). G4a curl: /health 200 no-auth; /activity 401 no-token / 200 dummy-token. G4b ws_probe: 401/401/upgrade+connected-frame. G4c session probe: opening frame → client-exact chat frame (no `type`) → thinking+reply frames (id echoed, parser shapes) → cancel accepted → reset → `session_reset` broadcast. G4d upload probe: 401 no-token; client-exact multipart layout → **204**. §G4e contract-diff table (client vs server.py file:line, 16 rows incl. two documented findings: `set_model` WS type is server-side-only — client uses REST /config/*; gateway `/chat` has no bridge route — pre-existing legacy fallback, unchanged). Cleanup: PIDs killed, ports verified free.
- **G5 Adversarial:** pass (`g5-review.md`) — self adversarial pass (G5 minimum per task prompt; full independent red-team = P11-T2/P12-T1, R13): token-leak audit (all 6 channelToken sites header-only; error/log/URL sweeps; leak-sweep test pins), malformed-frame matrix (all fail safe, session survives), duplicate-connect/race analysis (generation guards, dedup, token slot, zombie teardown — each pinned), intentional behavior deltas documented (dead-session teardown, deinit cancel, ping-timer invalidation, token-based retry, delegate move), residual risks flagged for P11/P12 (frame-size cap, server-echo trust boundary). 64-hex real-token-shape scan over owned paths + evidence: clean (only SDK cache hashes in compiler lines).

## Commands Run
1. `swift test --scratch-path .build-p5t1 --filter TransportTests` (RED-A — tests first, sources unchanged) → exit 1 (compile: target API absent — expected red)
2. `swift build --scratch-path .build-p5t1 --target RollingCaptureKitTests` (stub phase) → exit 0
3. `swift test --scratch-path .build-p5t1 --filter TransportTests` (RED-B run 1) → exit 1 (test-side compile bugs + P3-T1 block)
4. `swift test --scratch-path .build-p5t1 --filter TransportTests` (RED-B run 2) → exit 1 (P3-T1 in-flight R0llingTests block — transient)
5. `swift build --target RollingCaptureKitTests && xcrun xctest .build-p5t1/debug/RollingCaptureKitTests.xctest` (RED-B run 3, isolated) → exit 133 (test-side force-unwrap crash)
6. `xcrun xctest .build-p5t1/debug/RollingCaptureKitTests.xctest` (RED-B run 4) → exit 1 — assertion-level RED captured (148 exec, 39 failing cases, all TransportTests)
7. `swift build --scratch-path .build-p5t1 --target RollingCaptureKitTests` (GREEN) → exit 0
8. `xcrun xctest .build-p5t1/debug/RollingCaptureKitTests.xctest` (GREEN) → exit 0 — **148/148**
9. `swift test --scratch-path .build-p5t1` (G3 FULL) → exit 0 — **550/550** (148 CaptureKit + 402 R0lling, 0 failures)
10. `python3 verification/verify_all_subsystems.py` → exit 0
11. `python3 verification/verify_theme_apple_meta_compliance.py` → exit 0
12. `python3 verification/verify_assistant_chat_context.py` → exit 0
13. `python3 verification/verify_transcript_keyword_tagging.py` → exit 0
14. `python3 verification/verify_ui_source_contracts.py` → exit 0
15. G4: launched mock Hermes (:18798) + bridge (:18799, `VISION_BRIDGE_TOKEN=test-token-not-real`, `--tts-mode ios`) → ready in 0.5s
16. G4a: `curl /health` → HTTP 200; `curl /activity` → 401; `curl -H "Authorization: Bearer test-token-not-real" /activity` → 200
17. G4b: `bridge/.venv/bin/python docs/merge-evidence/P5-T1/ws_probe.py --port 18799 --token test-token-not-real` → exit 0 (PASS)
18. G4c: `bridge/.venv/bin/python docs/merge-evidence/P5-T1/p5t1_session_probe.py --port 18799 --token test-token-not-real` → exit 0 (PASS, 0 contract violations)
19. G4d: `bridge/.venv/bin/python docs/merge-evidence/P5-T1/p5t1_upload_probe.py --port 18799 --token test-token-not-real` → exit 0 (PASS: 401 gate + 204)
20. G4 cleanup: `kill <mock> <bridge>`; `lsof -i :18798 -i :18799` → 0 lines; `ps` → 0 processes
21. G5 greps: channelToken sites (6, all header-only); print audit; 64-hex scan → clean

All swift/xcrun commands ran with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer` (DEV-1).

## Notes / Deviations
- **Type-name decision:** `ClaudeBridge` kept as the concrete type; `public typealias VisionBridgeClient = ClaudeBridge` added (zero breakage — Session consumer untouched, suites green). Full rename deferred to P6-T1 per task prompt.
- **P2-T3 handoff items consumed (9 → status):**
  1. `handleWebSocketMessage` :215-261 → **DONE** — pure `BridgeMessageParser` + client dispatch; every type + malformed paths pinned (12 parser tests + 5 lifecycle tests).
  2. `sendMessage` payload builder :278-285 → **DONE** — `BridgeOutboundMessage.chat/encodeJSON`; shape pinned.
  3. `sendCancel/sendReset` builders :302-317 → **DONE** — `BridgeOutboundMessage.cancel/reset`; shapes + idempotent reset pinned.
  4. multipart builders :328-348/:366-395 → **DONE** — `BridgeMultipartBody.imageBody/audioBody`, injectable boundary; byte-exact pins + G4d live 204.
  5. backoff schedule :496-535 + disconnect paths → **DONE** — pure `ReconnectBackoff` (schedule pinned) + injectable `RetryScheduler` + unified `handleSessionLost`; full disconnect/reconnect cycle tested vs fake transport AND live bridge (G4c).
  6. `disconnect()` semantics :164-178 → **DONE** — testable via fake transport (cancel-pending-reconnect + characterization tests).
  7. CaptureConfig Keychain persistence :75-88/:149-165 → **PARTIAL BY DESIGN** — Configuration/** not owned (P5-T2). Transport reads the token ONLY through the existing config seam into headers; never hardcoded/logged (leak-sweep test). Token-storage protocol injection + service-name unification remain P5-T2/P13-T4 jobs (flag preserved, NOT renamed here).
  8. VAD/resample pipeline `SpeechManager` :211-256 → **NOT CONSUMED** — Audio/** not owned (P4-T1/P4-T2). Documented.
  9. Platform-guarded adapters (CameraManager/RayBanManager) → **NOT CONSUMED** — need an iOS test target; P3-T1 (parallel, in flight) adds the third conformer. Documented.
- **Token-handling design:** Keychain (`TokenKeychain`, service unchanged) → `ClaudeConfig.channelToken` → connect-request headers / REST auth headers ONLY. No token in URLs (F3 moot), logs, or error strings; pinned by `testTokenNeverLeaksIntoCallbacksOrRequestArtifacts` + G4 dummy-token discipline.
- **RED-B workaround (documented deviation):** full `swift test` bundle builds were transiently blocked by parallel P3-T1's in-flight `MetaGlassesLiveAdapterTests.swift` (untracked, mtime seconds old, referenced not-yet-existing types). Isolated per-target build + `xcrun xctest` used for the red/green cycle (R12 honored — zero foreign files touched); the FULL suite ran at end state once P3-T1's code compiled (550/550 green, command 9).
- **Suite-count delta:** 463 baseline → 550 at P5-T1 end state: +44 mine, +43 parallel-agent additions (all green; attributable via git status + suite names in g3-regression.log).
- **iOS sim build skipped** — justification in G3 above (library-only seam, no iOS-specific API, macOS suite covers all changed paths, RAM-capped host).
- **R7:** dummy tokens only (`test-token-not-real`, `definitely-wrong-token`, `dummy-hermes-key-not-real`); live :18790 never contacted; 64-hex scan clean.
- **No ledger update:** `docs/MERGE_FEATURE_INVENTORY.md` / `MERGE_DEVIATIONS.md` are NOT owned paths (R12) — orchestrator updates §13. No deviations requiring the ledger this task (sim-build skip justified above; P3-T1 block was transient and worked around within owned paths).