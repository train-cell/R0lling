# Evidence — P12-T3

- **Status:** DONE
- **Agent / Role:** PENTESTER sub-agent (R13: attack & find ONLY — no fixes; fixes → P12-T6)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, security_reviewer, security_scan, deep_code_analysis, doubt-driven-development]
- **Owned Paths Touched:** docs/merge-evidence/P12-T3/** (report + attack scripts + logs only — zero source modifications, verified via git status)
- **Commit Hash (local):** N/A (R1: sub-agent never commits; orchestrator owns the commit)
- **Branch / base:** `merge/vision-bridge` @ `a97b8c2` (suite 898/898 green at dispatch)
- **Date:** 2026-12-09/10

## Task contract (plan §8 P12-T3 + dispatch)
Goal: Έλεγχος του link iPhone↔bridge και glasses↔iPhone.
Checklist (plan): plaintext WS sniffing · token replay · ARP spoof σε δοκιμαστικό δίκτυο ·
pairing token reuse/expiry · glasses stream interception (όπου εφικτό) · Tailscale ACL assumptions.
Dispatch additions: MITM on LAN path · certificate/pinning posture · hostname/DNS spoofing of the
gateway host · reconnect/backoff abuse (forced disconnect storms) · offline-cache exposure.

## Result summary
**11/11 checklist items attempted (zero unattempted). Zero Critical. Zero new High. ONE Medium
(F-P12T3-4 static non-expiring token). Cross-ref HIGH F-P12T2-1 (P12-T2) remains the release
blocker → P12-T6.** F-14 (plaintext LAN) recorded as accepted with exposure measurements
(quantified, not re-litigated per dispatch). Full detail: `report.md`.

## Gates
- **G1 Contract:** pass — this README created IN_PROGRESS before any attack work (DEV-9 lesson applied)
- **G2 TDD:** n/a — pentest task, no code change (R13 forbids fixes)
- **G3 Checklist coverage:** pass — 11/11 items attempt+result+severity (report.md §1), zero unattempted
- **G4 Independent:** pass — 4 attack classes re-run FRESH on third instance :18821 + fresh token
  TOK_C + new proxy :18823 + new relay :18824 (`g4-independent.log`, exit codes logged);
  G4.4 first attempt invalid (harness token bug) → corrected + valid retry, documented
- **G5 Adversarial:** n/a — this task IS the adversarial review

## Evidence inventory
- `report.md` — FINAL REPORT (verdict table, F-14 measurements, top-3 repros, findings, method limits)
- `static_audit.md` — items 4-8 + ARP (cert/pinning, Tailscale ACL, DNS/hostname, DAT link, ML-A)
- `g4-independent.log` — G4 fresh re-runs (G4.1-G4.4 + retry) with exit codes
- `cleanup.log` — kill verification (ports free, :18790 PID 935 untouched)
- Attack scripts: `attack_replay.py`, `attack_storm.py`, `mitm_proxy.py`, `sniff_relay.py`,
  `victim_client.py`, `mock_hermes.py`, `launch_all.sh`, `g4_launch.sh`, `g4_run.sh`, `kill_all.sh`
- `logs/` — per-run evidence (sniff runs 1-3, mitm runs, replay, storm, G4 logs, bridge logs,
  raw capture `sniff-raw-capture.bin` with dummy tokens only)

## Commands Run (key; full table in report.md §8)
1. `bash launch_all.sh` (2 bridges + 2 mock Hermesses :1881x, dummy tokens) → exit 0
2. sniff relay + victim (item 1, final run3 with WS decoder) → exit 0
3. MITM proxy --tamper + victim / curl HTTP plane (item 4) → exit 0
4. `attack_replay.py` (items 2-3 incl. disposable restart) → exit 0
5. `attack_storm.py` (item 9: S1×20/S2×50/S3×3) → exit 0
6. `tcpdump -i lo0` permission probe (item 11) → BPF Permission denied (ML-A documented)
7. `bash g4_launch.sh` + `bash g4_run.sh` + G4.4-retry → exit 0 ×3
8. `bash kill_all.sh` → exit 0 (all ports FREE; :18790 PID 935 LISTEN verified)
9. `git status` owned-paths check → zero tracked-file modifications

## Notes / Deviations
- No MERGE_DEVIATIONS.md entries needed (no scope/plan deviations; harness fixes within owned paths).
- G4.4 harness bug + fix documented transparently (report.md §10); incidentally re-confirmed F-3
  limiter threshold (12×401→429).
- PD-1 push-gate flag: host LAN IP in 4 bridge startup-banner logs (same class as P12-T1 §9) → P13-T4.
- R7: all tokens dummies; report uses masked previews; raw capture contains fixture data only.