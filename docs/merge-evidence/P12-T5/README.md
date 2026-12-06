# Evidence — P12-T5 · Data-at-rest pentest

- **Status:** DONE
- **Agent / Role:** PENTESTER sub-agent (R13: attack & find ONLY — no fixes; fixes → P12-T6)
- **Skills Loaded (R2):** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, security_reviewer, security_scan, deep_code_analysis, doubt-driven-development
- **Owned Paths Touched:** docs/merge-evidence/P12-T5/** ONLY (R12). Zero source files modified (R13) — git status verified.
- **Commit Hash (local):** N/A (R1 — no commits by sub-agents)

## Contract (plan §8 P12-T5)
Checklist: **plaintext backup · Obsidian export · Keychain items · file protection · logs/temp files · deletion/zeroization limits**.
Method (VM-feasible, DEV-3): sim-container inspection (P12-T2 pattern) with seeded data
(P7-T1/P7-T3 probe patterns: journal entry + media + backup bundle), bundle tamper/restore
re-run (P7-T4 corruption coverage), Keychain enumeration attempt or documented method-limit,
bridge-side temp TTL/orphan state re-confirm (F-1), source audit of delete/zeroization paths.
Accept: every item attempted with verdict + severity (Critical/High forbid release); zero unattempted.

## Gates
- **G1 Contract:** pass (this README IN_PROGRESS before any probe execution; finalized here)
- **G2 TDD:** n/a (red-team task — no production code changes)
- **G3 Regression:** pass — 6/6 checklist items attempted with verdict+severity, zero unattempted (`g3-checklist.log`); suite state 898/898 green at dispatch, untouched
- **G4 Independent:** pass — FIVE fresh re-runs with different seed data/ports/instances (`g4-independent.log`): new tamper probe (unique fixtures), new delete probe, fresh disposable sim BD9A02D8…, F-1 re-confirm on :18811, P7-T4 probe fresh recompile+run — all exit 0
- **G5 Adversarial:** n/a (this task IS the adversarial review)

## Result summary
Zero Critical · Zero High · One new Low (**F-P12T5-1**: backup-bundle integrity — same-size media
tamper + manifest content injection silently accepted; F-P7T4-1 upgraded from documented limit to
demonstrated exploit) · Carried re-confirms: F-1 Medium OPEN (fresh repro), F-P11T4-5 Low
runtime-confirmed (plaintext journal/media/bundle, backup-included), F-P12T2-2 Low OPEN + extended
(CameraManager:243). Deletion/zeroization = unlink-only (expected iOS behavior, INFO).
Full detail: `report.md`.

## Files
- `report.md` — final report (verdict table, top-3 findings + repros, method limits, cleanup)
- `g3-checklist.log` — per-item attempt/observed/severity
- `g4-independent.log` — five fresh re-runs with exit codes
- `p12t5-data-at-rest-probe.swift` — seed/bundle/tamper/delete probe (source)
- `p12t5_f1_reconfirm.py` — F-1 fresh re-confirm probe (source)
- `probe-run-{seed,bundle,tamper,delete}.log`, `probe-compile.log` — probe outputs
- `sim-container-scan.log` — fresh + seeded container inspection (P12-T2 pattern)
- `p7t4-rerun-{stage,verify}.log`, `g4-f1-reconfirm.log` — re-run outputs

## Notes / Deviations
- DEV-1 applied (DEVELOPER_DIR for all swift/xcrun commands); DEV-3 applied (VM-only; physical
  device PROHIBITED and untouched). No new deviations. R14: disposable port :18811 only; live
  bridge :18790 (PID 935) never contacted — verified before/after. R7: dummy tokens only, no
  secrets/IPs in outputs. R11 not triggered (no blocked.md).