# Evidence — P12-T2 · iOS app pentest

- **Status:** DONE
- **Agent / Role:** PENTESTER sub-agent (R13: attack & find ONLY — no fixes; fixes → P12-T6)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, security_reviewer, security_scan, deep_code_analysis, doubt-driven-development
- **Owned Paths Touched:** `docs/merge-evidence/P12-T2/**` ONLY (R12; no source modified — R13)
- **Commit Hash (local):** N/A (R1: no commits by this task)

## Contract (plan §8 P12-T2)
Checklist (14 items, each: attempt + result + severity):
URL scheme hijack (`visionbridge://pair`) · token storage (Keychain accessibility) · secrets in
UserDefaults · ATS exceptions · logs (public/private os_log discipline) · background camera/mic ·
app-switcher screenshots · pasteboard · file protection classes · backup exclusion · HealthKit
entitlement · encrypted store capability bypass · time capsule clock manipulation · Shamir shares.

## Gates
- **G1 Contract:** pass (this README opened IN_PROGRESS before work start)
- **G2 TDD:** n/a (pentest task — no behavior change; R13 forbids fixes)
- **G3 Regression:** pass (`g3-checklist.log` — 14/14 items attempted, zero unattempted; fresh re-runs 10/10 + 12/12 + 11/11 + 16/16, all exit 0)
- **G4 Independent:** pass (`g4-independent.log` — 4 fresh re-runs, different probe invocations than predecessors; exit codes logged)
- **G5 Adversarial:** n/a (this task IS the adversarial review)

## Result
**1 High finding (F-P12T2-1: URL scheme hijack → ungated live gateway redirect + persistent
takeover via `CaptureSessionViewModel.applyPairingURL` double consumer — documented handoff
chain P5-T3→P6-T1→P7-T1 unresolved; blocks release per plan §8 → P12-T6).** 1 Low new
(F-P12T2-2 print() log discipline), 2 Info. Zero Critical. Full verdict table + method limits
(ML-1..ML-4) + repros: `report.md`. Runtime container scan: `sim-container-scan.log` (fresh sim
CLEAN; disposable P12T2-probe created+deleted, exit 0 ×2).

## Method (DEV-3: VM-only; physical device PROHIBITED)
1. Source audit (Keychain attrs, UserDefaults writes, ATS plist, os_log privacy, background modes,
   file protection classes, backup exclusion, HealthKit entitlement, Shamir shard handling).
2. Simulator container inspection: build/reuse sim app, boot iPhone 17 sim, install, launch,
   `xcrun simctl get_app_container` → inspect Preferences plists / Documents / tmp. Kill sim after.
3. URL scheme hijack: static routing analysis + Info.plist declarations (headless cannot install a
   competing app — method limit documented).
4. TimeCapsuleEngine / EncryptedDiaryStore / ShamirKeyShardEngine test re-runs (fresh).

## Notes / Deviations
- DEV-1 applies: all xcodebuild/swift commands use `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer`.
- DEV-3 applies: VM-only; infeasible-on-VM slices documented honestly (R9), never faked.
