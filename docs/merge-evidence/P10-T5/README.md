# Evidence — P10-T5 · Accessibility / visual / localization QA

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, a11y, better-interface, uiux, webapp_reviewer
- **Owned Paths Touched:**
  - `docs/MERGE_QA_UI.md` (NEW — P10-T5 QA report; P10-T6 may append its own section later)
  - `docs/merge-evidence/P10-T5/**` (this directory: README, logs, screenshots, tools/)
  - NOT touched (R12): Sources/**, Tests/** (read-only), docs/MERGE_UI_DECISIONS.md, docs/MERGE_PERFORMANCE.md (P10-T4 concurrent owner), ledger, MERGE_DEVIATIONS.md
- **Commit Hash (local):** N/A — orchestrator commits (R1: this agent makes no git state changes)

## Contract (master plan §8 P10-T5 + dispatch)

Goal: ποιοτική εμπειρία — 7 σενάρια: VoiceOver, Dynamic Type XXXL, contrast, dark mode,
μικρό/μεγάλο iPhone, ελληνικό/αγγλικό text, reduced motion. Accept: checklist pass ή
τεκμηριωμένα findings με severity. Carried: F-P6T4-10 (SettingsView purple link 3.72:1)
re-measure · RayBanInstructionsView sheet (H-P6T2-5) status. FIXES out of scope —
remediation backlog only (docs-only task).

## Gates

- **G1 Contract:** pass — this README opened IN_PROGRESS before any work (DEV-9 lesson).
- **G2 TDD:** n/a — QA documentation task, no behavior change.
- **G3 Regression (QA-doc sense):** all 7 contract scenarios have rows with method+verdict+evidence in `docs/MERGE_QA_UI.md`; findings list with severities.
- **G4 Independent:** re-measure 3 contrast pairs + re-run one cited a11y test filter fresh; exit codes logged (`g4-independent.log`).
- **G5 Adversarial:** n/a — not in dispatch scope.

## Method per scenario (VM-feasible; DEV-3 substitutes documented, never faked)

1. VoiceOver: source-level label/identifier audit (extend P6-T4 14-element table) over UI/** + SettingsView; manual walkthrough BLOCKED (DEV-3) with substitution = audit + P6-T4 label tests.
2. Dynamic Type XXXL: source font inventory (semantic vs fixed) over UI/**; one-shot headless sim attempt per R11 (P6-T4 precedent: no-op) else documented substitute.
3. Contrast: stdlib PNG pixel measurement (P6-T4 tool, copied to tools/) on FRESH screenshots — assistant + settings + journal, dark (+light identity check); pair × ratio × pass/fail table (4.5:1 / 3:1).
4. Dark mode: verify `.preferredColorScheme(.dark)` pin (R0llingApp.swift) + fresh screenshots + light/dark identity diff.
5. Small/large iPhone: fresh screenshots iPhone 17e (narrow) + iPhone 18 Pro Max (wide) × assistant/settings/journal; clipping/overflow inspection.
6. Greek/English text: UI strings audit — Greek primary, English where present; grep for hardcoded untranslated user-facing strings in capture UI + screenshot evidence.
7. Reduced motion: source audit `accessibilityReduceMotion` guards over UI/** + re-run cited a11y tests.

## Commands Run

1. `xcodegen generate` (Apps/R0llingApp) → exit 0; `xcodebuild build -scheme R0llingApp -configuration Debug -destination "generic/platform=iOS Simulator" CODE_SIGNING_ALLOWED=NO … BUILD_DIR=${PWD}/build-sim-p10t5` → **BUILD SUCCEEDED** exit 0 (`build-sim.log`; fresh build — the pre-existing build-sim-p8t3 binary predated the P7-T3 source commit)
2. `simctl erase 89677C83…` / `simctl erase 8230C729…` → exit 0 each (fresh R7 containers)
3. `tools/screenshot_battery.sh` → exit 0; 12 destination shots + 1 Dynamic-Type attempt shot (`g4-screenshots.log`)
4. `python3 tools/png_contrast.py <dark> diff <light> 2` ×6 (narrow/wide × assistant/settings/journal) → exit 0; 5× 0-diff + journal-wide max delta 1 (dither)
5. `python3 tools/png_contrast.py <dark> diff <dt-attempt> 2` → exit 0; 1482 px differing, bbox (138,59)-(244,96) = status-bar band only → AX5 no-op (2nd proof)
6. `python3 tools/png_contrast.py region/ratio …` — dominant-color histograms (page/pill/card surfaces), F-10 purple-link scan (bbox (112,794)-(495,841)), WCAG ratios → exit 0 each
7. `swift test --scratch-path .build-p6t4 --filter CaptureAssistantA11yTests` → exit 0, **16/16 passed** (`g4-testfilter.log`) — fresh G4 re-run of the cited a11y contracts
8. `git status --short` scope proof → only owned paths added/modified (R12)

## Findings summary (full detail in g4-independent.log + docs/MERGE_QA_UI.md §2)

F-P10T5-01 Medium (carried F-P6T4-10 CONFIRMED: SettingsView purple link 3.92:1 fresh) ·
02 Medium (capture UI English-only vs Greek-primary app; no localization layer) ·
03 Medium (fixed-size legacy text never scales — Dynamic Type) · 04 Low (unguarded
animations/repeatForever outside capture scope) · 05 Low (EntryEditorSheet TextEditor unnamed) ·
06 Medium tracked deferral (RayBanInstructionsView still missing, H-P6T2-5). Observations:
add-custom-mode pill off-screen at default scroll; carried P6-T4 observations unchanged.
FIXES out of scope — remediation backlog for the orchestrator (docs-only task).

## Notes / Deviations

- DEV-1 applies (DEVELOPER_DIR=Xcode 27.2 for swift/xcodebuild/simctl).
- DEV-3 applies: VM-only; manual VoiceOver = documented BLOCKED, never faked.
- DEV-10 precedent: headless navigation via `R0LLING_INITIAL_DESTINATION` debug hook (assistant/settings/journal all supported by the hook).
- R7: fresh simulator containers → dummy/empty state only; screenshots inspected before storage.