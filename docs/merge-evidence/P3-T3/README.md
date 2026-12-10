# Evidence — P3-T3 · Telemetry & permissions

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, tdd_guide, webapp_reviewer
- **Owned Paths Touched:**
  - `Sources/RollingCaptureKit/DAT/TelemetryMapping.swift` (new — pure mapping layer: 8 mirror enums + `GlassesTelemetryDisplay`/`GlassesTelemetrySeverity` + `GlassesDeviceTelemetrySnapshot`; Foundation-only, macOS-testable)
  - `Sources/RollingCaptureKit/DAT/DATTelemetryBridge.swift` (new — iOS-guarded MWDAT→mirror conversions; empty TU on macOS)
  - `Sources/RollingCaptureKit/DAT/RayBanManager.swift` (modified — ADDITIVE: full-fidelity `@Published` mirrors, StreamError discrimination §5.2, honest `cameraPermissionStatus`, mapping-sourced thermalWarningText, `requestCameraPermission()` seam method, stop() resets; legacy Bool/String publishers preserved byte-identically for the P3-T1 seam)
  - `Sources/R0lling/UI/Capture/GlassesTelemetryPanel.swift` (new — SwiftUI telemetry panel consuming the mapping)
  - `Sources/R0lling/UI/Capture/GlassesPermissionStatusCard.swift` (new — honest permission-state card)
  - `Tests/RollingCaptureKitTests/TelemetryMappingTests.swift` (new — 23 tests)
  - `docs/merge-evidence/P3-T3/**` (this directory, incl. sim-launch screenshot)
- **Commit Hash (local):** N/A — orchestrator commits (R1: this agent made no git state changes)

