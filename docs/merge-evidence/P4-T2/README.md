# Evidence — P4-T2

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, tdd_guide, benchmark_methodology]
- **Owned Paths Touched:**
  - `Sources/RollingCaptureKit/Audio/AudioSessionManager.swift` (modified — DEV-8 owner fixes F-P4T3-1/2/3)
  - `Sources/RollingCaptureKit/Audio/SpeechPipeline.swift` (NEW — pipeline core: language detection, server-STT seam + classifier + HTTP client, TTS seams + pipeline, VAD clip processor, production conformers)
  - `Sources/RollingCaptureKit/Audio/SpeechManager.swift` (modified — pipeline wiring: VAD extraction consumption, server-STT→Apple-fallback branch, playRemoteAudio via TTSPipeline, AudioDataPlayer failure-aware playback, configureServerSTT seam, "auto" STT locale resolution)
  - `Tests/RollingCaptureKitTests/SpeechPipelineTests.swift` (NEW — 25 tests, TDD red→green)
  - `Tests/RollingCaptureKitTests/AudioSessionTests.swift` (NARROW amendment per DEV-8 — repro tests 7/11/12/16 updated to pin CORRECT post-fix behavior; no other assertion weakened)
  - `docs/merge-evidence/P4-T2/**` (this directory)
- **Commit Hash (local):** N/A — orchestrator commits (R1)

