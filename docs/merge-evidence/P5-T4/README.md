# Evidence — P5-T4 · Reconnect / offline / token rotation

- **Status:** DONE
- **Agent / Role:** sub-agent (general local-qwen/qwen4-35b-a3b)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, tdd_guide, api_design, security_reviewer
- **Owned Paths Touched:**
  - `Sources/RollingCaptureKit/Transport/VisionBridgeClient.swift` (MODIFIED, 565 → 626 lines: auth-rejection path `handleAuthRejection` + `onAuthFailure` seam; `updateConfig` credential/gateway diff-supersede; `applyNetworkRecovery` extraction from the pathMonitor handler)
  - `Sources/RollingCaptureKit/Transport/VisionBridgeTransport.swift` (MODIFIED, 157 → 261 lines: `VisionBridgeAuthError` typed error; `authProbeURL` derivation; production -1011 → authenticated /activity probe classification in `URLSessionVisionBridgeTransport`; protocol contract doc updated)
  - `Tests/RollingCaptureKitTests/TransportResilienceTests.swift` (NEW, 649 lines — 21 tests across scenarios a–f + local doubles `ResilienceFakeTransport`/`ResilienceRetryScheduler`)
  - `docs/merge-evidence/P5-T4/**` (this folder: README.md, g2-tdd.log, g3-regression.log, g4-independent.log + g4_client.swift/ws_error_probe.swift probes, g5-review.md, r9-error-shape.log)

  Nothing else touched — `git status --short` scoped to owned paths proves it (foreign R0llingApp.swift/CaptureAssistant* changes belong to the parallel P6-T1 agent; `TransportTests.swift` (P5-T1 committed) READ-ONLY, not edited).
- **Commit Hash (local):** N/A — orchestrator commits (R1). Suggested: `git add Sources/RollingCaptureKit/Transport Tests/RollingCaptureKitTests/TransportResilienceTests.swift docs/merge-evidence/P5-T4`

## Contract (G1)

Master plan §8 P5-T4: "Ορθή συμπεριφορά δικτύου. Wi-Fi ↔ Tailscale ↔ offline· expired token → clear error, όχι silent loop· cancel in-flight." Task scenarios (a)–(f) with TDD red-first fake-transport tests; G3 full suite + 5 guards; G4 independent black-box (bridge-restart + token-mismatch vs REAL server on :18800, DEV-3 manual-switching BLOCKED documented); G5 self adversarial pass.

## What was built (real gaps fixed vs characterized)

**REAL GAPS FIXED (red→green, both proven against pre-P5-T4 behavior):**
1. **(c) Auth silent-loop** — committed code treated EVERY receive failure as a transport failure → infinite backoff retries with a rejected token. Fix: typed `VisionBridgeAuthError.tokenRejected` (transport seam contract) + client `handleAuthRejection` (teardown + shared per-generation dedup + typed `onAuthFailure` callback + static token-free `onError` message, NO reconnect scheduling). Production detection: URLSessionWebSocketTask surfaces the server's pre-upgrade 401 as NSURLErrorDomain -1011 with NO HTTP status in userInfo (R9 evidence: `r9-error-shape.log`, real bridge) → transport confirms with an authenticated GET /activity probe (`authProbeURL` ws→http derivation; only HTTP 401 reclassified; identity-guarded, main-marshalled, 3s timeout).
2. **(d) Rotation not superseding in-flight** — `updateConfig` only swapped config; a session holding the OLD token kept running. Fix: credential/gateway-coordinate diff (token/host/port/TLS) → supersede + fresh reconnect; non-connection settings never churn the socket (updateConfig fires on EVERY config didSet in the Session consumer); manual disconnect wins; cold client does not auto-connect (next explicit connect uses the new token).

**CORRECT-BUT-UNTESTED → CHARACTERIZED (green from start, NOT counted for G2 per protocol §2):** offline pause (`networkSatisfied` guard), backoff schedule through the client path (fail+close dedup → one delay per loss), supersession stale-event drop, deinit transport teardown (no zombie connect after release), rapid-disconnect semantics (onDisconnect per call), isConnected persistence across proactive supersession (oracle parity — handoff note F-P5T4-2), manual-disconnect rotation suppression, cold-client no-auto-connect.

**BEHAVIOR-PRESERVING REFACTOR:** `applyNetworkRecovery()` extracted verbatim from the pathUpdateHandler (3 statements) so tests can drive Wi-Fi↔Tailscale↔offline transitions without NWPathMonitor (DEV-3 substitution seam); handler now delegates.