## Gates
- **G1 Contract:** pass — goal/owned paths/contract per master plan §8 P3-T3 + dispatch prompt. Contract: EVERY published DAT state has a UI mapping OR an explicit hidden-with-reason entry; permission-denial paths never crash and never fake "granted". Acceptance: tests green + manual matrix (manual = BLOCKED DEV-3, substituted — see G4).
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — red: 17 test methods written first; isolated-tree compile-fail "cannot find type 'DATLinkState'/'GlassesTelemetryMapping'/… in scope", exit 1 (main-tree attempt #1 blocked by P4-T2's untracked SpeechPipelineTests.swift — not a P3-T3 file; isolated-copy pattern per dispatch). Green: 22/22 then 23/23 (after the additive `thermalWarningDisplay` helper cycle), exit 0. Two correction iterations of 3: (1) mapping-side Optional-`.none` switch trap in `thermalWarningText`; (2) test-side `throws` on the probe helper + Optional-`.none` argument binding at two call sites. Zero production-behavior regressions.
- **G3 Regression:** pass (`g3-regression.log`) — isolated-copy full suite (HEAD `f708780` + only P3-T3 files): **204/204 CaptureKit** (baseline 181 + 23 new) + **402/402 R0lling** = **606/606**, exit 0. Main-tree retry at FINAL state: **261/261 CaptureKit** (P4-T2's SpeechPipeline tests landed mid-task) + **402/402 R0lling** = **663/663**, exit 0, incl. P3-T3's 23 mapping tests (0 failures). Guards 5/5 exit 0 each, separately, twice (pre-sim + final state); `verify_ui_source_contracts.py` scanned 110 Swift files incl. the two new UI/Capture files. Sim build: main-tree attempt exit 65 — sole error in P4-T2's IN-FLIGHT `AudioSessionManager.swift:430` (zero errors in P3-T3 files) → isolated-tree build **BUILD SUCCEEDED** exit 0 (authoritative iOS artifact).
- **G4 Independent Check:** pass with one documented blocked sub-check (`g4-independent.log`) — (a) mapping-completeness probe: all 38 verified enum cases accounted for (label OR written hidden reason), per-enum counts pinned, nil-input degradation exercised — PASSED in-suite; (b) sim launch: iPhone 17 `EAE185CF-3E58-405F-BD6F-AB0AB2BDE439` booted, isolated build installed, launched (PID 35527), alive at +6s with exit status 0, ZERO crash reports, screenshot saved, sim shut down; (c) denial-path unit proof: denied fakes → honest visible denial state, never "granted", no crash (in-suite). Manual with denied permissions + connected glasses **BLOCKED per DEV-3** (VM-only; never faked) — substitutions + limits documented in the log.
- **G5 Adversarial:** n/a — red-team coverage scheduled in P11-T2/P12-T2 per the master plan (dispatch: "G5: n/a — note in README"; permission surfaces are red-team scope there).

## Commands Run
1. `swift test --scratch-path .build-p3t3 --filter TelemetryMapping` (main tree, RED attempt #1) → exit 1 — blocked by P4-T2 untracked `SpeechPipelineTests.swift` ("cannot find type 'ServerSTTTranscribing'"); NOT a P3-T3 file → isolated-copy pattern (g2-tdd.log §1)
2. `cd .iso-p3t3 && swift test --scratch-path .build-p3t3-iso --filter TelemetryMapping` (RED attempt #2) → exit 1 — compile errors ONLY for missing P3-T3 types (legitimate red; g2-tdd.log §2)
3. Same filter after `TelemetryMapping.swift` v1 → exit 1 (mapping-side Optional-`.none` trap in `thermalWarningText`; correction iteration 1 of 3)
4. Same filter after test-side fixes → exit 1 (probe helper `throws` + two Optional-`.none` argument bindings; correction iteration 2 of 3)
5. Same filter → exit 0 — **Executed 22 tests, 0 failures** (GREEN core mapping)
6. Same filter after additive `thermalWarningDisplay` test+impl → exit 0 — **Executed 23 tests, 0 failures** (GREEN full)
7. `swift test --scratch-path .build-p3t3-iso` (isolated full suite) → exit 0 — **204/204 + 402/402 = 606/606** (g3-regression.log §1)
8. Guards ×5 separately → each exit 0 (g3-regression.log §3)
9. `xcodegen generate` (main tree Apps/R0llingApp) → exit 0
10. `xcodebuild build … BUILD_DIR=${PWD}/build-sim-p3t3` (main tree) → exit 65 — sole error P4-T2 in-flight `AudioSessionManager.swift:430`; 0 errors in P3-T3 files (g3-regression.log §5)
11. `xcodegen generate` (.iso-p3t3/Apps/R0llingApp) → exit 0
12. `xcodebuild build … BUILD_DIR=${PWD}/build-sim-p3t3` (isolated) → exit 0 **BUILD SUCCEEDED** (g3-regression.log §5)
13. `xcrun simctl boot` + `bootstatus -b` (iPhone 17 EAE185CF-…) → exit 0/0
14. `xcrun simctl install` + `launch com.personal.r0lling` → exit 0/0, PID 35527
15. Alive check `simctl spawn … launchctl list` → running, status 0; crash-report scan → none; `simctl io … screenshot` → exit 0 (g4-independent.log §4(b))
16. `xcrun simctl shutdown` → exit 0
17. `swift test --scratch-path .build-p3t3` (main-tree full suite, FINAL state) → exit 0 — **261/261 + 402/402 = 663/663**; P3-T3 mapping tests 23 passed / 0 failed (g3-regression.log §2)
18. Guards ×5 separately at FINAL state → each exit 0 (g3-regression.log §4)

## Notes / Deviations

### State → mapping table (contract: EVERY published state mapped OR hidden-with-reason)
Source of truth: `docs/MERGE_DAT_1_1_0_NOTES.md` §5, cross-checked against the DAT 1.1.0
MWDATCore/MWDATCamera `.swiftinterface` (R9 — zero guessing). Labels are ENGLISH, matching the
DAT layer's existing strings (RayBanManager thermalWarning, FrameSourceStatus.label) and the
vision-bridge oracle; localized product copy is a P7-T1 wiring decision.

| DAT state (§5) | Display label | Severity | Status |
|---|---|---|---|
| LinkState.disconnected | Not connected | normal | MAPPED |
| LinkState.connecting | Connecting… | informational | MAPPED |
| LinkState.connected | Connected | normal | MAPPED |
| ChargingState.unknown | — | informational | **HIDDEN** (reason: SDK pre-report sentinel; "Not charging" covers the actionable state — rendering "Unknown" would imply an unperformed measurement) |
| ChargingState.charging | Charging | normal | MAPPED |
| ChargingState.notCharging | Not charging | normal | MAPPED |
| DonState.unknown | — | informational | **HIDDEN** (reason: SDK pre-report sentinel; seam default assumes donned — hiding avoids claiming an unreported wear state) |
| DonState.doffed | Doffed (not worn) | normal | MAPPED |
| DonState.donned | Worn | normal | MAPPED |
| HingeState.unknown | — | informational | **HIDDEN** (reason: SDK pre-report sentinel; seam Bool collapses it to open — hiding avoids claiming an unreported hinge position) |
| HingeState.closed | Hinges closed | warning | MAPPED (closed hinges block streaming → StreamError.hingesClosed; mic-disarm callback) |
| HingeState.open | Hinges open | normal | MAPPED |
| ThermalLevel.unknown | — | informational | **HIDDEN** (reason: SDK pre-report sentinel — no reading exists, so no label and no warning) |
| ThermalLevel.none | Normal temperature | normal | MAPPED |
| ThermalLevel.light | Slightly warm | informational | MAPPED (visible row; NOT a warning — conservative warning channel stays backward compatible) |
| ThermalLevel.moderate | Warm (+ warning text "Glasses warm") | warning | MAPPED |
| ThermalLevel.severe | Hot (+ warning text "Glasses hot") | warning | MAPPED |
| ThermalLevel.critical | Critically hot (+ "Glasses overheating") | critical | MAPPED |
| ThermalLevel.emergency | Emergency heat level (+ "Glasses overheating") | critical | MAPPED |
| ThermalLevel.shutdown | Thermal shutdown (+ "Glasses overheating") | critical | MAPPED |
| Compatibility.undefined | Compatibility unknown | informational | MAPPED (cases verified in swiftinterface; §5.3 lists the field without a case list) |
| Compatibility.compatible | Compatible device | normal | MAPPED |
| Compatibility.deviceUpdateRequired | Glasses app update required | warning | MAPPED (actionable; mirrors needsGlassesAppUpdate flow) |
| Compatibility.sdkUpdateRequired | DAT SDK update required | warning | MAPPED |
| StreamError.internalError | Glasses reported an internal error. Try reconnecting. | critical | MAPPED |
| StreamError.deviceNotFound | Glasses not found. Make sure they are powered on and in range. | warning | MAPPED |
| StreamError.deviceNotConnected | Glasses disconnected. Reconnect them in the Meta AI app. | warning | MAPPED |
| StreamError.timeout | The glasses did not respond in time. Try again. | warning | MAPPED |
| StreamError.videoStreamingError | Video streaming failed on the glasses. Restart the stream. | warning | MAPPED |
| StreamError.audioStreamingError | Audio streaming failed on the glasses. Restart the stream. | warning | MAPPED |
| StreamError.permissionDenied | Camera permission denied. Grant in Meta AI app. | warning | MAPPED (byte-identical to pre-P3-T3 copy) |
| StreamError.hingesClosed | Glasses hinges are closed. Open them to stream. | warning | MAPPED (§5.2 discriminated — actionable) |
| StreamError.thermalHot | Glasses are too hot to stream. Let them cool down. | critical | MAPPED (§5.2 heat warning; NOT DeviceSessionError.thermalCritical) |
| StreamError.batteryLow | Glasses battery is low. Charge them before streaming resumes. | warning | MAPPED (§5.2; NOT DeviceSessionError.batteryCritical) |
| StreamError.peakPowerLimit | Glasses hit a power limit. Streaming paused to protect the device. | critical | MAPPED (§5.2; NOT DeviceSessionError.peakPowerShutdown) |
| StreamError.photoCaptureFailed | Photo capture failed on the glasses. Try again. | warning | MAPPED |
| PermissionStatus.granted | Camera permission granted | normal | MAPPED |
| PermissionStatus.denied | Camera permission denied. Grant in Meta AI app. | warning | MAPPED (never renders as granted) |
| DeviceState.batteryLevel = nil | — | informational | **HIDDEN** (reason: Int? with no report yet; never fabricate a percent — CQ-P0-006) |
| DeviceState.batteryLevel ≤ 20 / > 20 | "<n>%" | warning / normal | MAPPED (VB precedent: ≤20 renders red/warning) |
| PermissionStatus = nil (not checked / errored) | Permission not verified | informational | MAPPED (honest, never assumed) |

**Counts: 38 enum cases → 34 MAPPED + 4 HIDDEN-with-reason** (the four `.unknown` SDK sentinels:
ChargingState/DonState/HingeState/ThermalLevel) + nil-input rules above (battery nil hidden;
other nils hidden; permission nil visible "not verified"). Pinned by the completeness probe
(`testMappingCompletenessProbeEveryStateAccountedFor`): per-enum counts 3/3/3/3/8/4/12/2 and
the hidden ⇔ label==nil ⇔ reason!=nil invariant.

### Permission-handler findings / handoffs
1. **Camera permission (owned, done):** `RayBanManager.start()` checks/requests before attaching
   the stream; P3-T3 publishes `cameraPermissionStatus` (nil = not checked, honest) and routes the
   denial copy through the mapping (byte-identical string). The denial path sets
   `connectionStatus = .error` and RETURNS cleanly — no crash, no fake grant. Additive
   `requestCameraPermission() -> DATPermissionStatus?` seam method added (nil on error = honest
   "not verified").
2. **P7-T1 handoff — adapter no-op:** `LiveMetaGlassesAdapter.requestCameraPermissionAfterUserConfirmation()`
   is a documented no-op (Glasses/** not owned by P3-T3 — R12). Wire it to
   `RayBanManager.requestCameraPermission()` (new) — the AppState-driven handoff UX
   (notes §5.1, AppState.swift:358) then reaches the real DAT permission flow.
3. **P7-T1 handoff — panel embedding:** `GlassesTelemetryPanel` / `GlassesPermissionStatusCard`
   compile into the app target but are not routed to a visible screen (AppState.swift /
   TodayView.swift not owned). Wire telemetry from `adapter.currentTelemetry()` +
   `cameraPermissionStatus` at the chosen surface.
4. **P7-T1/P6-T1 handoff — seam fidelity:** the P3-T1 `LiveGlassesTransport.telemetry` seam
   carries the Bool/String collapse (isCharging/hingesClosed/isDonned/thermalWarning).
   RayBanManager now publishes full-fidelity mirrors (`chargingState`/`hingeState`/`donState`/
   `thermalLevel`/`linkState`); extending the seam to carry them end-to-end removes the
   documented collapse (mapping Bool-conveniences + `thermalWarningDisplay` bridge it meanwhile).
5. **Finding — DAT `.microphone` permission never requested:** no R0lling code requests the DAT
   microphone permission (no DAT audio streaming wired; SpeechManager uses AVAudioSession, which
   is iOS-native and owned by P4-T2). Therefore no mic-denial crash path exists today. If DAT
   audio is wired later, reuse the same honest pattern (`permissionDisplay` mapping is ready).
6. **DeviceSessionError divergence (§5.2 warning) honored:** session errors keep generic
   `errorDescription` surfacing and are NOT conflated with the renamed StreamError cases
   (documented in DATTelemetryBridge.swift + TelemetryMapping.swift comments).

### Concurrency observations (R12 — other agents' files, no action taken)
- HEAD moved during the task: `ac848f6` (P3-T1) → `7ba1f64` (P5-T1) → `f708780` (P5-T2
  committed mid-flight; purely additive for P3-T3 paths). Isolated proofs taken against `f708780`.
- P4-T2's red phase (`SpeechPipelineTests.swift` untracked; `AudioSessionManager.swift` modified)
  broke main-tree test compilation mid-task AND the main-tree sim build (AudioSessionManager:430).
  Dispatch-sanctioned isolated-copy pattern used for both; main tree retried at final state and
  green (P4-T2's work landed mid-task). P3-T3 files were never the cause of any non-TDD red build.
- Partial main-tree `Apps/R0llingApp/build-sim-p3t3` from the failed attempt was removed to avoid
  confusion; the authoritative sim artifact is the isolated-tree build (g3-regression.log §5).

### DEV-3 blocked manual matrix + VM substitutions
See `g4-independent.log` §SUBSTITUTION MATRIX. Limits: on-screen rendering of the panel deferred
to P7-T1 (embedding not owned); hardware denial toggling + connected-glasses telemetry remain
blocked and are never faked.