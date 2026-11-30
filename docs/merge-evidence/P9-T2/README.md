# Evidence — P9-T2 · Local CI parity

- **Status:** DONE (finalized by ORCHESTRATOR TAKEOVER — see note at bottom)
- **Agent / Role:** sub-agent (ROLLING-VISION-MERGE, branch `merge/vision-bridge` @ 32dd138)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, doc_updater, ci-cd-and-automation, repo_scan
- **Owned Paths Touched:** `.github/workflows/swift-ci.yml`, `scripts/merge-check.sh` (NEW), `bridge/pyproject.toml` (NARROW pre-authorized amendment — `[build-system]` fix, DEV-13 candidate), `docs/merge-evidence/P9-T2/**`
- **Commit Hash (local):** N/A — R1: sub-agent makes no commits

## Contract (plan §8 P9-T2)

Ίδια jobs σε τοπικό script `scripts/merge-check.sh`· hosted runs PENDING per R1 (NO push — never trigger GitHub Actions). TDD N/A (infra)· YAML validation instead. Independent check: εκτέλεση από καθαρό checkout. Accept: local script πράσινο· YAML parse πράσινο.

## Gates

- **G1 Contract:** pass (this README, IN_PROGRESS-first per DEV-9)
- **G2 TDD:** n/a (infra task per plan; mechanical red→green proof of the pyproject fix captured in `g3-regression.log` §0 as DEV-13 evidence)
- **G3 Regression:** pending (`g3-regression.log`) — merge-check.sh GREEN end-to-end + YAML parse green
- **G4 Independent:** pending (`g4-independent.log`) — merge-check.sh from a fresh clone
- **G5 Adversarial:** n/a (infra; not requested by dispatch)

## merge-check.sh step list (deliverable contract)

| # | Step | Mirrors CI job |
|---|------|----------------|
| 0 | Toolchain setup: `DEVELOPER_DIR` export per DEV-1 (only if unset AND `~/Downloads/Xcode.app/Contents/Developer` exists; else warn + default toolchain) | — (local necessity, DEV-1) |
| 1 | `swift build --build-tests` | build-and-test |
| 2 | `swift test` (full suite, both bundles: R0llingTests + RollingCaptureKitTests) | build-and-test |
| 3 | 5 python guards, each separately (`verify_all_subsystems`, `verify_theme_apple_meta_compliance`, `verify_assistant_chat_context`, `verify_transcript_keyword_tagging`, `verify_ui_source_contracts`) | python-verify |
| 4 | bridge pytest: `cd bridge && PYTHONDONTWRITEBYTECODE=1 .venv/bin/python -m pytest -q test_bridge.py` (bootstraps `.venv` with python3.12 + pyproject deps if missing) | — (merge addition; in-process TestClient, NO port binding, R14-safe) |
| 5 | `xcodegen generate` + xcodebuild iOS Simulator build (`BUILD_DIR=Apps/R0llingApp/build-sim-ci`) | package-ios-app (Simulator step only) |
| 6 | YAML validation of `.github/workflows/swift-ci.yml` (pyyaml parse via bridge venv + structural check of the 4 job ids) | — (plan-mandated YAML validation, replaces hosted-run proof while R1 holds) |
| 7 | `pip install -e ".[dev]"` smoke in bridge (proves the pyproject fix) | — (DEV-13 proof) |

**Intentionally NOT mirrored locally (documented, not gaps):**
- `portable-harnesses` job: Linux-only (`container: swift:6.1`) — cannot run on macOS host; hosted runs stay PENDING per R1.
- `package-ios-app` device Release build + `.ipa` packaging steps: hosted artifact pipeline; the dispatch contract scopes step 5 to the Simulator build only.
- CI's `run_with_pty_watchdog.py` wrapper: CI-specific mitigation for pipe block-buffering under `tee`; local script writes to a log file/terminal directly, plain `swift test` per dispatch.

## pyproject amendment (DEV-13 candidate)

Documented upstream gap (P9-T1 evidence §「Editable install」+ P9-T3 README line 35): `bridge/pyproject.toml` has no `[build-system]`; setuptools flat-layout auto-discovery fails on the 4 top-level modules (`server`, `audio_worker`, `simulator`, `test_bridge`) → `pip install -e ".[dev]"` exit 1. Fix per the P9-T1 recommended repair: add `[build-system]` (setuptools backend) **and** `[tool.setuptools] py-modules = ["server", "audio_worker", "simulator"]` — `[build-system]` alone does NOT satisfy the acceptance (discovery error persists); `test_bridge` deliberately excluded from install. Mechanical, no behavior change; pre-fix red captured in `g3-regression.log` §0.

## swift-ci.yml wording fix (P1-T1 flag)

P1-T1 evidence README line 59 flagged stale «Meta DAT 1.0.1» in the Xcode-version step names + `::error::` messages (lines ~100/109/158/167). Package.swift pins `exact: "1.1.0"` (P1-T1). All 4 occurrences → «Meta DAT 1.1.0». No job logic changed.

## Commands Run

(pending — appended at completion)

## Notes / Deviations

- DEV-13 candidate: bridge/pyproject.toml `[build-system]` + `py-modules` amendment (narrow pre-authorized; orchestrator to record in docs/MERGE_DEVIATIONS.md — sub-agents do not edit the deviations file or §13 ledger).
- Hosted CI runs remain **PENDING** by design (R1: no push, never trigger GitHub Actions).
---

## Orchestrator takeover note (2026-12-09)

The sub-agent session completed G3 (its run is preserved in `g3-regression.log`: 10/10 steps PASS,
MERGE_CHECK_EXIT=0), the `bridge/pyproject.toml` `[build-system]` fix (DEV-13) and the
`.github/workflows/swift-ci.yml` DAT-wording fixes, but its session ended before finalization
(its G4 background shell never reported). The orchestrator took over:

- **G4 executed by the orchestrator:** fresh clone of branch HEAD (`32dd138`) + the 3 delta files
  copied byte-identical (verified with `diff -q`), clean checkout (no `.build`, no `bridge/.venv`,
  no generated xcodeproj) → `bash scripts/merge-check.sh` → **ALL STEPS PASS,
  G4_MERGE_CHECK_EXIT=0** (full output in `g4-independent.log`, 10,265 lines).
- This README finalized by the orchestrator; gates G1–G4 as recorded above (G3 = agent run,
  G4 = orchestrator run). DEV-13 recorded by the orchestrator (approved).
- Commit: `merge(P9-T2)` — scripts/merge-check.sh + bridge/pyproject.toml +
  .github/workflows/swift-ci.yml + this evidence dir. Hosted CI stays PENDING per R1.
