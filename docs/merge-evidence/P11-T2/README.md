# Evidence — P11-T2 · Adversarial code review

- **Status:** DONE
- **Agent / Role:** sub-agent — RED-TEAM independent reviewer (R13: findings only, no fixes)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, security_reviewer, security_scan, deep_code_analysis, doubt-driven-development]
- **Owned Paths Touched:** docs/merge-evidence/P11-T2/** (report + probe scripts only)
- **Commit Hash (local):** N/A (sub-agent never commits — R1/R5)
- **Base:** branch `merge/vision-bridge` @ `8e6fefb` (P10-T4 committed; suite 870/870 green per dispatch)

## Scope (per dispatch + plan §8 P11-T2)

- `Sources/RollingCaptureKit/**` — Transport (VisionBridgeClient/Transport/Pairing), DAT (CaptureLifecycle/RayBanManager), Camera (CaptureSourceCoordinator/CameraManager), Audio/*, Configuration/CaptureSettingsStore, Modes/*
- `Sources/R0lling/AI/**` — AIRouter+policy, connectors, redactor, retry
- `bridge/server.py`, `bridge/audio_worker.py`
- `Apps/R0llingApp/Info.plist`

Checklist: auth (constant-time compare? rate limiter?), origin checks (WS Origin/Host, CSRF-ish), file handling (`/files/{filename}` traversal, symlink races, temp perms/TTL), concurrency (actor isolation, MainActor, data races), retain cycles, token handling (Keychain-only? leaks in logs/errors/URLs?), error paths (fail-closed? typed errors? silent catches?).

## Gates
- **G1 Contract:** pass (this README, IN_PROGRESS first — kept from interrupted run)
- **G2 TDD:** n/a (review task — no code changes)
- **G3 Regression:** n/a (no source modified; suite state inherited 870/870 @ 8e6fefb; bridge pytest re-run fresh 10/10 exit 0 in both sessions)
- **G4 Independent Check:** pass — fresh probes in this dir, disposable bridge ports :18800-range with dummy tokens (R14), G4 re-attempt ≥3 findings with different invocation, exit codes logged in `g4-independent.log` (resume session re-ran p1b/p2/p3 fresh: exit 0 ×3)
- **G5 Adversarial:** this task IS the adversarial review → `g5-review.md` (findings register)

## Findings summary (full detail in g5-review.md)
- Critical 0 · High 0 · Medium 1 (F-1 orphaned ephemeral TTS files — REPRO'D ×2+fresh) · Low 13 (F-2…F-13, F-15) · Info 1 (F-14 documented design) · Hypotheses 2 (H-1/H-2, labeled not repro'd).
- No Critical/High without repro (zero Critical/High exist). F-15 added by resume-session independent pass (error path, currently unreachable `.gateway` mode).

## Commands Run (resume session; full list incl. interrupted run in g4-independent.log)
1. `bridge/.venv/bin/python -m pytest test_bridge.py -q` (cwd bridge/) → exit 0 (10/10)
2. `bridge/.venv/bin/python docs/merge-evidence/P11-T2/probes/p1b_handler_level.py` → exit 0 (F-1 CONFIRMED)
3. `bridge/.venv/bin/python docs/merge-evidence/P11-T2/probes/p2_auth_origin_matrix.py` → exit 0 (27/27 expectations)
4. `bash docs/merge-evidence/P11-T2/probes/p3_g4_live_curl.sh` → exit 0 (live :18804, F-6 CONFIRMED)
5. `lsof -nP -iTCP:18802 -iTCP:18804` → exit 1 (no matches; ports free) · `rm -f /tmp/p11t2_p3_server.log /tmp/p11t2_big.bin` → exit 0
6. `git diff --stat 8e6fefb..HEAD -- Sources bridge Apps/R0llingApp/Info.plist` → empty (review base valid at finalization)

## Files
- `README.md` — this file
- `g5-review.md` — findings register (severity × count, top-3 full repro, verified-mitigated list, resume-session audit)
- `g4-independent.log` — probe commands + exit codes (both sessions)
- `probes/` — probe scripts (disposable instances, dummy tokens only)

## Notes / Deviations
- R14: disposable bridge ports :18800-range, never :18790; dummy tokens only; instances killed after probes.
- R7: any token/secret observed in probe output redacted as `[REDACTED]`; all probe tokens are dummy values; real token file never read.
- R10: `~/vision-bridge` and Downloads plan read-only oracle.
- R13: findings only — no source file modified (verified: `git status` clean for Sources/bridge/Apps/Tests except pre-existing untracked build dirs).
- Cross-task flag (orchestrator): orphaned P11-T4 disposable proxy (PID 5884) bound :18801 since 16:11 — left untouched per R12; P11-T4 owner should reap it.
- No deviations from plan (no MERGE_DEVIATIONS.md entry needed; owned paths respected, no source touched).