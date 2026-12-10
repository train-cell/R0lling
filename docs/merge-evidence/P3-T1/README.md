# Evidence — P3-T1 · LiveMetaGlassesAdapter

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, tdd_guide, webapp_reviewer
- **Owned Paths Touched:**
  - `Sources/R0lling/Glasses/LiveMetaGlassesAdapter.swift` (new — seam protocol + telemetry snapshot + RayBanManager conformance + adapter actor)
  - `Sources/R0lling/Glasses/GlassesAdapterFactory.swift` (new — selection factory)
  - `Sources/RollingCaptureKit/DAT/LiveGlassesAvailability.swift` (new — DAT availability/registration probe, MWDAT types never cross the boundary)
  - `Sources/RollingCaptureKit/DAT/RayBanManager.swift` (modified — ADDITIVE only: new `deviceName` published property, set on device discovery, reset in stop(); `glassesName` keeps its vision-bridge status-line semantics)
  - `Tests/R0llingTests/MetaGlassesLiveAdapterTests.swift` (new — 17 tests)
  - `docs/merge-evidence/P3-T1/**` (this directory)
- **Commit Hash (local):** N/A — orchestrator commits (R1: this agent made no git state changes)

## Gates
- **G1 Contract:** pass — goal/owned paths/contract per master plan §8 P3-T1 + dispatch prompt; acceptance: tests green + device pass or BLOCKED.
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — red: 17 tests written first, compile-fail "cannot find type 'LiveGlassesTransport'/'LiveGlassesTelemetry'/'LiveMetaGlassesAdapter'/'GlassesAdapterFactory' in scope", exit 1; green: `swift test --filter MetaGlassesLiveAdapterTests` → Executed 17 tests, 0 failures.
- **G3 Regression:** pass (`g3-regression.log`) — final full suite 550/550 (148 CaptureKit + 402 R0lling incl. my 17), exit 0; guards 5/5 exit 0 (mid-task + final state); sim build BUILD SUCCEEDED after one correction iteration; scratch-clone proof 490/490. Mid-task full-suite attempt #1 showed only P5-T1 in-flight red-phase failures (their owned path) — R0lling bundle was 402/402 green in that same run.
- **G4 Independent Check:** pass with one documented blocked sub-check (`g4-independent.log`) — (a) standalone executable probe (XCTest-independent), (b) simulator launch check, (c) device-with-real-glasses BLOCKED per DEV-3 (VM-only policy; never faked).
- **G5 Adversarial:** n/a — adapter wiring task; red-team coverage is scheduled in P11-T2 per the dispatch prompt.

## Commands Run
1. `swift build --target R0llingTests --scratch-path .build-p3t1` (RED capture) → exit 1 (missing P3-T1 types — expected red; see g2-tdd.log)
2. `swift build --target R0lling --scratch-path .build-p3t1` → exit 0 (implementation compiles; two correction iterations: private-static default arg → literal, `await` right of `!=` → local binding)
3. `swift test --filter MetaGlassesLiveAdapterTests --scratch-path .build-p3t1` → exit 0, Executed 17 tests, 0 failures (GREEN)
4. `swift test --scratch-path .build-p3t1` (full suite, first attempt) → exit 1 — ALL failures confined to P5-T1's in-flight `Tests/RollingCaptureKitTests/TransportTests.swift` (their red phase); R0lling bundle Executed 402 tests (385 baseline + 17 new), 0 failures, MetaGlassesComplianceTests green
5. `python3 verification/verify_all_subsystems.py` → exit 0
6. `python3 verification/verify_assistant_chat_context.py` → exit 0
7. `python3 verification/verify_theme_apple_meta_compliance.py` → exit 0
8. `python3 verification/verify_transcript_keyword_tagging.py` → exit 0
9. `python3 verification/verify_ui_source_contracts.py` → exit 0 (scans UI files, not Glasses — unaffected by this task)
10. `xcodegen generate` (Apps/R0llingApp) → exit 0; `xcodebuild build ... -destination "generic/platform=iOS Simulator" BUILD_DIR=${PWD}/build-sim-p3t1` → attempt #1 exit 65 (MY bug: @MainActor RayBanManager init called from nonisolated factory — invisible on macOS `#if`, caught by the iOS gate); fixed with `@MainActor makeAdapter` (1 correction iteration of 3) → attempt #2 **BUILD SUCCEEDED**, exit 0
11. Scratch-clone verification (HEAD d997da4 + only my 5 files, isolated `.build-scratch`): `swift test` → exit 0 — RollingCaptureKitTests 88/88 + R0llingTests 402/402 = **490/490** (diff self-containment proof, g3-regression.log §2)
12. `swift test --scratch-path .build-p3t1` (FULL suite, final state): → exit 0 — RollingCaptureKitTests **148/148** + R0llingTests **402/402** = **550/550**, both bundles passed; MetaGlassesComplianceTests passed; MetaGlassesLiveAdapterTests 17/17 (g3-regression.log §3)
13. Guards re-run at final state: all 5 `python3 verification/verify_*.py` → exit 0 each (g3-regression.log §4)
14. Simulator launch check (iPhone 17 EAE185CF-3E58-405F-BD6F-AB0AB2BDE439): boot → install build-sim-p3t1 .app → launch com.personal.r0lling (PID 23720) → alive after 6s (launchctl status 0, UIKitApplication running) → no crash logs → shutdown (g4-independent.log G4b)
15. G4(a) standalone probe: `xcrun swiftc` compile (exit 0, 1 probe-side correction) + run → **ALL PASS 12/12**, exit 0 (g4-independent.log G4a)

