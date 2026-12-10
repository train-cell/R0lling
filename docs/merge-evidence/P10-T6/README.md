# Evidence — P10-T6

- **Status:** DONE
- **Agent / Role:** sub-agent (ROLLING-VISION-MERGE) — UI functional validation
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, e2e_tester, a11y, uiux, webapp_reviewer]
- **Owned Paths Touched:** `docs/MERGE_QA_UI.md` (appended §P10-T6 only; P10-T5 §1–§4 untouched), `docs/merge-evidence/P10-T6/**` (create)
- **Commit Hash (local):** N/A — R1: sub-agent makes no commits; base `56fb8ce` (P10-T5)

## Contract (plan §8 P10-T6 + dispatch)

Prove the UI is FUNCTIONAL, not merely compiling: run all main flows (assistant, journal,
fitness, health, settings, permissions, error states) and check visual response. Accept:
every flow `pass` with screenshot/video or `BLOCKED`. Physical Device Hub = BLOCKED (DEV-3
VM-only user policy; documented with substitutes, never faked). Headless tap injection
blocked (DEV-10 precedent) → strongest VM-feasible proofs: (a) fresh re-runs of the REAL
flow test stacks, (b) per-destination DEV-10 hook screenshots on iPhone 17 + one wide
device, visually verified non-blank, (c) error-state renders where reachable headless,
(d) permissions UI via P3-T3/P6-T1 tests + reachable render. XCUITest real-tap E2E
documented as post-merge backlog (needs UI-test target — out of owned scope).

## Gates
- **G1 Contract:** pass (this README opened IN_PROGRESS first — DEV-9 lesson)
- **G2 TDD:** n/a (validation/documentation task; no behavior change, Sources/Tests read-only)
- **G3 Regression:** pass (`g3-flowtests.log`, `build-sim.log`, `g3-screenshots.log`) — 180/180 fresh flow tests (156 + 24 AIFailureBehavior correction), 0 failures; sim BUILD SUCCEEDED; 13 battery screenshots visually verified, zero blank/broken renders; crash scan clean both devices
- **G4 Independent:** pass (`g4-independent.log`) — `CaptureAssistantViewTests` 39/39 + `JournalStorageTests` 14/14 re-run fresh (supplementary `SleepEpisodeAggregatorTests` 13/13), all exit 0; 2 fresh screenshots post-rerun, exit 0; crash scan clean
- **G5 Adversarial:** n/a (not in dispatch scope)

## Deliverable files
- `README.md` (this file)
- `g3-flowtests.log` — fresh flow-test run (10 filters → 9 suites 156/156) + R9-corrected `AIFailureBehavior` prefix run (24/24)
- `build-sim.log` — xcodebuild sim BUILD SUCCEEDED (exit 0), fresh `build-sim-p10t6/`
- `journal-probe-save.log` — P7-T1 probe pattern re-run: today-dated `.glasses` capture via production persistence stack (exit 0)
- `g3-screenshots.log` — battery: erase→install→seed→13 shots, 54 exit-0 steps, seed readback PASS, crash scans clean
- `g4-independent.log` — 3 fresh filter re-runs + 2 fresh screenshots + crash scan, exit codes logged
- `tools/journal-persistence-probe.swift` — copy of P7-T1 probe (byte-identical, provenance preserved)
- `tools/screenshot_battery.sh` — battery script (P10-T5/P7-T1 pattern adaptation)
- 15 PNGs: 13 battery (`p10t6-*`) + 2 G4 fresh (`g4-fresh-*`) — inventory in `docs/MERGE_QA_UI.md` §P10-T6.2

## Commands Run (exit codes)
1. `swift test --scratch-path .build-p10t6 --filter <9 flow filters>` → SWIFT_TEST_EXIT=0 (156/156)
2. `swift test --scratch-path .build-p10t6 --skip-build --filter AIFailureBehavior` → exit 0 (24/24; correction of filter that matched nothing — R9)
3. `xcodebuild build -project R0llingApp.xcodeproj -scheme R0llingApp -configuration Debug -destination "generic/platform=iOS Simulator" … BUILD_DIR=build-sim-p10t6` → XCODEBUILD_EXIT=0
4. `xcrun swiftc … journal-persistence-probe.swift libR0lling.a libRollingCaptureKit.a -o p10t6-journal-probe` → exit 0
5. `p10t6-journal-probe save <tmp> $(date +%s)` → SEED_EXIT=0
6. `bash tools/screenshot_battery.sh` → BATTERY_EXIT=0 (54 exit-0 steps)
7. `swift test --skip-build --filter CaptureAssistantViewTests` → G4A1_EXIT=0 (39/39)
8. `swift test --skip-build --filter JournalStorageTests` → G4A2_EXIT=0 (14/14)
9. `swift test --skip-build --filter SleepEpisodeAggregatorTests` → G4A3_EXIT=0 (13/13)
10. 2× `simctl launch` + `simctl io screenshot` (G4 fresh) → exit 0 each; crash scan exit 1 (= none)

## Notes / Deviations
- DEV-1 applies: all swift/xcodebuild/simctl commands with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer` (Xcode 27.2).
- DEV-3 applies: VM-only; physical iPhone via Device Hub PROHIBITED → BLOCKED with substitutes (see QA_UI §P10-T6.5), never faked.
- DEV-10 precedent: `R0LLING_INITIAL_DESTINATION` debug hook for headless per-destination renders.
- R7: both simulators erased before capture → dummy/empty containers; seeded text is the probe's dummy Greek string; every screenshot visually inspected before retention; no tokens/personal data in any artifact.
- R12: Sources/**, Tests/**, scripts/**, docs/MERGE_PERFORMANCE.md (P10-T4 in flight), ledger untouched.
- In-task correction (R9, 1 iteration of R11 budget): `--filter AIFailureBehaviorTests` matched nothing (file holds 5 classes: MissingProvider/RetryPolicy/MalformedResponse/VoiceBridgeDown/SystemPromptWiring); corrected to prefix filter, re-run 24/24. Logged in `g3-flowtests.log` §correction.
- No new MERGE_DEVIATIONS row needed (substitutions are the documented DEV-3/DEV-10 mechanism; orchestrator may add rows if it prefers tracking here).