## Scenario → test mapping (21 tests)

| Scenario | Tests |
|---|---|
| (a) offline→backoff→recovery | A_OfflinePausesReconnectUntilNetworkReturns · A_BackoffScheduleRunsWhileUnreachable_NoTightLoop · A_RecoveryResetsBackoffAndCancelsStalePendingRetry |
| (b) switch mid-session | B_SwitchMidSessionSupersedes_DropsStaleEvents · B_LossThenSwitch_RacesToOneFreshConnect |
| (c) expired/invalid token | C_AuthRejection_TypedError_NoRetryLoop · _DeduplicatedPerGeneration · _StaleAfterManualDisconnect_Ignored · C_AuthErrorMessage_TokenFree · C_AuthProbeURL_Derivation · C_AuthRejection_ThenTokenRotation_Recovers |
| (d) token rotation | D_TokenRotation_SupersedesInFlight_UsesNewToken · _GatewayChange_SupersedesAndReconnectsToNewGateway · _NonConnectionConfigChange_NoSocketChurn · _RotationWhileManualDisconnect_StaysOff · _RotationBeforeFirstConnect_NextConnectUsesNewToken · _RotationCancelsPendingRetry_FreshSchedule |
| (e) cancel/reset rapid fire | E_RapidDisconnect_Idempotent_NoZombieReconnect · E_RapidCancelResetFrames_StateConsistent |
| (f) deinit during backoff | F_DeinitDuringBackoff_CancelsPendingReconnect_NoZombieConnect · F_DeinitWhileConnecting_CancelsTransport |

Full table incl. independent-check column: `g4-independent.log` §G4c.

## Gates
- **G1 Contract:** pass — goal/owned/acceptance from master plan §8 + task prompt; README finalized here (stub opened IN_PROGRESS by orchestrator).
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — RED-A: full test file vs UNCHANGED sources → exit 1 (compile red: `VisionBridgeAuthError`/`onAuthFailure`/`applyNetworkRecovery`/`authProbeURL` absent). RED-B stub phase (API shape, no logic; isolated copy — see Notes): exit 1, **11 assertion-level failures** (all behavior-change tests) + 10 characterization passes. Two test-side fixes during red (iteration 1/3: unguarded `connectCalls[1]` index crashed the runner; iteration 2/3: E_RapidDisconnect expected 5 onDisconnect, committed semantics = 1 session-lost + 5 manual = 6) — product untouched. GREEN: full implementation → **21/21 exit 0**; green-phase batch of 4 test-side fidelity corrections (all diagnosed from failure output; product behavior correct/committed: isConnected-persistence pinned as characterization, C_TypedError restructured to production-faithful handshake shape, fake connect() emulates production teardown-on-supersede, D_GatewayChange port-443 default omission) + 1 compile fix (`NSURLError` enum out of scope under this toolchain → named raw-code constant). R11: no problem hit 3 failed iterations.
- **G3 Regression:** pass (`g3-regression.log`) — MAIN TREE full `swift test --scratch-path .build-p5t4`: **exit 0, 0 failures — RollingCaptureKitTests 282 (baseline 261 + 21 new) + R0llingTests 439 (baseline 402 + parallel-agent P6-T1 additions 37, all green) = 721 total**, both bundle totals captured. 5/5 python guards exit 0 (each separately). Isolated-copy full bundle also green (282 + 402 = 684) as intermediate evidence.
- **G4 Independent Check:** pass (`g4-independent.log`) — (i) bridge-restart black-box: repo bridge on :18800 + dummy token (R14; port verified free before/after, :18790 NEVER touched) + production-path Swift client (`g4_client.swift` linked against `libRollingCaptureKit.a`): connect → kill -9 mid-session (session-lost detected in ~40ms, "Socket is not connected" → transport classification, NO probe) → live backoff 2s/4s/8s observed (committed schedule, no tight loop) → restart → recovery at t=30s; sequence PASS, client exit 0. (ii) token-mismatch battery vs REAL server: wrong-token → 1 typed rejection + 10s silence (> first two backoff delays) = NO retry loop; empty-token → same; correct-token control → connected; battery PASS 3/3, exit 0. (iii) scenario→test mapping table (§G4c). **Manual hardware network switching = BLOCKED per DEV-3** (VM-only policy) — substitutions documented (§G4d), never faked.
- **G5 Adversarial:** pass (`g5-review.md`) — self pass (independent red-team = P11-T2/P12-T1, R13): retry-storm matrix (7 paths bounded/pinned), rotation races (7 orderings safe — probe identity guard, main-queue confinement, token re-check), zombie-timer enumeration (pingTimer/pending-retry/probe session/deinit — all guarded; 1 pre-existing residual: off-main deinit timer invalidation), R7 leak sweeps (64-hex scan 0 hits; channelToken sites all header-only). Findings: F-P5T4-1 Low (pre-existing deinit thread caveat), F-P5T4-2/3 Info handoffs to P6-T1 (isConnected reconnecting state; double-connect consolidation), F-P5T4-4 Info (probe doubles rate-limiter failures, bounded at 2). No HIGH/CRITICAL.

