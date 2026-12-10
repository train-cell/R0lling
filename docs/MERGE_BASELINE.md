# MERGE BASELINE — P0-T1

Generated: 2026-12-08 (UTC)
Branch: `merge/vision-bridge` (local, NO PUSH per R1)
Base commit: `2d1595107947fa79ea060d5d1a13b90e99e94bf2` (Merge pull request #1 from train-cell/claude/beautiful-cannon-6bot68)
Base ref: τοπικό `main` @ 2d15951 — απόφαση χρήστη: ΧΩΡΙΣ fast-forward στο `origin/main` (DEV-2).

## Toolchain versions
- macOS: 26.6 (25G72), arm64
- Swift (CLT): swift-driver 1.148.6, Apple Swift 6.3.3 (swiftlang-6.3.3.1.3, clang-2100.1.1.101)
- Xcode: 27.2 (Build 27B52) στο `~/Downloads/Xcode.app` — χρησιμοποιείται μέσω `DEVELOPER_DIR` (DEV-1)
- xcodegen: 2.46.0
- Python (system): 3.9.6 · venv vision-bridge: 3.14.9 (pytest 9.2.0)
- Meta DAT pin: `exact: 1.0.1`, revision `0bd369298eef6a980ad0bdb6c8a5502f2c02a08c`
- DAT 1.1.0 upstream: υπάρχει tag `1.1.0` (revision `2c772e03e6a2e74282ac6564c2424acf6e58d8f0`) — η ενοποίηση γίνεται στο P1-T1

## Known environment defect (pre-existing, τεκμηριωμένο)
- Το CLT `swift-package` (Swift 6.3.3) αποτυγχάνει με dyld `Symbol not found: BuildServerProtocol…encodeToLSPAny` (exit 134).
- Workaround: `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer` για όλες τις swift/xcodebuild εντολές.
- Απόδειξη: `docs/merge-evidence/P0-T1/swift-build-tests.log` (αποτυχία CLT) έναντι `swift-build-tests-xcode-toolchain.log` (επιτυχία Xcode toolchain).
- Καταγεγραμμένο ως DEV-1 στο `docs/MERGE_DEVIATIONS.md`.

## Baseline check results (2026-12-08)
| Check | Result | Evidence |
|---|---|---|
| `swift build --build-tests` (Xcode toolchain) | PASS (exit 0, "Build complete!") | `docs/merge-evidence/P0-T1/swift-build-tests-xcode-toolchain.log` |
| `swift test` | PASS — **Executed 380 tests, with 0 failures** (16.7s) | `docs/merge-evidence/P0-T1/swift-test.log` |
| `python3 verification/verify_all_subsystems.py` | PASS (exit 0) | `docs/merge-evidence/P0-T1/python-verify_all_subsystems.log` |
| `python3 verification/verify_theme_apple_meta_compliance.py` | PASS (exit 0) | `docs/merge-evidence/P0-T1/python-verify_theme_apple_meta_compliance.log` |
| `python3 verification/verify_assistant_chat_context.py` | PASS (exit 0) | `docs/merge-evidence/P0-T1/python-verify_assistant_chat_context.log` |
| `python3 verification/verify_transcript_keyword_tagging.py` | PASS (exit 0) | `docs/merge-evidence/P0-T1/python-verify_transcript_keyword_tagging.log` |
| `python3 verification/verify_ui_source_contracts.py` | PASS (exit 0, 106 Swift files) | `docs/merge-evidence/P0-T1/python-verify_ui_source_contracts.log` |
| `xcodegen generate` (Apps/R0llingApp) | PASS (exit 0) | recording στο `docs/merge-evidence/P0-T1/README.md` |
| iOS Simulator build (`xcodebuild … -destination "generic/platform=iOS Simulator"`) | PASS — ** BUILD SUCCEEDED ** (exit 0) | `docs/merge-evidence/P0-T1/xcodebuild-sim.log` |
| G4 clean-checkout re-run (fresh clone @ 2d15951, build+test) | βλ. αρχείο | `docs/merge-evidence/P0-T1/g4-independent.log` |

## Hosted CI comparison
Το τελευταίο hosted CI evidence καταγράφεται στο `docs/AUDIT_VERIFICATION.md` (πράσινο Apple CI run πριν από το baseline).
Σύμφωνα με R1 (NO PUSH) δεν εκτελέστηκε/ενημερώθηκε hosted CI για το παρόν baseline· δεν υποτίθεται ότι ισχύει τοπικά.
Τα τοπικά checks είναι la source of truth του goal· το hosted CI μένει `PENDING` (εξ ορισμού, έως εξουσιοδότηση push — βλ. P9-T2).

## Untracked files at baseline (δεν αγγίζονται εκτός όπου ορίζει το πλάνο)
- `Package.resolved` — DAT 1.0.1 pin (ενημερώνεται στο P1-T1)
- `docs/MERGE_PLAN_R0LLING_VISION_BRIDGE.md` — plan copy· commitάρεται με το πλήρες §13 ledger (DEV-4)
- `node_modules/`, `package.json`, `pnpm-lock.yaml` — npm stub, άσχετα με το Swift build· μένουν untracked

## Summary
**Baseline ΠΡΑΣΙΝΟ:** και οι 9 τοπικοί έλεγχοι περνούν (380/380 tests, 5/5 python guards, iOS Simulator build).
Μοναδική προϋπάρχουσα βλάβη: CLT toolchain defect (DEV-1) με τεκμηριωμένο workaround.
Καμία αλλαγή κώδικα δεν έγινε στο P0-T1 (read-only baseline + docs).