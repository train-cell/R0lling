# Evidence — P6-T2 · Settings consolidation

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, uiux, better-interface, a11y, webapp_reviewer
- **Owned Paths Touched:**
  - `Sources/R0lling/UI/SettingsView.swift` (MODIFIED, +269/-10 → 726 lines — consolidated capture settings: TLS toggle, model picker, frame interval/quality sliders, pause threshold, STT/TTS controls, mode visibility toggles; extended save path + `.task` load; new internal `CaptureSettingsForm` seam)
  - `Tests/R0llingTests/CaptureSettingsIntegrationTests.swift` (NEW, 325 lines — 17 tests, TDD red→green)
  - `docs/merge-evidence/P6-T2/**` (this directory: README, g2-tdd.log, g3-regression.log, g4-independent.log, 3 screenshots)
- **Commit Hash (local):** N/A — orchestrator commits (R1: this agent made no git state changes)

## Gates
- **G1 Contract:** pass — evidence opened IN_PROGRESS before any edit (stub created at task start; note: the dispatch said a stub existed but `docs/merge-evidence/P6-T2/` did not — created G1-first per DEV-9 correction). Goal/owned paths/contract per master plan §8 P6-T2 + dispatch prompt. Acceptance: tests green + checklist parity (zero lost settings vs VB SettingsView oracle).
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — RED: 17 tests written FIRST → compile-fail "cannot find 'CaptureSettingsForm' in scope" (43 error lines), exit 1 (legitimate red per P6-T1 precedent). GREEN: 17/17 first production run, exit 0. No refactor needed beyond the documented seam.
- **G3 Regression:** pass (`g3-regression.log`) — full suite `swift test --scratch-path .build-p6t2`: **RollingCaptureKitTests 282/282 + R0llingTests 457/457 = 739/739, exit 0** (baseline 722 + 17 new). 5 guards each exit 0 first try (incl. `verify_ui_source_contracts.py` scanning SettingsView — pinned strings intact, 113 Swift files). Sim build: `xcodegen generate` exit 0 + `xcodebuild … BUILD_DIR=${PWD}/build-sim-p6t2` **BUILD SUCCEEDED** exit 0 (attempt #1 exit 65 = my unquoted `-destination 'generic/platform=iOS Simulator'` shell-quoting bug, not a code failure; fixed immediately).
- **G4 Independent Check:** pass with documented blocked sub-checks (`g4-independent.log` + 3 screenshots) — (a) pinned iPhone 17 `EAE185CF-3E58-405F-BD6F-AB0AB2BDE439` boot/install/launch-into-Settings → alive, screenshot renders; (b) crash scan: 1 report = P6-T1's known pre-gate Wearables incident (identical header/slice_uuid, timestamp 03:31 < my first launch ~04:07), zero new post-gate reports; (c) WIDE (iPhone 18 Pro Max) + NARROW (iPhone 17e) settings screenshots — layouts adapt, no clipping; (d) control-presence source-grep table (15 markers) as substitution for blocked headless scroll-through; (e) source-contract guard green. BLOCKED (never faked): interactive scroll/tap-through (no simctl input injection, no a11y permission — P6-T1 precedent), live bridge runtime, physical device (DEV-3).
- **G5 Adversarial:** n/a — not in P6-T2 gates (per dispatch).

## Commands Run
1. `swift test --scratch-path .build-p6t2 --filter CaptureSettingsIntegrationTests` (RED) → exit 1 — "cannot find 'CaptureSettingsForm' in scope" (legitimate red)
2. Same filter after implementation (GREEN) → exit 0 — **17/17** first production run
3. `swift test --scratch-path .build-p6t2` (full suite) → exit 0 — **282 + 457 = 739/739**
4. Guards ×5 separately → each exit 0 (verify_all_subsystems, verify_theme_apple_meta_compliance, verify_assistant_chat_context, verify_transcript_keyword_tagging, verify_ui_source_contracts)
5. `xcodegen generate` (Apps/R0llingApp) → exit 0
6. `xcodebuild build -scheme R0llingApp -destination 'generic/platform=iOS Simulator' BUILD_DIR=${PWD}/build-sim-p6t2 CODE_SIGNING_ALLOWED=NO` → attempt #1 exit 65 (shell-quoting bug) → attempt #2 **BUILD SUCCEEDED** exit 0
7. `xcrun simctl boot/bootstatus/install/spawn launchctl setenv/launch/io screenshot` ×3 devices (iPhone 17 pinned + WIDE 18 Pro Max + NARROW 17e) → exits 0; alive checks (launchctl list count 1 each)
8. Crash-report scan (`~/Library/Logs/DiagnosticReports`) → 1 pre-existing P6-T1 report (verified identical header/slice_uuid), 0 new
9. `git status --short` scope proof → only owned paths modified/added (R12)

## Notes / Deviations

### Persistence-pattern decision (option (a), no Configuration/** edits)
All new settings persist through the EXISTING unified store `CaptureConfigStore` (P5-T2):
`ClaudeConfig` already carried every contract field (`useHTTPS`, `modelProfile`,
`videoFrameInterval`, `videoJPEGQuality`, `speechPauseThreshold`, `useLocalServerSTT`,
`sttLocale`, `ttsMode`) and `CaptureSessionViewModel` already consumes them — so the
Configuration seam needed NO changes (it is not owned by this task anyway). The single
"Αποθήκευση Ρυθμίσεων Capture" button now validates + saves gateway host/port/TLS/token
AND model/frames/voice fields in ONE strict `store.save(_:)` (gateway rejection stays
with the store; form ranges/enums via the new internal `CaptureSettingsForm` seam).
Mode visibility persists through ModeManager's existing UserDefaults keys (existing
CaptureKit seam; no new persistence introduced). Token remains Keychain-only via the
store's secrets seam (R7; SecureField never pre-filled; settings-bytes leak test pins it).

