# Evidence — P6-T4 · Accessibility & visual QA

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, a11y, better-interface, uiux, webapp_reviewer
- **Owned Paths Touched:**
  - `Sources/R0lling/UI/Capture/CaptureAssistantView.swift` (MODIFIED — VM-derived labels, 7 identifiers, hidden decorative icons, scalable mic caption, accessible contrast tokens incl. deterministic error-banner fill, preview-surface label)
  - `Sources/R0lling/UI/Capture/CaptureAssistantViewModel.swift` (MODIFIED — entry.accessibilityLabel + 12 derived a11y strings)
  - `Sources/R0lling/UI/Capture/GlassesTelemetryPanel.swift` (MODIFIED — captureAccessibleRed token, critical severity, hidden sim-banner icon)
  - `Tests/R0llingTests/CaptureAssistantA11yTests.swift` (NEW — 16 tests: VM label contracts + source-contract pins)
  - `docs/merge-evidence/P6-T4/**` (this directory: README, g2-tdd.log, g3-regression.log, g4-independent.log, 9 screenshots, tools/)
  - NOT touched (R12): SettingsView.swift, R0llingApp.swift, AppState.swift, other UI files, ledger, MERGE_DEVIATIONS.md (orchestrator-owned)
- **Commit Hash (local):** N/A — orchestrator commits (R1: this agent made no git state changes)

## Gates

- **G1 Contract:** pass — evidence README opened IN_PROGRESS before any edit (DEV-9 lesson); contract per master plan §8 P6-T4 + dispatch.
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — RED: 16 tests written first → compile-fail "has no member 'sessionStateAccessibilityLabel'/'modeAccessibilityLabel'/…/'accessibilityLabel'" (missing production a11y API), exit 1 (attempt 1 also carried two test-side syntax bugs of mine — escaped-literal + `..<`/`??` precedence — fixed and logged honestly; attempt 2 = legitimate red). GREEN: 16/16 first production run except one format mismatch ("Assistant: Done.. Tools used:" double period) → separator fix → 16/16. Iteration 2 (G4 pixel-driven finding F-P6T4-09): banner-fill pin RED via controlled working-tree revert (1 failure, exit 1) → restore → GREEN.
- **G3 Regression:** pass (`g3-regression.log`) — `swift test --scratch-path .build-p6t4`: **RollingCaptureKitTests 282/282 + R0llingTests 474/474 = 756/756, exit 0** (baseline 740 + 16 new). 5 guards each exit 0 (twice: mid + final state). Sim build: `xcodegen generate` exit 0 + `xcodebuild … BUILD_DIR=${PWD}/build-sim-p6t4` **BUILD SUCCEEDED** exit 0 (twice: pre/post banner fix).
- **G4 Independent Check:** pass with documented blocked sub-checks (`g4-independent.log`) — (a) 9 simulator screenshots NARROW (iPhone 17e) + WIDE (iPhone 18 Pro Max), assistant + settings, dark + light appearance; light==dark pixel-identical (0-diff both devices — the app pins `.preferredColorScheme(.dark)`); (b) WCAG contrast battery: 24+ pairs, analytical source-hex ratios with pixel-verified backgrounds (stdlib PNG decoder — PIL unavailable on host, documented); 6 measured/analytical FAILs fixed in owned paths, 1 out-of-scope FAIL handed off; (c) source-grep a11y audit extending the P6-T1 G4e 12-element table (+2 new rows); (d) focus-order + reduced-motion audits; (e) Dynamic Type source audit + one-shot headless sim attempt (no-op → documented substitution). BLOCKED (DEV-3, never faked): manual VoiceOver walkthrough, live-DAT states on sim, real-device run.
- **G5 Adversarial:** n/a — not in dispatch scope.

## Commands Run

