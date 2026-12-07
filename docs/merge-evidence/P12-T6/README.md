# Evidence — P12-T6 · Remediation, re-test & closure

- **Status:** DONE
- **Agent / Role:** REMEDIATION implementer + closure author sub-agent (orchestrator + 1 agent policy)
- **Skills Loaded (R2):** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, security_reviewer, security_scan, tdd_guide
- **Branch / base:** `merge/vision-bridge` @ `59a2e24` (suite 898/898 green at dispatch; P12-T1..T5 pentests committed)
- **Owned Paths Touched (R12):** bridge/server.py · bridge/audio_worker.py (only if a fix lands there) · Sources/RollingCaptureKit/Session/CaptureSessionViewModel.swift (pairing consumer for F-P12T2-1; dispatch named it "UI/Capture/CaptureSessionViewModel.swift" — actual home of `applyPairingURL` is RollingCaptureKit/Session) · Sources/RollingCaptureKit/Camera/CameraManager.swift (print leak; dispatch named "R0lling/Glasses/CameraManager.swift" — actual home) · Sources/R0lling/Persistence/BackupRestoreEngine.swift (+ manifest code, F-P12T5-1) · Tests/R0llingTests/P12T6RemediationTests.swift (NEW) · bridge/test_remediation.py (NEW) · docs/PRIVACY-SECURITY.md · docs/MERGE_THREAT_MODEL.md (doc-only) · docs/MERGE_PENTEST_REPORT.md (NEW closure report) · README.md (F-14 risk note) · docs/merge-evidence/P12-T6/**
- **Commit Hash (local):** N/A — R1: NO commits/push/state-changing git by sub-agents

## Scope (CONTINUITY.md §P12-T6 backlog + dispatch)

| Finding | Sev | Action |
|---|---|---|
| F-P12T2-1 (pairing host-policy bypass, Session double-consumer) | **HIGH** | gate `applyPairingURL` with the pairing parser/host policy + characterization test; retest probe flips to REJECTED |
| F-P12T3-4 (static non-expiring bridge token) | Medium | bridge token TTL + rotation (`--token-ttl`, `--token-path`); client 401 behavior already correct (no silent loop — P5-T4 design, verified read-only); retest replay fails post-expiry |
| F-1 (expired /files pop-without-unlink orphans) | Medium | unlink-before-pop in `handle_file`; retest TTL probe shows no orphan |
| NF-2/H-1 (PIL warning-zone decode amplification) | Medium | hard 25MP pixel cap reject-before-decode in `process_image_bytes`; retest H-1 probe shows capped RSS |
| F-P12T5-1 (backup manifest unauthenticated trust root) | Medium (dispatch) / Low (P12-T5 rating) | manifest v2: per-file SHA-256 + device-bound HMAC sidecar; restore FAILS CLOSED on same-size tamper + content injection; v1 read-compat (warn-if-absent); retest T1/T3 flip to rejected |
| F-P12T2-2 (print() leaks) | Low | fix owned instances: CaptureSessionViewModel:587 full-text + CameraManager:243 QR/barcode → os_log `.private`; VisionBridgeClient:341/:384 NOT owned → residual doc |
| P11-T2 F-2/F-3/F-4/F-6/F-11 | Low | bridge/server.py: /health trim (dual-mode), limiter fairness (correct-token bypass + LRU eviction), WS conn+msg caps, access-log token redaction, origin port pinning |
| F-P12T3-1/2/3 | Low | T3-1 pinning posture → threat-model doc; T3-2 /health-tailnet part covered by F-2 trim, script token→stdout NOT owned → residual doc; T3-3 backoff jitter NOT owned (Transport) → residual doc |
| F-15 (REST branch error surface) | Low | VisionBridgeClient.swift NOT owned → static review + residual doc (unreachable: mode pinned .channel) |
| F-14 (plaintext ws+bearer LAN) | Info | USER ACCEPTED-RISK — documentation-only (PRIVACY-SECURITY.md + README risk note) |
| F-P11T4-3 (bridge→Hermes unredacted) | Low/Info | doc-only: MERGE_THREAT_MODEL.md update |
| F-P12T4-3 (P8-T2 honest-table staleness) | Info | doc-only: correction folded into threat-model docs pass |
| PRESERVE | — | no offline cache (F-P12T3-5) · no retry storm on bad token (F-P12T3-6) — positive controls, do not regress |

## Gates
- **G1 Contract:** pass (this README created IN_PROGRESS before any code change)
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — 6 Swift reds + 12 bridge reds observed pre-fix; green per fix
- **G3 Regression:** pass (`logs/g3-regression.log`) — Swift 908/908 (both bundles) + 5 guards exit 0 + bridge pytest 24/24 + sim build exit 0
- **G4 Independent (retest matrix):** pass (`g4-independent.log`) — 6 probe runs, all exit 0, original pentest mechanics on disposable :1886x
- **G5 Adversarial:** pass (`g5-review.md`) — self adversarial pass; 2 self-found issues fixed + pinned

## Commands Run (key ones, with exit codes)
1. `swift test --scratch-path .build-p12t6 --filter P12T6RemediationTests` → RED run (6 failed/2 guards) exit≠0; GREEN runs exit 0 (`logs/g2-red-swift-run1.log`, `logs/g2-green-swift-run{2,3,4}.log`)
2. `(cd bridge && .venv/bin/python -m pytest -q test_remediation.py)` → RED run 12 failed/1 control exit≠0; GREEN `test_bridge.py test_remediation.py` → 24 passed exit 0 (`logs/g2-red-pytest-run1.log`, `logs/g2-green-pytest-run{1,2,3}.log`)
3. `swift test --scratch-path .build-p12t6` (full) → **908/908 exit 0** (`logs/g3-swift-test-full.log`)
4. `verification/verify_{all_subsystems,theme_apple_meta_compliance,assistant_chat_context,transcript_keyword_tagging,ui_source_contracts}.py` → **exit 0 ×5** (`logs/g3-regression.log` §2)
5. `xcodegen generate && xcodebuild build -scheme R0llingApp -destination 'generic/platform=iOS Simulator' BUILD_DIR=Apps/R0llingApp/build-sim-p12t6` → **exit 0** (`logs/g3-sim-build.log`)
6. `bash probes/launch_p12t6.sh` → exit 0 (`logs/g4-launch.log`)
7. `xcrun swiftc … retest_pairing_gate.swift / retest_tamper.swift` (vs .build-p12t6 libs) → exit 0 ×2
8. `/tmp/retest-pairing-gate` → **13/13 exit 0**; `/tmp/retest-tamper` → **11/11 exit 0** (`logs/g4-retest-{pairing-gate,tamper}.log`)
9. `probes/retest_low_batch.py` → **12/12 exit 0**; `retest_uploads.py --bridge-pid <pid>` → **4/4 exit 0**; `retest_replay_expiry.py` → **10/10 exit 0**; `retest_ttl_orphan.py` → **exit 0** (`logs/g4-retest-*-final.log`)
10. `bash probes/kill_p12t6.sh` → ports 18861-18865 FREE; no strays; :18790 PID 935 LISTEN (`logs/cleanup.log`)
All swift/xcodebuild-family commands with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer` (DEV-1).

## Notes / Deviations
- R14: disposable instances on :18861-:18865 only; live bridge :18790 (PID 935) NEVER touched (verified LISTEN pre-work, mid-run, post-cleanup).
- R7: all tokens in this task are dummies; host IPs masked in any saved output (bridge startup banners carry the LAN IP — PD-1 class, same as P12-T1/T3 precedent; logs preserved unmodified as evidence).
- R13 note: this agent IS the designated remediation implementer (fixes authorized); original pentest probes are re-run as the independent retest (G4) per dispatch.
- Path corrections vs dispatch (mechanical, same intent): `applyPairingURL` lives in `Sources/RollingCaptureKit/Session/CaptureSessionViewModel.swift` (dispatch named UI/Capture); CameraManager lives in `Sources/RollingCaptureKit/Camera/CameraManager.swift` (dispatch named R0lling/Glasses). Both are the files the dispatch intended (the pairing consumer + the QR/barcode print leak).
- Documented behavior-contract changes: `test_bridge.py` /health assertion (F-2 trim) + `BackupRestoreTests` traversal test now exercises the v1 read-compat path (v2 hand-edits are rejected at the integrity layer) — details in `docs/MERGE_PENTEST_REPORT.md` §4.
- G5 self-review found + fixed 2 issues in my own fixes (token-file mode on O_TRUNC rotation; WS counter leak on prepare() failure) — `g5-review.md`.
