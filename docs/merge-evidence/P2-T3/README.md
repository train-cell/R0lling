# Evidence — P2-T3

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, tdd_guide, test-driven-development, cv_safe-refactor, code_reviewer]
- **Owned Paths Touched:**
  - `Tests/RollingCaptureKitTests/FrameSourceContractTests.swift` (NEW, 9 tests on macOS + 1 iOS-only conformance check that compiles out on macOS)
  - `Tests/RollingCaptureKitTests/TransportMessageParsingTests.swift` (NEW, 14 tests)
  - `Tests/RollingCaptureKitTests/WAVEncoderGapTests.swift` (NEW, 3 tests)
  - `Tests/RollingCaptureKitTests/ModeManagerPersistenceGapTests.swift` (NEW, 7 tests)
  - `Tests/RollingCaptureKitTests/CaptureURLRouteFailurePathTests.swift` (NEW, 8 tests)
  - `docs/merge-evidence/P2-T3/**` (this folder: README.md, g2-tdd.log, g3-regression.log, g4-independent.log, probe-url-behavior.swift)

  Nothing else touched — `git status --short` + empty `git diff --stat` prove it (g4-independent.log §G4c). Zero Sources/** edits (R12 honored; untestable surfaces documented as P5-T1 handoff items below). Pre-existing untracked artifacts (`Apps/R0llingApp/build-sim/`, `node_modules/`, `package.json`, `pnpm-lock.yaml`) untouched.
- **Commit Hash (local):** N/A — orchestrator commits (R1). Suggested: `git add Tests/RollingCaptureKitTests/FrameSourceContractTests.swift Tests/RollingCaptureKitTests/TransportMessageParsingTests.swift Tests/RollingCaptureKitTests/WAVEncoderGapTests.swift Tests/RollingCaptureKitTests/ModeManagerPersistenceGapTests.swift Tests/RollingCaptureKitTests/CaptureURLRouteFailurePathTests.swift docs/merge-evidence/P2-T3`

## Contract (G1)

Master plan §8 P2-T3 (line 389): FrameSource contract with a fake source, transport message parsing, PCM encoding, ModeManager persistence, lifecycle URL parsing. Independent check (line 391): clean build + failure-path coverage (invalid JSON, disconnect, duplicate URL). Accept (line 393): `swift test --filter RollingCaptureKitTests` green with substantive assertions.

Method (R9 zero guessing): every testable surface was read in full before authoring — `DAT/FrameSource.swift` (48), `Transport/VisionBridgeClient.swift` (593, in two chunks), `Modes/ModeManager.swift` (114), `Models/ChatModels.swift` (72), `Modes/VisionMode.swift` (93), `Configuration/CaptureConfig.swift` (166), `DAT/CaptureLifecycle.swift` (133), WAVEncoder inside `Audio/SpeechManager.swift` (:52-94), plus the two real FrameSource conformers (`CameraManager`, `RayBanManager`) and both existing test files (37 tests, read to avoid duplication). Foundation URL edge behavior was probed, not assumed (`probe-url-behavior.swift`, exit 0).

## New tests (41 on macOS; RollingCaptureKitTests 37 → 78)

### FrameSourceContractTests.swift (9 + 1 iOS-only)
Test-local `FakeFrameSource` (scriptable, mirrors CameraManager's observable lifecycle with file:line refs in the header comment) proves: initial disconnected/no-frame state; start → running+connected; idempotent start while running (CameraManager guard :76); non-destructive consumeFrame returning the same frame twice (CameraManager :166-176); latest-frame-wins replacement; stop → disconnected retaining last frame (CameraManager semantics; RayBanManager divergence documented as finding F2); throwing start() propagates and leaves state stopped (session pattern CaptureSessionViewModel :394-402); `any FrameSource` existential usability (P3-T1 seam); error-status label/isConnected pin. iOS-only: compile-time conformance proof for CameraManager/RayBanManager (both platform-guarded; compiles away on macOS).

### TransportMessageParsingTests.swift (14)
Pure wire types only (scope decision documented in the file header): `HermesInfoResponse` full/minimal decode, missing-`ok` keyNotFound, wrong-type typeMismatch, invalid+truncated+empty JSON throw; `ChatResponse` missing-conversation-id/missing-text keyNotFound, empty tool_calls, invalid+truncated throw; `ToolCallResult` null result → NSNull (AnyCodable decodeNil branch); `HealthResponse` wrong-type throw; `ClaudeBridgeError` all three descriptions + LocalizedError conformance; `ConnectionMode` raw values/round-trip/invalid.

### WAVEncoderGapTests.swift (3)
Default sampleRate parameter pinned to 16kHz (Server-STT contract); 1-second (16000-sample) clip round-trip through an INDEPENDENT parser (all header fields, UInt32 chunk arithmetic at scale, mono pin, byte-exact LE payload fidelity); sample counts at the actual VAD boundaries (preRollLimit 4000 = 250ms @16kHz, SpeechManager :104; plus odd 4001). Stereo does not exist to test: encoder is mono-only by design (channels=1 hardcoded, :61-71) — no channel-count parameter.

### ModeManagerPersistenceGapTests.swift (7)
Corrupted CustomModes blob → built-in fallback (no crash); stale active-mode id → general fallback + valid-id positive control; corrupted hidden-IDs data → empty set; deleteCustomMode cannot remove built-ins (:46 `!isBuiltIn`); hidden-custom-id inconsistency (finding F1, characterized not fixed); multi-custom overwrite+ordered reload; toggle round-trip both directions (hide → unhide → empty array stored).

### CaptureURLRouteFailurePathTests.swift (8)
Duplicate consecutive URLs (route stateless; handleURL posts per delivery — no dedup); pairing route ignores empty query (`?` → Foundation query "")/fragment/bare; percent-encoded host `%70air` decodes to `pair` → .pairing (finding F3, probe-verified); userinfo cannot spoof pair host (`pair@evil.com` → host evil.com → .unknown); subdomain `pair.evil.com` → .unknown; DAT key presence matters not value (empty value + buried key); DAT query key case-SENSITIVE (unlike scheme/host, CaptureLifecycle :110-113); fragment doesn't disturb DAT routing.

## Gates
- **G1 Contract:** pass — this README opened IN_PROGRESS before any code edit; goal/owned paths/acceptance from master plan §8 P2-T3 + task prompt.
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — honest accounting: no product source changes allowed (R12), so there is no adaptation step; batch 1 saw genuine RED twice (test-side bugs: missing FrameSourceStatus Equatable conformance; platform-guarded conformers not in scope on macOS — both diagnosed and fixed within R11 budget 2/3 iterations, zero product findings from red). Batches 2-5 immediate-green = characterization (pinned existing behavior). Final: 78/78 filtered green.
- **G3 Regression:** pass (`g3-regression.log`) — full suite **463/463** (RollingCaptureKitTests 78/78 + R0llingTests 385/385, 0 failures; both bundle totals captured); 5/5 python guards exit 0 (final state); build 0 warnings. iOS sim build SKIPPED with justification: zero Sources/Package/Apps changes — app binary inputs byte-identical to the P2-T2 clean-sim-build-proven state; CaptureKit tests run on macOS via SwiftPM only.
- **G4 Independent Check:** pass (`g4-independent.log`) — (a) CLEAN BUILD: `rm -rf .build` → DAT 1.1.0 re-resolved from GitHub → `swift test --filter RollingCaptureKitTests` **78/78 green, exit 0** (no stale incremental state); (b) failure-path coverage table: invalid JSON / malformed-truncated / wrong-type / disconnect (contract level) / duplicate URL / corrupted persistence / start failure / host spoofing → each mapped to covering tests; full WebSocket disconnect-reconnect cycle documented as P5-T1 handoff (network-entangled); (c) git scope proof: owned paths only, empty `git diff --stat`; (d) English compliance: 0 Greek chars in all authored files.
- **G5 Adversarial:** n/a — test-only task; no product source changes (R12). The two contract findings below are recorded for P5 review instead.

## Commands Run
1. `xcrun swift docs/merge-evidence/P2-T3/probe-url-behavior.swift` (R9 Foundation URL probe) → exit 0
2. `swift test --filter RollingCaptureKitTests` (batch 1 FIRST RUN) → exit 1 — RED: FrameSourceStatus not Equatable (test bug, iteration 1/3)
3. `swift test --filter RollingCaptureKitTests` (batch 1 SECOND RUN) → exit 1 — RED: CameraManager/RayBanManager not in scope on macOS (platform guards; test bug, iteration 2/3)
4. `swift test --filter RollingCaptureKitTests` (batch 1 THIRD RUN) → exit 0 — GREEN: FrameSourceContractTests 9/9, suite 46
5. `swift test --filter RollingCaptureKitTests` (batch 2) → exit 0 — TransportMessageParsingTests 14/14, suite 60 (immediate green)
6. `swift test --filter RollingCaptureKitTests` (batch 3) → exit 0 — WAVEncoderGapTests 3/3, suite 63 (immediate green)
7. `swift test --filter RollingCaptureKitTests` (batch 4) → exit 0 — ModeManagerPersistenceGapTests 7/7, suite 70 (immediate green)
8. `swift test --filter RollingCaptureKitTests` (batch 5) → exit 0 — CaptureURLRouteFailurePathTests 8/8, suite 78 (immediate green)
9. `swift build --build-tests` (FULL, final state) → exit 0, 0 warnings
10. `swift test` (FULL suite) → exit 0 — **463/463** (78 CaptureKit + 385 R0lling, 0 failures)
11. `python3 verification/verify_all_subsystems.py` → exit 0
12. `python3 verification/verify_theme_apple_meta_compliance.py` → exit 0
13. `python3 verification/verify_assistant_chat_context.py` → exit 0
14. `python3 verification/verify_transcript_keyword_tagging.py` → exit 0
15. `python3 verification/verify_ui_source_contracts.py` → exit 0
16. `git check-ignore .build` → exit 0 (".build" ignored — wipe safe)
17. `rm -rf .build && swift test --filter RollingCaptureKitTests` (G4a CLEAN BUILD) → exit 0 — DAT 1.1.0 re-resolved, **78/78 green**
18. `git status --short` + `git diff --stat` (G4c scope proof) → exit 0 — owned paths only, zero tracked changes
19. Greek-Unicode scan of 9 authored files → 2 hits (verbatim plan quotes) → replaced with English paraphrases + §8 line refs → re-scan 0 hits
20. `swift test --filter RollingCaptureKitTests` (FINAL state, after comment-only edit) → exit 0 — 78/78 green

All swift/xcrun commands ran with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer` (DEV-1).

## Notes / Deviations
- **New files instead of extending P2-T1/P2-T2 test files:** the work plan said "extend" for PCM/ModeManager/URL gaps; new sibling files were chosen instead so the P2-T1 (25 tests) and P2-T2 (12 tests) evidence references (exact counts in their logs/READMEs) stay intact. Same owned path, cleaner accounting.
- **Honest G2 note:** plan §8 P2-T3 TDD says each test is written Red first and passes after adaptation; R12 forbids source adaptation, so batches 2-5 were immediate-green characterization. Batch 1's two REDs were test-side bugs (documented in g2-tdd.log), not product findings. No behavior change in this task.
- **Findings (characterized, NOT fixed — R12):**
  - **F1 — ModeManager hidden-custom-id inconsistency:** hiding a CUSTOM mode id has no visual effect (`visibleModes` filters built-ins only, ModeManager.swift:20-27) while `isBuiltInModeVisible(customId)` returns false (:68-70); the inconsistency survives persistence. Pinned by `testHiddenIdOnCustomModeDoesNotHideItFromVisibleModes`. → P5 review.
  - **F2 — FrameSource stop-time divergence:** `RayBanManager.stop()` clears `latestFrame` (RayBanManager.swift:420) while `CameraManager.stop()` retains it (CameraManager.swift:159-164); the protocol specifies neither. P3-T1's `LiveMetaGlassesAdapter` must choose explicitly. Documented in FrameSourceContractTests.swift header.
  - **F3 — Foundation percent-decodes URL hosts:** `visionbridge://%70air` has host `pair` (probe-verified) and routes to `.pairing`. Not a vulnerability (same trust level as the literal URL), but P5-T3's pairing sink should know host spelling is not canonicalized.
  - **F4 (informational):** DAT callback query key is case-SENSITIVE (`metaWearablesAction` exact) while scheme/host are case-insensitive — intentional per CaptureLifecycle.swift:110-113, now pinned by test.
- **P5-T1 handoff items (testable-transport redesign; file:line + why untestable now):**
  1. `Transport/VisionBridgeClient.swift:215-261` — `handleWebSocketMessage` (private): status/transcript/reply/thinking parsing entangled with `DispatchQueue.main.async` + instance callbacks; WebSocket message types untestable without a live socket. Extract as a pure static parser (e.g. `enum BridgeMessage` + `static func parse(_ text: String) -> BridgeMessage?`).
  2. `Transport/VisionBridgeClient.swift:278-285` — `sendMessage` payload builder inline in a method requiring a live `webSocket` + `isConnected` guard. Extract payload construction as a pure function.
  3. `Transport/VisionBridgeClient.swift:302-317` — `sendCancel`/`sendReset` payload builders inline, sent via `webSocket?.send`. Extract.
  4. `Transport/VisionBridgeClient.swift:328-348` (uploadImage) and `:366-395` (uploadAudio) — multipart body builders inline, URLSession-entangled; boundary is a runtime UUID. Extract body builder with injectable boundary.
  5. `Transport/VisionBridgeClient.swift:197-213` (receive-failure disconnect path) + `:496-535` (`handleDeadSocket`/`attemptReconnect`, backoff schedule [2,4,8,15,30]s) — private + timer/network-entangled; the contract's "disconnect" failure path is covered at FrameSource-contract level and via the `notConnected` error mapper, but the full WS disconnect/reconnect cycle needs an injectable transport. Extract the backoff schedule as a pure static function first (cheap win).
  6. `Transport/VisionBridgeClient.swift:164-178` — `disconnect()` `isManualDisconnect` semantics entangled with socket teardown; unit-testable only with an injectable transport.
  7. `Configuration/CaptureConfig.swift:75-88` + `:149-165` — `ClaudeConfig.init(from:)`/`save()`/`load()` touch `TokenKeychain` (Security framework); deliberately excluded from macOS tests since P2-T1 (Keychain prompts). P5: inject a token-storage protocol.
  8. `Audio/SpeechManager.swift:211-256` — VAD/resample/downmix pipeline entangled with AVAudioEngine/AVAudioPCMBuffer; extract pure resample helpers for hardware-free testing.
  9. `Camera/CameraManager.swift` / `DAT/RayBanManager.swift` — platform-guarded (`canImport(UIKit)` / `canImport(MWDATCore) && canImport(MWDATCamera)`); adapter-level tests need an iOS test target (P3-T1 adds the third conformer).
- **R7:** all token fixtures obviously fake (`test-token-not-real`, `dummy`); no real secrets in any authored file.
- **No ledger update:** `docs/MERGE_FEATURE_INVENTORY.md` / `docs/MERGE_DEVIATIONS.md` are NOT owned paths (R12) — orchestrator updates §13/ledger. No deviations requiring the ledger this task (test-only delta; sim-build skip justified above).