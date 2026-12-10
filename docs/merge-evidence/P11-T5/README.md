# Evidence — P11-T5 · Supply chain & secrets

- **Status:** DONE
- **Agent / Role:** sub-agent — RED-TEAM reviewer (R13: finds only, fixes NOT applied)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, security_reviewer, security_scan, deep_code_analysis, doubt-driven-development]
- **Owned Paths Touched:** docs/merge-evidence/P11-T5/** (R12 — verified: no other file created/modified)
- **Commit Hash (local):** N/A (sub-agent — no commits, R1/R5; orchestrator owns ledger/commit)

## Contract (plan §8 P11-T5)
- **Goal:** Καθαρές εξαρτήσεις.
- **Checks:** DAT package pin · Python deps · licenses · `git grep` secrets · history scan · pip-audit/npm audit.
- **Accept:** Μηδέν μυστικά· κάθε vulnerable dependency είτε fixed είτε accepted με αιτιολόγηση.
- **Depends:** P9-T3 = DONE (ledger verified) ✓

## Gates
- **G1 Contract:** pass — this README created IN_PROGRESS before any check ran (DEV-9 lesson applied).
- **G2 TDD:** n/a — audit/docs task, no behavior change.
- **G3 Contract verdicts:** pass (`g3-contract-checks.log`) — 7/7 checks have verdicts:
  DAT pin PASS (L-1 doc drift, L-2 gitignore gap) · Python deps PASS (pip-audit clean, 63 pkgs) ·
  Licenses PASS (I-1 package.json ISC stub) · tree secrets PASS (zero real) · history scan PASS
  (119 revs + 1,593 blobs, zero real) · npm audit N/A (zero-dep stub, ENOLOCK documented) ·
  LAN-IP disposition rendered (acceptable-local / must-redact-before-public-push).
- **G4 Independent:** pass (`g4-independent.log`) — 3 fresh methods: RUN-1 SET-B full-history
  (different pattern set) · RUN-2 all-object blob scan incl. unreachable objects (cross-line
  capable) · RUN-3 SET-A on branch-only 60-rev range + fixed A5 full-history re-run.
  Two method gaps found & closed: macOS git grep `\b` false negative; line-based scan vs
  cross-line patterns. All hits triaged: dummy fixtures / code-syntax FPs only.
- **G5 Adversarial:** n/a — this task IS the red-team review.

## Findings (R13: for P11-T6 backlog / other-agent fixes)
| ID | Sev | Finding | Location |
|---|---|---|---|
| L-1 | Low | Stale "DAT 1.0.1" prose + removed-CrashReporting-key description in legacy docs (pins themselves correct+guarded) | docs/SETUP_META.md:14,16,28 · CAPABILITY_MATRIX.md:14 · DECISIONS.md:31,38 · GOAL_100_FEATURE_MATRIX.md:50,358 · GOAL_100_PROGRESS.md:68 · IMPLEMENTATION_STATUS.md:90,180 |
| L-2 | Low | `.iso-*` / `.build-p*` / `build-sim-*` dirs untracked but NOT gitignored — `git add -A` would commit them (contain stale 1.0.1 refs) | .gitignore (only `.build/` ignored) |
| I-1 | Info | package.json license "ISC" vs repo MIT (zero-dep stub) | package.json:8 |
| I-2 | Info | ATTRIBUTION.md "byte-identical except redactions" wording doesn't cover DEV-13 pyproject packaging addition (documented in MERGE_DEVIATIONS.md; notices intact) | docs/ATTRIBUTION.md §1 |
| PD-1 | Personal-data (R17) | Host LAN IPs (2 distinct, masked) in P2-T1/P4-T4 redaction notes + P8-T3/P11-T3 runtime bridge logs; third distinct 192.168.1.[REDACTED]-class IP in docs/tests (host status unverified); /Users paths in 146 files. Orchestrator recon correction: P5-T2/T3 have ONLY synthetic fixture IPs | secrets-scan-summary.md §2–3 (file:line pointers) |

**PD-1 disposition (feeds P11-T6 + P13-T4):** acceptable for local/private repo; MUST redact
tree + rewrite history (filter-repo/BFG, user approval per R17) before any public push.
6-point P13-T4 checklist in secrets-scan-summary.md §3.

## Dependency advisory summary
pip-audit 2.10.1 / OSV (2026-12-09), 63 pinned deps incl. all 6 named: aiohttp 3.14.5,
pillow 13.0.0, PyYAML 6.0.4, soundfile 0.14.0, mlx 0.32.5, mlx-audio 0.6.10 →
**"No known vulnerabilities found"** (exit 0). No fix/accept decisions needed.
Info: `>=` floors without lockfile → future-install drift possible (optional hardening note).

## Commands Run (key; full list with exit codes in g3/g4 logs)
1. `git rev-list --all | wc -l` → 119 · exit 0
2. `git grep -n "1\.0\.1" -- Package.swift Package.resolved` → exit 1 (clean)
3. `python3 docs/merge-evidence/P11-T5/secrets_scan.py A` → harness exit 0 (A1/A2/A4 clean; A3/A6/A7 triaged)
4. `python3 docs/merge-evidence/P11-T5/secrets_scan.py B` → harness exit 0 (B1/B2/B3 clean; B4/B5 triaged)
5. All-object blob scan (python, 1,593 blobs, 8 patterns) → exit 0; 24 hits all triaged FP/dummy
6. `git grep … $(git rev-list origin/main..HEAD)` A1/A2/A4 → exit 1 clean; A7 → 55 dummy lines
7. `pip-audit -r docs/merge-evidence/P11-T5/requirements-audit-freeze.txt --strict` → exit 0, no vulns
8. `npm audit` → exit 1 ENOLOCK (zero-dep stub — documented N/A)
9. `cmp UPSTREAM-LICENSE-VISIONCLAUDE.txt ~/vision-bridge/UPSTREAM-LICENSE-VISIONCLAUDE.txt` → byte-identical · exit 0
10. bridge/ vs oracle cmp ×7 → 5 identical, 2 diffs explained (redaction + DEV-13)

## Notes / Deviations
- Disposable pip-audit venv created OUTSIDE the repo (P9-T3 precedent) to avoid polluting the
  evidence folder with venv files; only its input (requirements-audit-freeze.txt) + results kept here.
- Raw scan outputs (with unmasked triage previews, used for dummy-vs-real classification only)
  lived in a disposable temp dir outside the repo; nothing unmasked was stored in-repo (R7).
  Exception (documented): the two `cmp` repro commands keep the oracle path `/Users/[username]/vision-bridge/…`
  verbatim for R9 reproducibility — consistent with existing repo convention (MERGE_AGENT_PROTOCOL.md
  R10, MERGE_DEVIATIONS.md); P13-T4's uniform path scrub covers all instances including these.
- Swift suite NOT re-run (870/870 green at HEAD per orchestrator recon; DAT guard assertions
  independently re-verified statically instead — see g3 log CHECK 1.4).
- No deviation from plan scope; no files outside docs/merge-evidence/P11-T5/** touched (R12).