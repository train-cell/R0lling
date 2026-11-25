# Evidence — P0-T2

- **Status:** DONE
- **Agent / Role:** sub-agent (general · model local-qwen/qwen4-35b-a3b)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, repo_scan, writing-plans
- **Owned Paths Touched:** docs/MERGE_FEATURE_INVENTORY.md, scripts/parity_sweep.py, scripts/test_parity_sweep.py, docs/MERGE_PARITY_PROTOCOL.md, docs/merge-evidence/P0-T2/**
- **Commit Hash (local):** N/A — orchestrator commits

## Gates
- **G1 Contract:** pass — contract read from master goal §8 (P0-T2) + §6.2 + §7; recon spot-checked with ls/grep before use (module layouts, Info.plist locations, server.py route registrations, test_bridge.py = 10 tests).
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — RED: 4 tests failed/errored while `parity_sweep.py` did not exist (exit 1). GREEN: 4 passed (exit 0). ITERATION 2 RED: test (d) failed against the previous public-only regex (internal VB types undetected). ITERATION 2 GREEN: 5 passed (exit 0).
- **G3 Regression:** pass (`g3-regression.log`) — `pytest scripts/test_parity_sweep.py` + 5 guards, each run separately, all exit 0. No Swift code changed by this task.
- **G4 Independent Check:** pass (`g4-independent.log`) — real read-only sweep against both source repos: R0lling 864 signals, Vision Bridge 69 signals, merged (baseline = R0lling) 864 signals → **58 gaps**, exit 1 (gaps found = expected during merge). All acceptance-required VB gaps present: `RayBanManager`, `SpeechManager`, `ClaudeBridge` (+`ClaudeBridgeError`) swift_type gaps, 14 bridge endpoint gaps (GET/POST `/`, `/health`, `/local-ip`, `/token`, `/ws`, `/upload`, `/transcribe`, `/message`, `/activity`, `/models`, `/hermes/info`, `/config/audio`, `/config/model`, `/files/{filename}`), `visionbridge` plist_scheme, `fb-viewapp` query scheme, `com.johnak.visionbridge` bundle_id.
- **G5 Adversarial:** n/a (tooling/docs task; no critical runtime path).

## Commands Run
1. `python3 -m pytest scripts/test_parity_sweep.py -q` (RED — parity_sweep.py missing) → exit 1
2. `python3 -m pytest scripts/test_parity_sweep.py -q` (GREEN — after implementation + itertext fix) → exit 0
3. `python3 -m pytest scripts/test_parity_sweep.py::test_d_internal_types_detected_and_gapped -q` (iteration-2 RED — public-only regex restored temporarily) → exit 1
4. `python3 -m pytest scripts/test_parity_sweep.py -q` (iteration-2 GREEN — broadened regex restored) → exit 0
5. `python3 -m pytest scripts/test_parity_sweep.py -q` (final, included in g3-regression.log) → exit 0
6. `python3 verification/verify_all_subsystems.py` → exit 0
7. `python3 verification/verify_theme_apple_meta_compliance.py` → exit 0
8. `python3 verification/verify_assistant_chat_context.py` → exit 0
9. `python3 verification/verify_transcript_keyword_tagging.py` → exit 0
10. `python3 verification/verify_ui_source_contracts.py` → exit 0
11. `python3 scripts/parity_sweep.py` (real run, both repos read-only) → exit 1 (58 gaps — expected while merge in progress; exit-code policy: 0 parity / 1 gaps / 2 error, documented in the file)

## Deliverables
- `docs/MERGE_FEATURE_INVENTORY.md` — 103 feature rows: **82 R0lling (VERIFIED**, baseline P0-T1: 380/380 tests, 5/5 guards) + **21 Vision Bridge (MISSING)**; owner module per §7 matrix, phase/task per §8.
- `scripts/parity_sweep.py` (440 lines) — stdlib-only, Python 3.9-compatible, read-only scanner; signals: swift_type/swift_func/swift_view/endpoint/plist_usage/plist_scheme/plist_query_scheme/plist_bgmode/bundle_id; markdown + `--json` output; exit-code policy in docstring.
- `scripts/test_parity_sweep.py` (341 lines) — 5 pytest tests on tmp_path fixture repos (detection, gap-on-removal, endpoint extraction, internal types, CLI exit codes/JSON). Never touches the real vision-bridge repo.
- `docs/MERGE_PARITY_PROTOCOL.md` — when/how to run (end of every phase, R15/G6), gap→task or written-justification flow, ownership (orchestrator maintains inventory + ledger).

## Notes / Deviations
- **swift_type broadening (justified deviation):** contract says "public types", but Vision Bridge is an *app* target whose feature classes (RayBanManager, SpeechManager, ClaudeBridge) are internal. The scanner detects top-level non-private types instead; required by G4 acceptance. Documented in `parity_sweep.py` docstring, locked by test (d), red-proven in iteration 2. No line added to `docs/MERGE_DEVIATIONS.md` — that file is outside Owned Paths (R12); orchestrator may promote this note if desired.
- **Test-logic fix post-red:** test (b) "full parity" assertion initially forgot to restore `Bar.swift` into the merged fixture; fixed after the red run (recorded in g2-tdd.log). Red evidence unaffected — all tests failed at module load.
- **Name-collision limitation (found via G4):** VB `SettingsView` is not flagged as a gap because R0lling already declares `struct SettingsView: View`. Documented in the inventory notes; semantic verification belongs to P6-T2 (settings consolidation).
- **R10 honored:** `~/vision-bridge` was only read; `PYTHONDONTWRITEBYTECODE=1` used for all pytest/sweep runs; no writes, no `swift build/test`.
- **R1 honored:** no git state changes; working tree left for orchestrator commit. Untracked additions: the Owned Paths listed above (plus pre-existing untracked files from other agents, untouched).
