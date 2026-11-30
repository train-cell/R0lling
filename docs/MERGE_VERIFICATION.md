# MERGE VERIFICATION — ROLLING-VISION-MERGE

## Automated gate (P10-T1)

- **Date:** 2026-12-09 · **Tree:** branch `merge/vision-bridge` @ `be8327a` (+ P10-T1 evidence commit)
- **Environment:** macOS 26.6 arm64 · Xcode 27.2 (27B52) via `DEVELOPER_DIR` (DEV-1; CLT swift-package broken — dyld BuildServerProtocol) · Swift 6.3.3 · xcodegen 2.46.0 · bridge venv Python 3.12.15 (full details: `docs/merge-evidence/P10-T1/env-info.txt`)
- **Method:** the plan §8 P10-T1 command list executed verbatim (per-command logs `01…09` + `results.tsv`), then the integrated runner `scripts/merge-check.sh` (P9-T2), then a fresh-clone self-containment re-run.

| # | Command (plan §8 P10-T1) | Exit | Key output |
|---|---|---|---|
| 01 | `swift build --build-tests && swift test` | 0 | **Executed 304 + 566 = 870/870, 0 failures** (both bundles) |
| 02 | `python3 verification/verify_all_subsystems.py` | 0 | PASS |
| 03 | `python3 verification/verify_theme_apple_meta_compliance.py` | 0 | PASS |
| 04 | `python3 verification/verify_assistant_chat_context.py` | 0 | PASS |
| 05 | `python3 verification/verify_transcript_keyword_tagging.py` | 0 | PASS |
| 06 | `python3 verification/verify_ui_source_contracts.py` | 0 | PASS (113 Swift files) |
| 07 | `cd bridge && .venv/bin/python -m pytest -q test_bridge.py` | 0 | **10 passed** |
| 08 | `cd Apps/R0llingApp && xcodegen generate` | 0 | project written |
| 09 | `xcodebuild … -destination "generic/platform=iOS Simulator" …` | 0 | **BUILD SUCCEEDED** |
| B | `bash scripts/merge-check.sh` (in-tree, integrated) | 0 | **10/10 steps PASS** (`g3-regression.log`) |
| G4 | `bash scripts/merge-check.sh` in a FRESH CLONE (clean checkout, no .build/.venv/xcodeproj) | 0 | **ALL STEPS PASS, G4_MERGE_CHECK_EXIT=0** (`g4-independent.log`) |

**G4 honesty note:** the first G4 attempt (sub-agent session) was killed mid pip-install by session death; the orchestrator re-ran it to completion (takeover run appended to `g4-independent.log` with header). Phase A + Phase B logs are the sub-agent's valid runs (verified: log 01 contains XCTest "Executed" lines, not a vacuous swift-testing-only run).

**R7:** secret scan of all gate logs clean (only test-case NAMES mention tokens; no values).
**R1:** hosted CI remains PENDING — no push, no GitHub Actions trigger.

## Backend functional validation (P10-T7)

*(appended by P10-T7 — bridge runtime: WS session → upload image/audio → transcribe → Hermes reply → TTS file → health/status endpoints, with and without token, with Hermes down)*