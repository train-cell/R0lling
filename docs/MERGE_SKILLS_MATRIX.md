# MERGE SKILLS MATRIX — ROLLING-VISION-MERGE

> Κανόνας R2/plan §5: κάθε agent (orchestrator ή sub-agent) δηλώνει SKILLS στην αρχή του handoff και τα φορτώνει πριν ξεκινήσει.
> Canonical path: `~/.claude/skills/<skill-id>/SKILL.md`
> Verification: κάθε path ελέγχθηκε με `ls` στις 2026-12-08 — **36/36 υπάρχουν** (βλ. §4).

---

## 1. Core mandatory set (όλα τα tasks)

| # | Skill ID | Canonical path |
|---|---|---|
| 1 | `using-superpowers` | `~/.claude/skills/using-superpowers/SKILL.md` |
| 2 | `search_first` | `~/.claude/skills/search_first/SKILL.md` |
| 3 | `verification_loop` | `~/.claude/skills/verification_loop/SKILL.md` |
| 4 | `verification-before-completion` | `~/.claude/skills/verification-before-completion/SKILL.md` |
| 5 | `andrej_karpathy_skills` | `~/.claude/skills/andrej_karpathy_skills/SKILL.md` |
| 6 | `incremental-implementation` | `~/.claude/skills/incremental-implementation/SKILL.md` |
| 7 | `systematic-debugging` | `~/.claude/skills/systematic-debugging/SKILL.md` |
| 8 | `git_workflow` (local-only) | `~/.claude/skills/git_workflow/SKILL.md` |
| 9 | `session_handoff` | `~/.claude/skills/session_handoff/SKILL.md` |

## 2. Per-phase minimal extra sets (plan §5 table)

| Φάση | Επιπλέον HQ skills (canonical path suffix) |
|---|---|
| P0 | `repo_scan`, `writing-plans` |
| P1 | `architect`, `documentation_lookup` |
| P2 | `tdd_guide`, `test-driven-development`, `cv_safe-refactor`, `code_reviewer` |
| P3 | `tdd_guide`, `webapp_reviewer`, `systematic-debugging` |
| P4 | `tdd_guide`, `benchmark_methodology`, `systematic-debugging` |
| P5 | `tdd_guide`, `api_design`, `security_reviewer` |
| P6 | `uiux`, `better-interface`, `a11y`, `webapp_reviewer` |
| P7 | `tdd_guide`, `cv_migration`, `verification_loop` |
| P8 | `prompt_engineer`, `eval_harness`, `security_reviewer` |
| P9 | `doc_updater`, `ci-cd-and-automation`, `repo_scan` |
| P10 | `e2e_tester`, `benchmark_methodology`, `a11y`, `godmode_audit` |
| P11 | `security_reviewer`, `security_scan`, `deep_code_analysis`, `doubt-driven-development` |
| P12 | `security_reviewer`, `security_scan`, `godmode_audit`, `webapp_reviewer` |
| P13 | `godmode_audit`, `release_manager`, `continuous_learning_v2` |

## 3. Full canonical path list (ανά φάση)

