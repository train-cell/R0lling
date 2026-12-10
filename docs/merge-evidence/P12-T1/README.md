# Evidence — P12-T1 · Bridge HTTP/WS pentest

- **Status:** DONE
- **Agent / Role:** PENTESTER sub-agent (R13: attack & find only — NO fixes; fixes land in P12-T6)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, security_reviewer, security_scan, deep_code_analysis, doubt-driven-development]
- **Owned Paths Touched:** `docs/merge-evidence/P12-T1/**` ONLY (R12) — verified: no source files modified
- **Commit Hash (local):** N/A (R1: sub-agent never commits; orchestrator owns ledger/commits)

## Contract (plan §8 P12-T1)
- **Goal:** Έλεγχος της επιφάνειας του Python bridge.
- **Checklist (16 items):** auth bypass · token leak (logs/timing/errors) · Host/Origin validation · CSWSH · path traversal `/files/{filename}` · upload size/format bombs (PIL decompression) · malformed JSON/depth · WS flood · slowloris · temp file race/symlink · TTL cleanup · MIME sniffing · error verbosity · plaintext `ws://` + bearer · Tailscale serve exposure · default configs.
- **Accept:** Κάθε test: exploit attempt + result + severity· Critical/High απαγορεύουν release. → **MET** (report.md §1: 16/16, zero Critical/High).
- **P11-T2 retests:** F-1 · F-2 · F-3 · F-4 · F-6 · F-11 + H-1 → **all CONFIRMED** (report.md §2).

## R14 discipline (verified)
- Disposable instances ONLY: :18801/:18803/:18805 bridges + :18802/:18804/:18806 mock Hermesses, dummy tokens via env (live token file never read).
- Live bridge :18790 (PID 935) NEVER touched — LISTEN verified pre-attack and post-cleanup (`cleanup.log`).
- Every instance killed; ports 18801–18806 verified FREE after; no stray processes; my temp dirs self-cleaned (one probe-crash leftover identified by content + removed).

## Gates
- **G1 Contract:** pass — this README created IN_PROGRESS before any attack work (DEV-9 lesson applied)
- **G2 TDD:** n/a — pentest task, no code change (R13)
- **G3 Checklist coverage:** pass — 16/16 items attempt+result+severity (`report.md` §1), zero unattempted
- **G4 Independent:** pass — `g4_reverify.py` re-ran 5 attack classes fresh (different script/port 18803/token), exit 0 logged (`g4-independent.log`)
- **G5 Adversarial:** n/a — this task IS the adversarial review

## Deliverables (this folder)
- `report.md` — FINAL REPORT: 16-item verdict table · P11-T2 retest confirmations · new findings NF-1…NF-5 · top-3 attacks with repros · bounds · cleanup verification · commands+exit codes · P12-T6 handoff
- `static_review.md` — items 14/15/16 + race/timing/error-verbosity static analysis
- Attack scripts: `attack_http.py` (65 probes) · `attack_ws.py` (17) · `attack_uploads.py` (9 + H-1) · `attack_slowloris.py` · `attack_files_ttl.py` (live orphan) · `attack_symlink_demo.py` · `diag_traversal.py`
- Retest: `retest_p11t2.py` (R1–R4) · G4: `g4_reverify.py`
- Harness: `launch_all.sh` · `kill_all.sh` · `mock_hermes.py` (P10-T7 pattern copy) · `stub_audio_worker.py` · `gen_fixtures.py` + `fixtures/` (bomb_30mp/56mp PNGs) · `ttl-instance/` (byte-identical server.py copy + stub worker, sha256-verified)
- Logs: `attack-http-run1.log` · `attack-ws-run1.log` · `attack-uploads-run1.log` · `attack-slowloris-run1.log` · `retest-p11t2-run1.log` · `attack-files-ttl-run1.log` · `attack-symlink-demo.log` · `diag-traversal.log` · `g4-independent.log` · `cleanup.log` · `run-*.log` (instance logs)

## Results summary
- **Zero Critical · Zero High** (release gate satisfied). Medium: F-1 orphan WAVs (confirmed ×3 incl. LIVE), H-1/NF-2 upload memory amplification (+376MB from 111KB), F-14/A3 plaintext default (documented accepted-risk). Low: F-2/F-3/F-4/F-6/F-11 (all confirmed), NF-1 WS RecursionError, slowloris no-timeout, CSP unsafe-inline. Info: NF-3/NF-4, symlink threat-model-bounded note.
- **Secure (no finding):** auth bypass (all variants rejected), CSWSH (origin gate pre-auth), path traversal (triple mechanism), MIME headers, malformed-JSON HTTP handling.

## Notes / Deviations
- See `report.md` §9 (gate interpretation per dispatch; 2 probe-harness iterations; symlink false-negative fix; PD-1-class IPs/paths in instance logs flagged for push-gate P13-T4; report itself masked per R7).
- No blockers (R11 not triggered — max 2 correction iterations, all probe-side).