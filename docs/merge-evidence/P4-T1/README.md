# Evidence — P4-T1

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, tdd_guide, benchmark_methodology]
- **Owned Paths Touched:**
  - `Sources/RollingCaptureKit/Audio/AudioSessionManager.swift` (modified, 156 → 430 lines — single-owner core + testable seam + iOS facade)
  - `Sources/R0lling/Speech/SpeechTranscriptionService.swift` (modified — direct session configuration replaced by owner requests; own save/restore state removed)
  - `Sources/R0lling/Core/SovereignOSServices.swift` (modified — BinauralFocusSynthesizer routed through owner; own save/restore state removed)
  - `Tests/RollingCaptureKitTests/AudioSessionSequenceTests.swift` (NEW — 10 sequence/invariant tests, macOS-runnable via the seam)
  - `docs/merge-evidence/P4-T1/**` (this folder: README.md, g2-tdd.log, g3-regression.log, g4-independent.log)
- **Commit Hash (local):** N/A — orchestrator commits (R1). Suggested: `git add Sources/RollingCaptureKit/Audio/AudioSessionManager.swift Sources/R0lling/Speech/SpeechTranscriptionService.swift Sources/R0lling/Core/SovereignOSServices.swift Tests/RollingCaptureKitTests/AudioSessionSequenceTests.swift docs/merge-evidence/P4-T1`

## Contract (G1)

Master plan §8 P4-T1 (lines 442-450): eliminate triple audio-session configuration.
§3 audio constraint (line 99): one owner of the AVAudioSession at any moment — only
`AudioSessionManager` calls setCategory/setActive. Contract: CaptureKit configures
category/mode/options; R0lling services REQUEST activate/deactivate through it; test
for no double setCategory. TDD: sequence tests (activate → TTS → activate → mic,
interruption begun/ended, deactivate). Accept: tests + manual matrix (manual documented
BLOCKED per DEV-3 — VM-only policy; unit-level substitution recorded in g4-independent.log §G4c).

## Triple-configuration sites found (R9 — grep + full file reads before design)

`grep -rn "AVAudioSession\|setCategory\|setActive" Sources/` (full output: g4-independent.log §G4a):

1. `Sources/RollingCaptureKit/Audio/AudioSessionManager.swift:23,28,89` (pre-refactor) —
   the ported owner: `.playAndRecord/.voiceChat/[.defaultToSpeaker,.allowBluetooth,
   .allowBluetoothA2DP]` + setActive. The intended single configurator; oracle-faithful.
2. `Sources/R0lling/Speech/SpeechTranscriptionService.swift:275-276,287-293` (pre-refactor) —
   dictation configured `.record/.measurement/[.duckOthers]` directly via
   `AVAudioSession.sharedInstance()` + its own previous-config save/restore
   (`previousAudioSession`, :35-41). **Now:** `configureAudioSession()` requests
   `AudioSessionManager.shared.activate(.dictationRecord)`; `deactivateAudioSession()`
   requests `.deactivate()`. Zero direct calls remain.
3. `Sources/R0lling/Core/SovereignOSServices.swift:575-576,587-591` (pre-refactor) —
   BinauralFocusSynthesizer configured `.playback/.default/[.mixWithOthers]` directly +
   its own previous-config save/restore (`PreviousAudioSessionConfiguration`, :445-453).
   **Now:** `configureAudioSession()` requests `.playbackMixing`; new `releaseAudioSession()`
   requests `.deactivate()` (used by stopPlayback and the startPlayback failure path).
   Zero direct calls remain.

No other Sources file calls setCategory/setActive (ModeManager.swift:54 `setActiveMode` is a
VisionMode false positive). Non-owned callers of the OWNER API — kept source-compatible, NOT
edited: `SpeechManager.swift:21,197,523`, `CaptureSessionViewModel.swift:207,379,382` (all
`#if os(iOS)` + `try?`; `configureForVoiceChat()`/`routeToBluetoothMicIfAvailable()` preserved).
`.audioInterruptionBegan` observer `CaptureSessionViewModel.swift:475` — notification posting
behavior preserved. EarconFeedbackService: no audio-session usage at all (absent from the
broad grep) — no handoff needed there.

## Seam design (macOS-testable, R3)

- `AudioSessionProfile` (public): platform-independent category/mode/options enums + the
  three app configurations (`voiceChatWithBluetooth`, `dictationRecord`, `playbackMixing`).
- `AudioSessionConfigurationSnapshot` (public): lossless raw-value capture of the system
  configuration for restore fidelity (unknown system values survive).