## Commands Run
1. `swift ws_error_probe.swift 18800 <wrong> <right>` (R9 error-shape probe vs real bridge) → exit 0 (`r9-error-shape.log`: 401→-1011 no status in userInfo; refused→-1004; correct→connected frame)
2. `swift test --scratch-path .build-p5t4 --filter TransportResilienceTests` (MAIN TREE, RED-A, sources unchanged) → exit 1 (compile red — expected)
3. `swift test --scratch-path .build-p5t4 --filter TransportResilienceTests` (isolated copy, RED-B stub phase) → exit 1 (11 assertion failures / 21; re-run after 2 test-side fixes)
4. `swift test --scratch-path .build-p5t4 --filter TransportResilienceTests` (isolated, GREEN) → exit 0 (**21/21**)
5. `swift test --scratch-path .build-p5t4` (isolated, full bundle) → exit 0 (282 + 402 = 684, 0 failures)
6. `swift test --scratch-path .build-p5t4` (MAIN TREE, G3 full) → exit 0 (**282 + 439 = 721**, 0 failures)
7. `python3 verification/verify_all_subsystems.py` → 0; `verify_theme_apple_meta_compliance.py` → 0; `verify_assistant_chat_context.py` → 0; `verify_transcript_keyword_tagging.py` → 0; `verify_ui_source_contracts.py` → 0
8. G4: `lsof -i :18800` → 0 lines (free) · bridge launch (health 200) · `swiftc -swift-version 5 -I .build-p5t4/debug -L .build-p5t4/debug -lRollingCaptureKit -framework AVFoundation -framework Network g4_client.swift -o g4_client` → 0 · `./g4_client wrongtoken 18800 …` → 0 (PASS 3/3) · `./g4_client restart 18800 … 35` + orchestrator kill/restart → 0 (PASS) · cleanup `kill` + `lsof` → 0 lines, `ps` → 0 processes
9. `git status --short` scope proof → only owned paths modified/added by P5-T4

All swift/swiftc commands ran with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer` (DEV-1).

## Notes / Deviations
- **Isolated-copy pattern for RED/B-GREEN (P5-T3 precedent):** the main-tree test bundle was transiently blocked by the parallel P6-T1 agent's untracked in-flight `Tests/R0llingTests/CaptureAssistantViewTests.swift` (references not-yet-existing types; NOT owned — R12). RED-B/GREEN ran in `git archive HEAD` + my 3 files (path recorded in g2-tdd.log); the MAIN-TREE full G3 suite ran green at end state once the parallel agent's file compiled (R0llingTests 439 green). No foreign files touched.
- **DEV-3:** manual hardware network switching (Wi-Fi ↔ Tailscale) BLOCKED — substitutions: bridge-restart black-box (route-death half), fake-transport scenario matrix via the extracted `applyNetworkRecovery` seam (the exact production code path), token-mismatch battery vs real server. Documented in g4-independent.log §G4d, never faked.
- **R14:** disposable bridge on :18800 with dummy tokens only (`dummy-g4-not-real-token-000`, `dummy-wrong-token-xyz`); live :18790 never contacted; port verified free before launch and after kill.
- **R7:** dummy tokens only; 64-hex scan clean; auth error message static and token-free (verified in G4b output).
- **Handoff items to P6-T1:** F-P5T4-2 (isConnected persistence during proactive-supersession window — UI should show a reconnecting state), F-P5T4-3 (applyPairingURL now causes two connects — updateConfig rotation reconnect + VM explicit connect(); second supersedes harmlessly; consolidate in single-owner Session wiring).
- **No ledger update:** `docs/MERGE_FEATURE_INVENTORY.md` / §13 are orchestrator-owned (R5/R12). No deviations requiring the ledger this task (isolated-copy + DEV-3 substitutions documented above; both follow existing precedents DEV-1/DEV-3).