### Settings checklist parity (G4 oracle comparison — `~/vision-bridge/ios/ClaudeVision/Views/SettingsView.swift`, read-only R10)
Oracle catalog: 8 sections, 12 config controls + deferred UI/actions. **Zero lost settings:**

| # | VB oracle setting/control | Merged status NOW | Attribution if deferred |
|---|---------------------------|-------------------|-------------------------|
| 1 | Gateway Host (TextField) | PRESENT (§3b, P5-T2) | — |
| 2 | Gateway Port (TextField) | PRESENT (§3b, P5-T2) | — |
| 3 | HTTPS/TLS toggle (port swap 18790↔443) | **PRESENT NOW** (§3b, P6-T2) | — |
| 4 | Channel Token (SecureField, Keychain-only) | PRESENT (§3b, P5-T2; R7 pattern kept) | — |
| 5 | Local VLM model picker (`modelProfile`) | **PRESENT NOW** (§3c) | — |
| 6 | Frame Interval slider (0.5–5.0) | **PRESENT NOW** (§3d) | — |
| 7 | JPEG Quality slider (0.1–1.0) | **PRESENT NOW** (§3d) | — |
| 8 | Pause Threshold slider (0.6–3.0) | **PRESENT NOW** (§3e) | — |
| 9 | Local Server STT toggle (`useLocalServerSTT`) | **PRESENT NOW** (§3e) | — |
| 10 | On-Device STT Language picker (`sttLocale`, conditional) | **PRESENT NOW** (§3e) | — |
| 11 | TTS Engine picker (`ttsMode`) | **PRESENT NOW** (§3e) | — |
| 12 | Built-in mode visibility toggles (×6, ModeManager-persisted) | **PRESENT NOW** (§3f) | — |
| 13 | Frame Source picker (iPhone/Ray-Ban segmented) | DEFERRED | session-scoped control: `activeFrameSource` is a per-session `@Published` on `CaptureSessionViewModel` with no persistence seam and no app-wide owner → P7-T1 (AppState/session owner; H-2) |
| 14 | Test Connection button | DEFERRED | action, not a setting: needs bridge health/auth seam injection; connection lifecycle is session-owned → P6-T1 H-5 / P7-T1 |
| 15 | Hermes Gateway diagnostics (status display + Load/Refresh button) | DEFERRED | read-only diagnostics display/action; bridge owner → P7-T1 app-lifetime wiring |
| 16 | Custom modes list/delete + AddCustomModeView sheet | DEFERRED | P8-T3 (feature inventory row 94) |
| 17 | RayBan Setup Instructions + RayBanInstructionsView sheet | DEFERRED | P6-T4/P10 (dispatch example) |
| 18 | Update Glasses DAT App / Re-link buttons | DEFERRED | DAT owner: `reconnectRegistration`/`openGlassesAppUpdate` not ported to merged RayBanManager |
| 19 | Connection/device/registration/battery/thermal/hinges displays | COVERED (display) | P6-T1 assistant status strip + embedded GlassesTelemetryPanel + Settings §1 status; no telemetry config toggles exist in the oracle |
| 20 | Toolbar Done/Connect | COVERED (navigation) | app tab-bar navigation model; connect = §1 button |

Summary: **12/12 config controls present now** (5 new this task + 7 verified/extended from P5-T2); every deferred row is a non-setting (action/display/session control) or UI surface with written attribution. "Glasses telemetry" contract item = telemetry DISPLAY (P6-T1 done); the oracle has no telemetry config toggles → nothing lost.

### Handoffs
- **H-P6T2-1 (P7-T1, AppState/session owner):** app-wide `ModeManager` + session lifetime so §3f visibility toggles sync live across destinations (today: ModeManager persists to UserDefaults; a session loads the keys on its next init — documented in code comment).
- **H-P6T2-2 (P7-T1):** frame-source picker control (`activeFrameSource` has no persistence seam; needs app-level owner) — deferred from oracle §camera parity.
- **H-P6T2-3 (bridge/DAT owner):** Test Connection + Hermes diagnostics + DAT update/re-link buttons need bridge/RayBanManager seams (`VisionBridgeClient.checkHealth/checkAuth` exist but no injectable seam from SettingsView; `reconnectRegistration`/`openGlassesAppUpdate` unported).
- **H-P6T2-4 (P8-T3):** AddCustomModeView + custom-mode management UI.
- **H-P6T2-5 (P6-T4/P10):** RayBanInstructionsView setup-instructions sheet.

### Deviations / environment notes
- No deviations from the master plan requiring a MERGE_DEVIATIONS row: no non-owned file touched, no scope change. (Two process notes below.)
- **Evidence stub:** dispatch said a P6-T2 stub existed; it did not — created G1-first (DEV-9 correction honored).
- **xcodebuild attempt #1 exit 65** was a shell-quoting bug in my command (unquoted destination with space), fixed immediately — not a code/test failure; no R11 iteration consumed against the build.
- **R7:** dummy/fake token constants in tests only; screenshots contain no secrets; crash report header inspected for identification only (no secret content).
- **R10:** oracle read in chunks, never modified. **R12:** `git status` proof — only owned paths changed.
- **No ledger/feature-inventory update:** `docs/MERGE_FEATURE_INVENTORY.md` / §13 are orchestrator-owned (R5/R12). Note for orchestrator: inventory row 94 can move MISSING → covered-by-P6-T2+P8-T3 once custom-modes UI lands in P8-T3.