- `AudioSessionControlling` (internal protocol): backend seam — snapshot/apply/restore/setActive.
  Only production conformer: iOS-guarded `AVAudioSessionBackend` — the ONLY type in the
  repository calling setCategory/setActive (explicit switch mappings, no raw-value guessing).
- `AudioSessionOwner` (internal, lock-guarded, platform-independent): the sequencing logic —
  snapshot-once at first activation, apply only on profile change, activate only on idle→active
  transition, idempotent re-activation (the no-double-setCategory invariant), interruption
  resume (re-apply + re-activate once, parity with the oracle), deactivate = release + restore
  exactly once, failure rollback. Tests inject a recording fake → full sequences run on macOS.
- `AudioSessionManager` (iOS facade, public API preserved): owns the owner + real backend;
  adds `activate(_:)` request entry point, keeps `configureForVoiceChat()` (= activate +
  Bluetooth routing), `routeToBluetoothMicIfAvailable()` (unchanged oracle logic), `deactivate()`,
  interruption/route notification observers (post the same Notification.Name values).

## Gates

- **G1 Contract:** pass — this README opened IN_PROGRESS before any code edit.
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — RED: sequence tests written first; run in
  the main tree failed at compile with "cannot find type AudioSessionOwner/AudioSessionControlling/
  AudioSessionProfile/AudioSessionConfigurationSnapshot" (20 errors, EXIT=1) — genuine red for
  new API. GREEN: 10/10 sequence tests, EXIT=0. Two honest notes: (a) test 7's contract was
  refined once during the red phase (snapshot-kept-on-apply-failure semantics — fewer redundant
  calls, no stale-restore leak); (b) the GREEN run used an isolated verification copy because
  parallel-agent in-progress files block main-tree test compilation (see G3 isolation note).
- **G3 Regression:** pass (`g3-regression.log`) — FULL suite **473/473** (RollingCaptureKitTests
  88/88 = 78 baseline + 10 new; R0llingTests 385/385; 0 failures; both bundle totals captured).
  5/5 python guards exit 0 from repo root. Zero compiler warnings in owned files. iOS SDK
  typecheck of the #if os(iOS) path: exit 0 (g4-independent.log §G4f). Simulator app build
  SKIPPED with justification: no app-target/Package/Apps changes; owned Sources proven by the
  full SwiftPM suite + iOS typecheck; shared tree mid-flight with parallel agents (unattributable
  build-failure risk). ISOLATION NOTE: tests ran in a copy of committed baseline 9e3fb9e
  (read-only `git archive`) + only the four owned files (diff-verified identical) — the main
  tree's `Tests/RollingCaptureKitTests/TransportTests.swift` (P5-T1, mid-TDD) references
  `BridgeMultipartBody`, undefined anywhere in Sources (grep exit 1); not an owned path (R12).
- **G4 Independent Check:** pass with manual matrix BLOCKED (`g4-independent.log`) —
  (a) static proof: `grep -rn "setCategory\|setActive" Sources/R0lling/Speech/
  Sources/R0lling/Core/SovereignOSServices.swift` → ZERO matches (exit 1); repo-wide only the
  owner file (+ ModeManager false positive). (b) sequence-trace artifact: P4T1_TRACE=1 run —
  single-owner ordering log (snapshot → apply/activate per change → resume re-apply → release +
  restore once), full 10-test trace (37 lines) + isolated centerpiece-trace included.
  (c) manual matrix (speech during TTS / after a call / AirPods / glasses): **BLOCKED per DEV-3**
  (VM-only user policy; no hardware/calls/AirPods/glasses in VM) — never faked; unit-level
  substitution coverage documented per scenario; MockDevice/simulator audio-route injection
  noted as future alternative for P4-T3. (d) scope proof: owned paths only. (e) English
  compliance: 0 Greek chars in authored content. (f) iOS SDK typecheck bonus.
- **G5 Adversarial:** n/a — audio sequencing task; red-team scheduled in P11/P12 per task prompt.

## Commands Run

