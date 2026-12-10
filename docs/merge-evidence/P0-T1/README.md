# Evidence — P0-T1 (Baseline evidence)

- **Status:** DONE
- **Agent / Role:** orchestrator (local agent)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, repo_scan, writing-plans]
- **Owned Paths Touched:** `docs/MERGE_BASELINE.md`, `docs/MERGE_DEVIATIONS.md`, `docs/MERGE_PLAN_R0LLING_VISION_BRIDGE.md` (§13 ledger), branch `merge/vision-bridge`, `docs/merge-evidence/P0-T1/**`
- **Commit Hash (local):** βλ. §13 ledger + git log μετά το commit

## Contract (G1)
Δημιουργία τοπικού branch `merge/vision-bridge` από τοπικό main `2d15951` (χωρίς push, DEV-2).
Καταγραφή commit hash, tool versions, untracked αρχείων και αποτελεσμάτων όλων των υπαρχόντων checks.
Acceptance: `swift build --build-tests && swift test`, τα 5 python guards και το iOS Simulator build
είτε περνούν είτε έχουν καταγεγραμμένη προϋπάρχουσα αποτυχία στο `docs/MERGE_BASELINE.md`.

## Gates
- **G1 Contract:** pass (το παρόν README + `docs/MERGE_BASELINE.md`)
- **G2 TDD:** n/a (καμία αλλαγή κώδικα — baseline task)
- **G3 Regression:** pass — όλο το υπαρκτό suite ΠΡΑΣΙΝΟ στο baseline:
  - `swift build --build-tests` → exit 0 (`swift-build-tests-xcode-toolchain.log`)
  - `swift test` → **380 tests, 0 failures** (`swift-test.log`)
  - 5/5 python guards → exit 0 (`python-verify_*.log`)
  - `xcodegen generate` → exit 0 · iOS Simulator `xcodebuild build` → **BUILD SUCCEEDED** (`xcodebuild-sim.log`)
- **G4 Independent Check:** pass — fresh clone @ 2d15951 σε καθαρό temp checkout, full `swift build --build-tests && swift test` (`g4-independent.log`).
  Επιπλέον: το ίδιο suite έτρεξε με δύο διαφορετικά toolchain paths (CLT → κατέγραψε το defect, Xcode → πράσινο),
  και τα 5 python guards είναι black-box ως προς τον κώδικα.
- **G5 Adversarial:** n/a (baseline, καμία production αλλαγή)

## Commands Run
1. `git checkout -b merge/vision-bridge` (από main @ 2d15951) → exit 0
2. `swift build --build-tests` (CLT default) → **exit 134** (dyld BuildServerProtocol symbol — προϋπάρχον defect, DEV-1)
3. `DEVELOPER_DIR=…/Xcode.app/Contents/Developer swift build --build-tests` → exit 0
4. `DEVELOPER_DIR=… python3 verification/verify_all_subsystems.py` → exit 0
5. `DEVELOPER_DIR=… python3 verification/verify_theme_apple_meta_compliance.py` → exit 0
6. `DEVELOPER_DIR=… python3 verification/verify_assistant_chat_context.py` → exit 0
7. `DEVELOPER_DIR=… python3 verification/verify_transcript_keyword_tagging.py` → exit 0
8. `DEVELOPER_DIR=… python3 verification/verify_ui_source_contracts.py` → exit 0
9. `cd Apps/R0llingApp && xcodegen generate` → exit 0
10. `xcodebuild build -project R0llingApp.xcodeproj -scheme R0llingApp -configuration Debug -destination "generic/platform=iOS Simulator" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" BUILD_DIR=$PWD/build-sim` → exit 0 (BUILD SUCCEEDED)
11. `swift test` → exit 0 (380/380)
12. G4: `git clone` → `checkout 2d15951` → `swift build --build-tests && swift test` σε καθαρό temp checkout → βλ. `g4-independent.log`

## User decisions captured (γκριλ 2026-12-08)
- Baseline από τοπικό main `2d15951`, ΧΩΡΙΣ fast-forward (DEV-2).
- Testing μόνο με simulator/VM· φυσικά device probes → BLOCKED policy (DEV-3).
- Sub-agents υποχρεωτικά, κανόνες κατά γράμμα.

## Notes / Deviations
- DEV-1: CLT swift-package defect → Xcode toolchain via DEVELOPER_DIR (`docs/MERGE_DEVIATIONS.md`).
- DEV-4: §13 ledger τηρείται στο repo copy του πλάνου (πλήρης πίνακας 59 tasks); το Downloads πρωτότυπο μένει ανέπαφο (R10).
- Untracked `node_modules/`, `package.json`, `pnpm-lock.yaml`: npm stub άσχετος με το Swift build — δεν αγγίζονται (R12).