1. `swift test --scratch-path .build-p6t4 --filter CaptureAssistantA11yTests` (RED) → exit 1 (missing a11y API; attempt-1 test-side syntax bugs logged)
2. Same filter after implementation → exit 0 (16/16); iteration-1 format fix; iteration-2 controlled-revert RED → exit 1, restore → exit 0
3. `swift test --scratch-path .build-p6t4` (full suite, final state) → exit 0 — **756/756**
4. `python3 verification/{verify_all_subsystems,verify_theme_apple_meta_compliance,verify_assistant_chat_context,verify_transcript_keyword_tagging,verify_ui_source_contracts}.py` → each exit 0 (mid + final)
5. `xcodegen generate` (Apps/R0llingApp) → exit 0; `xcodebuild build -scheme R0llingApp -destination 'generic/platform=iOS Simulator' BUILD_DIR=${PWD}/build-sim-p6t4 CODE_SIGNING_ALLOWED=NO` → BUILD SUCCEEDED exit 0 ×2
6. `simctl boot/bootstatus/install/ui appearance/launchctl setenv R0LLING_INITIAL_DESTINATION/launch/io screenshot` × 2 devices × {assistant,settings} × {dark,light} + DT attempt → exit 0 each (g4-screenshots.log, g4-reshoot.log)
7. `python3 docs/merge-evidence/P6-T4/tools/png_contrast.py {region,ratio,composite,diff}` → exit 0 (contrast + identity tables)
8. `simctl spawn <narrow> defaults write -g AppleTextSizeCategory -string AX5` (+ delete) → exit 0 (render no-op proven by 0-diff)
9. `git status --short` scope proof → only owned paths modified/added (R12)

## Findings summary (full detail in g4-independent.log)

FIXED in owned paths: F-P6T4-01 tool names missing from bubble VoiceOver label (Medium) ·
02 decorative icons not hidden ×5 (Medium) · 03 preview surface silent for VO (Low) ·
04 mic caption fixed 10pt font (Medium) · 05 mic caption red 3.39:1 (Medium) · 06 thermal
pill 2.87:1 (Medium) · 07 bubble small text 1.81-3.60:1 (Medium) · 08 telemetry critical
4.07:1 (Low) · 09 error banner platform-red 4.36:1 pixel-measured (Low→fixed with
deterministic fill, 6.07:1).
HANDOFF (out of owned paths): F-P6T4-10 SettingsView "Σύνδεση Γυαλιών" link accentPurple on
card = 3.72:1 (Medium) → settings owner / P7-T1 or P10-T5/T6 (SettingsView not owned here).
Observations documented, no fix: decorative accent icons/rings below 3:1 (redundant
graphics), 34pt pills / 28px dismiss below HIG 44 but ≥ WCAG 2.5.8, banner lineLimit
truncation at XXXL with full a11y value, system ProgressView spinner.

## Notes / Deviations

- **DEV-1** applies (DEVELOPER_DIR=Xcode 27.2 for all swift/xcodebuild/simctl commands).
- **DEV-3** applies: VM-only testing; manual VoiceOver = documented BLOCKED with the
  source-audit + label-test substitution, never faked.
- **Tooling substitution (not a plan deviation):** Pillow/PIL unavailable on host → stdlib-only
  PNG decoder + WCAG math (`tools/png_contrast.py`), same sampling methodology; PNGs verified
  sRGB-tagged. Headless Dynamic Type trick attempted once per R11 budget, no-op → source
  audit stands. Orchestrator may add a DEV row if it wants these tracked in
  MERGE_DEVIATIONS.md (orchestrator-owned file, not touched here).
- **Pixel finding that changed the fix:** iOS `Color.red` is the platform dark-mode system
  red, not sRGB #FF0000 — the banner's on-screen fill measured #DD3D40 (white text 4.36:1).
  The fix uses a deterministic explicit sRGB red so the pinned-contrast contract cannot drift
  with platform color management.
- **Handoff carry (unchanged from P6-T1):** H-1…H-5 remain open with their owners; nothing
  in P6-T4 changes them. AssistantView.swift (sheet route) a11y not re-audited here —
  out of owned paths; P6-T1 verified it byte-identical to the oracle.
- **R7:** screenshots contain dummy/empty state only (fresh sim containers; inspected).
- **No ledger / feature-inventory / deviations update:** orchestrator-owned (R5/R12).