## Notes / Deviations

### Adapter design (contract: conforms to MetaGlassesAdapterProtocol; simulation untouched; selection via factory)
- **`LiveMetaGlassesAdapter`** — `actor` conforming to the existing `MetaGlassesAdapterProtocol` (same isolation pattern as the simulation adapter). State machine: `.disconnected → .connecting → (.connected | .error)`, `.streaming` with real frame-count-delta FPS (never synthetic), A06 generation-invalidated handshakes, A07 background/lock pause with honest `GlassesLifecycleOutcome`. Error taxonomy: domain `R0lling.Glasses`, codes 4101 (settle failure) / 4102 (timeout) / 4103 (not connected) / 4104 (no frame) — no collision with the existing 4001–4015 range.
- **Fake-source seam** — `LiveGlassesTransport` (new, `@MainActor`, extends RollingCaptureKit `FrameSource`) adds `deviceDisplayName` / `batteryPercent` / `telemetry` / `capturedFrameCount`. The adapter actor hops to the MainActor for every seam call (the FrameSource contract is MainActor-isolated; RayBanManager is a MainActor ObservableObject). All 17 tests run on macOS with a fake transport — no DAT SDK needed. `RayBanManager` conforms via a `#if canImport(MWDATCore) && canImport(MWDATCamera)`-guarded extension (additive mapping only).
- **Telemetry mapping** — `LiveGlassesTelemetry` + `GlassesLinkStateSnapshot` reference the DAT 1.1.0 DeviceState surface documented in `docs/MERGE_DAT_1_1_0_NOTES.md` §5.3 (LinkState / ChargingState / DonState / HingeState / ThermalLevel). MWDATCore types never cross the CaptureKit boundary (plan §4). Full user-facing telemetry UI + StreamError discrimination = P3-T3.
- **Selection factory** — `GlassesAdapterFactory.makeAdapter(simulationModeRequested:bufferService:initialBufferTargetSeconds:)` (`@MainActor` — the real RayBanManager init is MainActor-isolated). Selection: simulation requested OR DAT not linked → the untouched `MetaGlassesAdapter` (D4 default fallback); live requested AND DAT linked → `LiveMetaGlassesAdapter(frameSource: RayBanManager())`. Registration state is surfaced via `GlassesAdapterFactory.registrationState` / `isLiveGlassesAvailable` but does NOT gate selection: per the §4.3 reference pattern both `.available` and `.unavailable` start the registration flow, and the transport runs that flow inside connect — gating on registration would strand users in simulation and diverge from the proven bridge behavior.
- **Honest no-ops (documented, tested)** — `toggleSimulationMode` (mode selection is the factory's job) and `requestCameraPermissionAfterUserConfirmation` (the DAT transport requests camera permission inside its own start() flow — RayBanManager pattern; the FrameSource seam has no separate hook). `isSimulationMode` is always false on the live adapter. Sensor feed sink is stored but emits nothing (DAT sensor callbacks unwired — P3-T3/P3-T4); no synthetic samples on the live path.
- **`capturePhoto`** returns the latest real glasses JPEG frame (`consumeFrame()`); high-res snap (`captureHighResPhoto`) is P3-T2 scope. Photo errors surface the transport's error text (F-KN-3 note: DAT 1.1.0 capturePhoto timeout is 10s — ordering handled by the transport, not the adapter).

### P7-T1 handoff items (AppState.swift is NOT owned by P3-T1 — no AppState changes made)
1. `AppState.glassesAdapter` is the CONCRETE type `MetaGlassesAdapter` (AppState.swift:11). Wiring live selection requires changing the property to `any MetaGlassesAdapterProtocol` (or adding a live variant) and constructing via `GlassesAdapterFactory.makeAdapter(simulationModeRequested: isSimulationMode, ...)`.
2. `AppState.setGlassesSimulationMode` (AppState.swift:314) toggles the adapter directly and shows "live DAT bridge δεν είναι διαθέσιμο" when the flag doesn't flip. With factory-based selection, a mode toggle must RE-SELECT the adapter (recreate via the factory), not call `toggleSimulationMode` on the live adapter (documented no-op). The current toast would misfire for the live path.
3. `requestCameraPermissionAfterUserConfirmation` no-op semantics: if P3-T3 introduces a real permission handoff hook, AppState's `cameraPermissionConfirmed` flow (AppState.swift:344-369) should route through it.
4. `MetaGlassesAdapter.normalizedBufferTarget` (internal static) is reused by the live adapter for buffer-window normalization — keep it accessible if refactored.

### Refactor step evaluation (plan §8 P3-T1 TDD: "Refactor: κοινό state machine")
Evaluated and deliberately NOT done: extracting a shared state machine between the simulation
and live adapters would require modifying `MetaGlassesAdapter` (D4: it MUST remain untouched as
the fallback) — the duplication is therefore accepted for now. If a future task owns both
adapters, the shared pieces are: generation-invalidated handshake, settle/poll loop, A07
lifecycle decision flow (already factored into the pure `GlassesLifecyclePolicy`), and buffer
window normalization (already shared via `MetaGlassesAdapter.normalizedBufferTarget`).

### Language policy
All docs/evidence/comments authored by this task are in English (user instruction). User-facing error strings: verbatim mirrors of existing app strings kept in Greek where the condition matches an existing simulation-adapter error (UI consistency); newly authored messages are English. Existing Greek source comments untouched.

### Concurrency notes (parallel agents, R5)
- P4-T1 committed mid-task (`d997da4`); P5-T1 remained in-flight with a transiently non-compiling `Sources/RollingCaptureKit/Transport/VisionBridgeTransport.swift` (argument-label errors at :93/:101 — their owned path, never touched). The first full-suite attempt (command 4) therefore shows P5-T1 red-phase failures; the R0lling bundle (my scope + compliance) was 402/402 green in that same run.
- To prove my diff is self-contained, a scratch clone at HEAD `d997da4` + ONLY my 5 files was verified in an isolated scratch path (command 11) — results in g3-regression.log.
- Own scratch/build dirs only: `.build-p3t1`, `Apps/R0llingApp/build-sim-p3t1` (never `.build`, `.build-p4t1`, `.build-p5t1`).

### DEV-3 blocked device check
Device-with-real-glasses verification is BLOCKED per DEV-3 (user policy: VM-only testing; no Ray-Ban hardware available). Recorded as blocked, never faked. MockDevice MCP (DAT 1.1.0) is noted as the future VM-only alternative for P10.

### Compiler warnings
The new seam produces StrictConcurrency upcoming-feature WARNINGS in Swift 5 language mode (non-Sendable `any LiveGlassesTransport` MainActor existential crossing actor boundaries — "error in the Swift 6 language mode"). The package is deliberately in v5 mode (Package.swift: `swiftLanguageModes: [.v5]`); warnings are honest migration signals, confined to the new files, and do not fail any gate. Declaring the seam `Sendable` was evaluated and rejected: it moves the same class of warning into ConformanceIsolation diagnostics at every conformer (probe-verified) without removing the FrameSourceStatus-exit warning.