1. `grep -rn "AVAudioSession\|setCategory\|setActive" Sources/` (call-site discovery) → exit 0 — three owned sites confirmed, no other direct callers
2. `swift test --scratch-path .build-p4t1 --filter AudioSessionSequence` (MAIN tree, RED) → exit 1 — compile-time red: cannot find the 4 seam types (20 errors)
3. File ops: owner file rewrite + 3 edits SpeechTranscriptionService + 5 edits SovereignOSServices + test-7 contract refinement
4. Sanity greps: zero direct calls in owned R0lling files; zero leftover save/restore refs → exit 1 (expected)
5. `swift test --scratch-path .build-p4t1 --filter AudioSessionSequence` (MAIN tree, first GREEN attempt) → exit 1 — blocked by parallel P5-T1 TransportTests.swift (BridgeMultipartBody undefined; not owned, R12)
6. `git archive 9e3fb9e | tar -x` + overlay 4 owned files → isolated copy; `diff -q` ×4 → exit 0 (byte-identical)
7. `swift test --scratch-path .build-p4t1 --filter AudioSessionSequence` (COPY, GREEN) → exit 0 — **10/10** passed
8. `swift test --scratch-path .build-p4t1` (COPY, FULL) → exit 0 — **473/473** (88 CaptureKit + 385 R0lling, 0 failures)
9. `python3 verification/verify_all_subsystems.py` → exit 0
10. `python3 verification/verify_theme_apple_meta_compliance.py` → exit 0
11. `python3 verification/verify_assistant_chat_context.py` → exit 0
12. `python3 verification/verify_transcript_keyword_tagging.py` → exit 0
13. `python3 verification/verify_ui_source_contracts.py` → exit 0
14. `P4T1_TRACE=1 swift test ... --filter AudioSessionSequence` (COPY) → exit 0 — 37 trace lines
15. `P4T1_TRACE=1 swift test ... --filter '.../testFullSequence...'` (COPY) → exit 0 — centerpiece trace artifact
16. G4a static proof grep (owned R0lling files) → exit 1 (ZERO matches = invariant holds)
17. `xcrun -sdk iphonesimulator swiftc -typecheck -target arm64-apple-ios17.2-simulator ... AudioSessionManager.swift` → exit 0 (iOS path compiles; 1 pre-existing deprecation warning, see Notes)
18. Greek-char scan of authored content → 0 hits (fully-authored files + added lines in service files)

All swift/xcrun commands ran with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer` (DEV-1). Main `.build`, `.build-p3t1`, `.build-p5t1` never touched; scratch `.build-p4t1` used in main tree (RED) and copy-local (GREEN/G3).

## Notes / Deviations

- **Isolated verification copy (forced deviation, documented):** parallel agents' in-progress
  files (`Tests/RollingCaptureKitTests/TransportTests.swift` from P5-T1, mid-TDD) break main-tree
  test compilation independently of P4-T1; R12 forbids editing them. All test evidence therefore
  ran against baseline 9e3fb9e + only the four owned files — exactly the state the acceptance
  criteria ("463 + new") describes. Evidence of the blocker: g4-independent.log §G4a + session
  command #5 output. Once P5-T1 lands, the orchestrator may re-run the suite in the main tree.
- **Behavior changes (intentional, contract-driven):**
  1. Repeated `configureForVoiceChat()` while the voice-chat profile is active is now a no-op
     (previously re-applied setCategory/setActive every call) — this IS the eliminated redundant
     configuration; Bluetooth routing still runs on every call.
  2. Interruption resume now resumes the ACTIVE profile and is a no-op when nothing was ever
     activated (the oracle unconditionally re-configured voiceChat on resume, activating the
     session with no outstanding requester). Parity-with-requester-model improvement; P4-T3
     should validate on device.
  3. `BinauralFocusSynthesizer.stopPlayback()` now fully releases the session (deactivate +
     restore) instead of restoring only the category and leaving the session active — releases
     the shared session when no playback is requested.
  4. `SpeechTranscriptionService` activation no longer passes `.notifyOthersOnDeactivation` to
     the activate call (a no-op option on activation); notification happens on deactivation —
     matches oracle + binaural behavior.
- **Known limitation (documented, not fixed — scope):** `deactivate()` fully releases even if
  another service holds an outstanding activation (no claim stack). This matches the pre-merge
  per-service behavior (each service configured/deconfigured unconditionally); a claim stack is
  a P4-T3 candidate if device testing shows nested-activation needs.
- **Pre-existing deprecation kept for parity:** `.allowBluetooth` (iOS 8.0-deprecated, renamed
  `.allowBluetoothHFP`, semantically identical) — used by the oracle and the P2-T1 pure move;
  left unchanged (R15 parity, R12 scope). Future cleanup candidate: one-word change in the
  backend mapping (g4-independent.log §G4f).
- **Handoff items for non-owned audio call sites:** none requiring edits — SpeechManager/CaptureSessionViewModel
  use only the owner API (preserved). P4-T3 (interruptions & Bluetooth routes) should characterize:
  resume-active-profile semantics, route-change handling (unchanged oracle logic), and the
  nested-activation limitation above. P4-T2 (STT/TTS e2e) can build on the `activate(profile)`
  request entry point.
- **Session-handoff note:** an oMLX memory-guard restart aborted this run mid-flight once; state
  was verified intact on resume (git diff + evidence logs) and no work was redone.