## Gates
- **G1 Contract:** pass — master plan §8 P4-T2: server STT → Apple fallback → TTS (Chatterbox/iOS); language el-GR/en-US auto; bridge down → Apple fallback; TTS failure → text only. All legs implemented + tested (below).
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — Part A: 4 repro tests updated FIRST to pin corrected behavior → RED (compile-fail: `handleMediaServicesReset` missing) → owner fixes → GREEN 26/26. Part B: SpeechPipelineTests written FIRST → RED (compile-fail: 8 missing types) → implementation → GREEN 25/25; one real bug caught test-first (resolveSTTLocale lowercasing explicit locale IDs).
- **G3 Regression:** pass (`g3-regression.log`) — main tree final state `swift test --scratch-path .build-p4t2`: RollingCaptureKitTests 261/261 + R0llingTests 402/402 = **663/663, 0 failures** (both bundles). Isolated copy (git archive HEAD + P4-T2 files): 608/608 = HEAD baseline 583 + 25 new. 5 python guards each exit 0. Sim build skipped — justification in g3 log (library-only; iOS-only facade typechecked vs iphonesimulator SDK with zero Audio/** errors; RAM-capped host + parallel agents).
- **G4 Independent Check:** pass (`g4-independent.log`) — manual matrix BLOCKED per DEV-3 (VM-only; documented, never faked). VM substitutions executed: (a) black-box vs repo bridge on disposable :18800 + dummy token (:18799 occupied by a parallel agent's live instances — left untouched, R5; R14 :18790 never contacted): auth 401/401/400 battery, REAL Cohere STT transcription of generated 16kHz PCM WAV (en-US→"en" normalization, el-GR→"el" normalization, auto→empty-transcript shape), and the PRODUCTION client (HTTPBridgeSTTClient + ServerSTTPipeline) black-boxed end-to-end incl. bridge-down transportFailed → fallbackRequired; (b) fallback-sequence trace through fake seams: STT down/empty/timeout → Apple-fallback activation ordering + TTS bridge→device→text-only ordering + empty-audio-never-played; (c) owner-fix verification: 4 updated repro tests + full AudioSession suites green, zombie/stale-claim states gone.
- **G5 Adversarial:** n/a — red-team P11/P12 (per task prompt).

## Commands Run
1. `swift test --scratch-path .build-p4t2 --filter AudioSessionTests` (RED, Part A) → exit 1 (compile-fail: missing `handleMediaServicesReset`)
2. `swift test --scratch-path .build-p4t2 --filter "AudioSession"` (GREEN, Part A) → exit 0 (26/26)
3. `xcrun -sdk iphonesimulator swiftc -typecheck ... AudioSessionManager.swift` (iOS facade; superseded run — see correction note) → exit 0*
4. `swift test --scratch-path .build-p4t2 --filter SpeechPipelineTests` (RED, Part B) → exit 1 (compile-fail: 8 missing pipeline types)
5. `swift test --scratch-path .build-iso --filter SpeechPipelineTests` (ISO, GREEN) → exit 0 (25/25; after resolveSTTLocale case fix)
6. `swift test --scratch-path .build-iso` (ISO full suite) → exit 0 (608/608: 206 + 402)
7. `python3 verification/verify_all_subsystems.py` → exit 0
8. `python3 verification/verify_theme_apple_meta_compliance.py` → exit 0
9. `python3 verification/verify_assistant_chat_context.py` → exit 0
10. `python3 verification/verify_transcript_keyword_tagging.py` → exit 0
11. `python3 verification/verify_ui_source_contracts.py` → exit 0
12. `swift build --scratch-path .build-p4t2` (main tree, after P3-T2 fix landed) → exit 0
13. `swift test --scratch-path .build-p4t2` (main tree, mid-task) → exit 0 (663/663: 261 + 402)
14. `xcrun -sdk iphonesimulator swiftc -typecheck ... Audio/*.swift Transport/*.swift Models/*.swift Configuration/*.swift` → exit 1 with ZERO Audio/** errors (remaining: untracked parallel P5-T3 VisionBridgePairing.swift in-flight)
15. `swift test --scratch-path .build-p4t2 --filter "<4 updated repro tests>"` → exit 0 (4/4)
16. `swift test --scratch-path .build-p4t2 --filter "AudioSessionTests|SpeechPipelineTests"` → exit 0 (41/41, post notification-name fix)
17. `swift test --scratch-path .build-p4t2` (main tree, FINAL state — post notification-name fix) → exit 0 (663/663: 261 + 402, 0 failed cases)
18. `swift test --scratch-path .build-iso` (ISO, FINAL state) → exit 0 (608/608: 206 + 402)
19. `curl` battery vs bridge :18800 /transcribe (401/401/400/200×3) → see g4 log
20. `p4t2_client_probe` (production client vs live bridge ×3 scenarios) → see g4 log
21. `p4t2_fallback_trace` (fake-seam ordering trace) → see g4 log

\* shell artifact — the pipeline measured `head`; superseded by command 14's proper capture (correction note in g2-tdd.log).

## Notes / Deviations
- **DEV-8 fix mapping (F-P4T3-x → change → repro test now pinning correct behavior):**
  - **F-P4T3-1** (media-services reset not handled → stale claim): facade now observes `AVAudioSession.mediaServicesWereResetNotification` and calls the new owner-core seam `handleMediaServicesReset()` (clears activeProfile/restoreSnapshot/isInterrupted/claimIsStale; NO backend calls — the system already tore everything down). Repro tests: `testMediaServicesResetObserverRegistered_pinnedF1Fixed` (source pin) + `testMediaServicesResetClearsStaleClaim_pinnedF1Fixed` (runtime: reset → claim cleared → same-profile re-activation is a FULL fresh start, system active again).
  - **F-P4T3-2** (activate-during-interruption cleared pending resume → configured-but-inactive): `activate()` no longer clears `isInterrupted`; the pending resume survives and `ended(shouldResume: true)` re-applies + re-activates the NEW profile. Repro test: `testActivationDuringInterruptionPreservesPendingResume_pinnedF2Fixed` (session ends ACTIVE with the new profile).
  - **F-P4T3-3** (ended(shouldResume:false) kept activeProfile → same-profile re-activate no-op; ended notification resume-only): non-resumed end now NEUTRALIZES the claim via a transient `claimIsStale` flag (activeProfile kept for restore fidelity — required by P4-T1's `testInterruptionEndedWithoutShouldResumeDoesNotReapply`, which pins that a later resume cycle still works); `activate()` treats a neutralized claim as idle (full re-apply + re-activate); facade posts `.audioInterruptionEnded` for BOTH outcomes. Repro test: `testReactivationAfterNonResumedInterruptionRecovers_pinnedF3Fixed` (re-activation recovers fully; neutralization transient).
- **Part B pipeline design:**
  - Seams (all macOS-testable with injected fakes): `ServerSTTTranscribing` (server STT), `BridgeAudioFetching`/`DeviceSpeechSpeaking`/`WAVPlaying`/`TTSAudioProviding` (TTS legs; device/player seams @MainActor — production conformers wrap MainActor-only runtime objects), injectable `dataTask` closures on the HTTP clients.
  - Fallback ordering: STT — `ServerSTTPipeline.classify` maps success→`.transcript`, empty/throw/timeout/unconfigured→`.fallbackRequired(reason)`; SpeechManager maps fallback→`startAppleOnDeviceSTT()` (source-pinned). TTS — `TTSPipeline`: bridge audio fetch+play → device voice (language auto) → `.textOnly`; empty payloads never played; cancellation stays silent (barge-in).
  - Language auto: `SpeechLanguageDetector` — Greek scalar blocks (0x0370-0x03FF, 0x1F00-0x1FFF; same ranges as the pre-P4-T2 TTS picker) → el-GR else en-US; `resolveSTTLocale` handles "auto" (case-preserving for explicit locales); server language field passes through (server normalizes el-GR→el, verified live).
  - Server contract (read from source, R9): `POST /transcribe` multipart (`language` + `audio`/`file` parts) → `{ok, engine, text, language, ms}`; TTS has NO standalone endpoint — Chatterbox runs in the turn flow (`reply.audio_url`), so the client-side Chatterbox path is URL-fetch+play (parity with pre-P4-T2 playRemoteAudio); `TTSAudioProviding` seam kept for a future direct endpoint.
  - Multipart bytes reuse the P5-T1-pinned `BridgeMultipartBody.audioBody` builder (Transport/** read-only) — proven byte-compatible by the live black-box (command 20).
- **VAD wiring result (P5-T1 handoff item 8):** the tap-closure VAD/resample state machine is extracted VERBATIM into `VADClipProcessor` (SpeechPipeline.swift) and consumed by SpeechManager's tap + finalize; 6 dedicated tests pin pre-roll flush (4000-sample cap), min-clip discard (6400) with mic-alive reset, max-clip hitMax (400000), inclusive RMS threshold boundary, inactive no-op, and the end-to-end format pin: VAD-processed samples → WAVEncoder → fmt chunk {audioFormat=1 (pcm_s16le), channels=1, sampleRate=16000, bits=16} — exactly the server `_to_wav16k` passthrough fields. The chain VAD → 16kHz PCM → WAV → transport upload is now consumed and testable; live proof: the generated 16kHz WAV (same encoder format) transcribed correctly through the real server.
- **Behavior deviations (intentional, documented):** (1) player failure in the TTS reply path now falls back to device voice / text-only instead of silently completing (contract: TTS failure → text only, never fake audio); (2) `AudioDataPlayer.playWithFeedback` + stop() resume-with-cancellation — barge-in never orphans the pipeline waiter; (3) `speakWithApple` now shares `AppleDeviceSpeaker` (DRY; trims text, empty → no speech).
- **Production activation point:** `SpeechManager.configureServerSTT(client:timeout:)` — the app layer (P6-T1/UI integration, Session/** not owned here) injects `HTTPBridgeSTTClient` to activate the server-STT→Apple-fallback path; default (nil client) preserves the legacy turn flow (`onAudioUtterance` → ViewModel `/upload`) byte-for-byte. Handoff item for P6-T1: inject the client + consume `.textOnly` outcomes if a text-only UI signal is wanted.
- **Isolated-copy pattern used** (documented per task): parallel P3-T2's untracked in-flight `DAT/TelemetryMapping.swift` transiently broke main-tree compilation mid-task; development continued in `git archive HEAD` + P4-T2 files (temp dir), main tree retried at final state — green (commands 17-18).
- **Suite-count note:** task prompt baseline "550/550" is stale — HEAD (7ba1f64) already contains parallel agents' committed suites (CameraSourceSwitchingTests, ConfigMigrationTests per `git ls-tree HEAD`); HEAD baseline measured here = 583, P4-T2 delta = +25 (SpeechPipelineTests). Main tree at final state = 663 (includes parallel agents' newer committed/WIP suites, all green).
- **Port deviation:** G4(a) used :18800/:18801 instead of :18799/:18798 — the latter were occupied by a parallel agent's live probe instances at task time (left untouched, R5); R14 intent (disposable instance, dummy token, never :18790) fully honored.
- **R7:** dummy tokens only (`p4t2-dummy-token-not-real`, `definitely-wrong-token`); no secrets in any artifact.
- **No ledger update:** `docs/MERGE_FEATURE_INVENTORY.md` / `MERGE_DEVIATIONS.md` are NOT owned paths (R12) — orchestrator updates.