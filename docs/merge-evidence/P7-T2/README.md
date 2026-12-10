# Evidence — P7-T2 · Rolling clips με πραγματικό DAT feed

- **Status:** DONE
- **Agent / Role:** sub-agent (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, tdd_guide, cv_migration
- **Owned Paths Touched:**
  - `Sources/R0lling/App/AppState.swift` (MODIFIED, +16/−0 — `teardownOutgoingFeed` seam + live-branch feed-switch wiring in `setGlassesSimulationMode`)
  - `Sources/R0lling/Buffer/RollingBufferService.swift` (MODIFIED, +21/−0 — internal `diagnosticSamples`/`BufferedSampleDiagnostic` test seam; no public API change)
  - `Tests/R0llingTests/RollingClipsLiveFeedTests.swift` (NEW, 449 lines — 13 tests, TDD red→green)
  - `docs/merge-evidence/P7-T2/**` (this directory: README, g2-tdd.log, g3-regression.log, g4-independent.log, standalone probe source)
  - `Sources/RollingCaptureKit/DAT/**`: NOT modified — the live frame path (FrameSource → LiveGlassesTransport seam) already exists from P3-T1/P2-T1; the contract needed no DAT-layer change (documented below).
- **Commit Hash (local):** N/A — orchestrator commits (R1: this agent made no git state changes). Base HEAD at task start/end: `a897442` (P8-T3).

## Gates
- **G1 Contract:** pass — evidence README opened IN_PROGRESS before any edit (G1-first per DEV-9). Contract (master plan §8 P7-T2): Frames → `RollingBufferService.appendSample` · clip → υπάρχον exporter/committer · simulation όταν δεν υπάρχει live source. Acceptance: red→green tests + full suite + guards + sim build + playable clip; physical QuickTime/Photos BLOCKED per DEV-3 (VM substitution executed).
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — RED: 13 tests written FIRST → compile-fail on the two new internal seams (`diagnosticSamples`, `teardownOutgoingFeed`; 56 error lines, exit 1 — repo-accepted compile-fail red pattern per P3-T2/P7-T1 precedent). GREEN: 13/13 after implementation + two test-side fixes (MainActor isolation on the factory test, XCTUnwrap for optional accuracy compare — my bugs, logged in g2-tdd.log). Refactor: none needed.
- **G3 Regression:** pass (`g3-regression.log`) — full suite `swift test --scratch-path .build-p7t2`: **RollingCaptureKitTests 304/304 + R0llingTests 528/528 = 832/832, exit 0** (R0lling = 498 committed baseline + 17 P8-T2 in-flight untracked PIIRedactionBypassTests — compiled clean, not a P7-T2 file + 13 mine). 5 guards each exit 0. Sim build: `xcodegen generate` exit 0 + `xcodebuild … BUILD_DIR=${PWD}/build-sim-p7t2` **BUILD SUCCEEDED** exit 0 (AppState changed → required).
- **G4 Independent Check:** pass with documented blocked sub-checks (`g4-independent.log`) — standalone executable probe (XCTest-independent, PUBLIC API only): fake LiveGlassesTransport (DAT-hardware substitution) → REAL LiveMetaGlassesAdapter → REAL RollingBufferService → triggerClip → AVFoundation verification. LIVE-FEED clip: duration 1.578–1.591s (= 5 frames × ~400ms delivery cadence — PTS-derived), frames=5, isPlayable, video track present, duration ≈ reported ±0.5s; SIMULATION fallback clip (D4): 35 frames, playable. ALL CHECKS PASS exit 0 (two runs). BLOCKED (never faked): physical QuickTime/Photos playback (DEV-3 VM-only); live DAT on simulator (no DAT hardware; MWDAT iOS-conditioned) → fake-source substitution documented.
- **G5 Adversarial:** n/a — not in P7-T2 gates (per dispatch).

## Commands Run
1. `swift test --scratch-path .build-p7t2 --filter RollingClipsLiveFeedTests` (RED) → exit 1 — compile-fail, missing seams (g2-tdd.log §RED)
2. Same filter after implementation (GREEN) → exit 0 — **13/13**
3. `swift test --scratch-path .build-p7t2` (full suite, final tree) → exit 0 — 304 + 528 = 832/832
4. `python3 verification/verify_{all_subsystems,assistant_chat_context,theme_apple_meta_compliance,transcript_keyword_tagging,ui_source_contracts}.py` → each exit 0
5. `xcodegen generate` (Apps/R0llingApp) → exit 0; `xcodebuild build -scheme R0llingApp -destination 'generic/platform=iOS Simulator' BUILD_DIR=${PWD}/build-sim-p7t2 CODE_SIGNING_ALLOWED=NO` → **BUILD SUCCEEDED** exit 0
6. `xcrun swiftc … p7t2-clip-playability-probe.swift libR0lling.a libRollingCaptureKit.a` → exit 0 (one correction: synchronous `track.mediaType`)
7. `/tmp/p7t2-clip-probe` → exit 0 — ALL CHECKS PASS (×2 runs, consistent)
8. `git status --short` scope proof → only owned paths modified/added (R12); diff purely additive (+37/−0 production)

## Live-feed wiring design (AppState ↔ buffer ↔ coordinator invariant)
- **Existing path (P3-T1/P7-T1, unchanged):** `GlassesAdapterFactory` selects simulation vs live; `AppState.activeGlassesAdapter` routes every glasses op. Live frames flow RayBanManager (`frameCount`/`latestFrame`, JPEG — no per-frame PTS from the DAT SDK) → `LiveMetaGlassesAdapter` latest-frame-wins ingestion (250ms poll, monotonic `capturedFrameCount`) → `BufferedSample(timestampSeconds: arrival-derived elapsed, isKeyframe: true)` → `RollingBufferService.appendSample` (PTS trimming, generation tagging, late-packet drop). Clip export consumes the same buffer via the existing exporter/committer — untouched.
- **P7-T2 addition (the gap found):** `setGlassesSimulationMode(false)` swapped in the live adapter WITHOUT stopping an outgoing simulation stream — its ingestion loop would keep appending synthetic samples tagged with the NEW generation into the live session (two feeds, one buffer). Fix: `AppState.teardownOutgoingFeed(_:)` (adapter-level analogue of CaptureSourceCoordinator's safe-teardown/no-double-start invariant, P3-T2) is now invoked on the outgoing adapter before the live feed takes over, plus honest post-switch state reset (`isStreaming = false`, `glassesState = .disconnected` — the live adapter starts disconnected). The switch-back-to-simulation branch already tore down the live adapter (unchanged).
- **No double-start:** adapter state machines already no-op `startStreaming()` when `.streaming` (pinned in-suite test 10 for both adapters); `toggleLiveStream()` needs no extra guard (redundant — Karpathy simplicity). The teardown seam is the single switch-path owner.
- **DAT/** untouched:** the contract's frame path already existed (FrameSource protocol + RayBanManager conformance + LiveGlassesTransport seam). No PTS surface was added to FrameSource: the DAT SDK delivers JPEG frames without per-frame PTS; arrival-derived timestamps are the honest real-timebase (speculative API rejected — Karpathy #2).

## Simulation-fallback preservation proof (R8/D4)
- `MetaGlassesAdapter` simulation loop: **zero source changes** (git diff proves it). In-suite test 8 pins the unchanged synthetic pattern (t=0.0 keyframe, 15000×0x00 fill; 512-byte 0xAA audio every 3rd frame). Test 9 pins factory fallback on non-DAT builds (live request → simulation adapter whose feed appends synthetic frames). G4 probe scenario B produces a playable clip from the simulation feed. All pre-existing clip tests (RollingBufferTests, MetaGlassesComplianceTests, HighlightReel*, ClipWatermark*) stay green in the 832/832 run.

## Notes / Deviations
- No MERGE_DEVIATIONS row needed: no non-owned file touched, no scope change. The two new internal seams (buffer diagnostic snapshot; AppState teardown helper) are test-driven additions inside owned paths, following the existing internal-`targetWindowSeconds` pattern and DEV-7/DEV-11 mechanical-necessity precedent.
- P8-T2 in-flight untracked `PIIRedactionBypassTests.swift` (17 tests) compiled clean during this task — the anticipated transient break did not occur; no isolated-copy pattern needed. Suite total therefore includes those 17 (attributed above).
- DEV-1: all swift/xcodebuild commands with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer`. DEV-3: VM-only; blocked manual checks documented, never faked.
- R7: probe/test fixtures synthetic only (0xBB/0x00/0xAA fills); no secrets in any output.
- No ledger/feature-inventory update: orchestrator-owned (R5/R12).