| Φάση | Canonical paths |
|---|---|
| P0 | `~/.claude/skills/repo_scan/SKILL.md`, `~/.claude/skills/writing-plans/SKILL.md` |
| P1 | `~/.claude/skills/architect/SKILL.md`, `~/.claude/skills/documentation_lookup/SKILL.md` |
| P2 | `~/.claude/skills/tdd_guide/SKILL.md`, `~/.claude/skills/test-driven-development/SKILL.md`, `~/.claude/skills/cv_safe-refactor/SKILL.md`, `~/.claude/skills/code_reviewer/SKILL.md` |
| P3 | `~/.claude/skills/tdd_guide/SKILL.md`, `~/.claude/skills/webapp_reviewer/SKILL.md`, `~/.claude/skills/systematic-debugging/SKILL.md` |
| P4 | `~/.claude/skills/tdd_guide/SKILL.md`, `~/.claude/skills/benchmark_methodology/SKILL.md`, `~/.claude/skills/systematic-debugging/SKILL.md` |
| P5 | `~/.claude/skills/tdd_guide/SKILL.md`, `~/.claude/skills/api_design/SKILL.md`, `~/.claude/skills/security_reviewer/SKILL.md` |
| P6 | `~/.claude/skills/uiux/SKILL.md`, `~/.claude/skills/better-interface/SKILL.md`, `~/.claude/skills/a11y/SKILL.md`, `~/.claude/skills/webapp_reviewer/SKILL.md` |
| P7 | `~/.claude/skills/tdd_guide/SKILL.md`, `~/.claude/skills/cv_migration/SKILL.md`, `~/.claude/skills/verification_loop/SKILL.md` |
| P8 | `~/.claude/skills/prompt_engineer/SKILL.md`, `~/.claude/skills/eval_harness/SKILL.md`, `~/.claude/skills/security_reviewer/SKILL.md` |
| P9 | `~/.claude/skills/doc_updater/SKILL.md`, `~/.claude/skills/ci-cd-and-automation/SKILL.md`, `~/.claude/skills/repo_scan/SKILL.md` |
| P10 | `~/.claude/skills/e2e_tester/SKILL.md`, `~/.claude/skills/benchmark_methodology/SKILL.md`, `~/.claude/skills/a11y/SKILL.md`, `~/.claude/skills/godmode_audit/SKILL.md` |
| P11 | `~/.claude/skills/security_reviewer/SKILL.md`, `~/.claude/skills/security_scan/SKILL.md`, `~/.claude/skills/deep_code_analysis/SKILL.md`, `~/.claude/skills/doubt-driven-development/SKILL.md` |
| P12 | `~/.claude/skills/security_reviewer/SKILL.md`, `~/.claude/skills/security_scan/SKILL.md`, `~/.claude/skills/godmode_audit/SKILL.md`, `~/.claude/skills/webapp_reviewer/SKILL.md` |
| P13 | `~/.claude/skills/godmode_audit/SKILL.md`, `~/.claude/skills/release_manager/SKILL.md`, `~/.claude/skills/continuous_learning_v2/SKILL.md` |

## 4. Verification (ls) — 2026-12-08

- Core mandatory set: 9/9 υπάρχουν.
- Per-phase extras (unique): `repo_scan`, `writing-plans`, `architect`, `documentation_lookup`, `tdd_guide`, `test-driven-development`, `cv_safe-refactor`, `code_reviewer`, `webapp_reviewer`, `benchmark_methodology`, `api_design`, `security_reviewer`, `uiux`, `better-interface`, `a11y`, `cv_migration`, `prompt_engineer`, `eval_harness`, `doc_updater`, `ci-cd-and-automation`, `e2e_tester`, `godmode_audit`, `security_scan`, `deep_code_analysis`, `doubt-driven-development`, `release_manager`, `continuous_learning_v2` — **27/27 υπάρχουν**.
- Σύνολο unique skills: **36/36** (core 9 + extras 27).
- Missing: **κανένα**.
- Επαλήθευση επαναλαμβάνεται από τον κάτοχο του P0-T3 (2026-12-08, μετά τη βραχεία διακοπή του προηγούμενου agent): 36/36 unique paths `ls` OK — details στο `docs/merge-evidence/P0-T3/README.md`.

## 5. Notes

- `systematic-debugging` (core) εμφανίζεται επίσης ως extra σε P3/P4 — counting once.
- `verification_loop` (core) εμφανίζεται επίσης ως extra σε P7 — counting once.
- `repo_scan` (P0) εμφανίζεται επίσης ως extra σε P9 — counting once.
- `security_reviewer` (P5/P8/P11/P12) — counting once.
- `webapp_reviewer` (P3/P6/P12) — counting once.
- `benchmark_methodology` (P4/P10) — counting once.
- `a11y` (P6/P10) — counting once.
- `godmode_audit` (P10/P12/P13) — counting once.
- `tdd_guide` (P2/P3/P4/P5/P7) — counting once.
- `cv_safe-refactor` (P2) είναι ο canonical id του plan §5· το HQ catalog έχει `cv_safe-refactor` (όχι `safe-refactor`).
