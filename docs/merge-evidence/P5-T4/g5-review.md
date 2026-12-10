# G5 Adversarial Review — P5-T4 (self pass; independent red-team = P11-T2/P12-T1 per R13)

Reviewer: the implementing agent (self adversarial pass — G5 minimum per task prompt).
Scope: P5-T4 delta in `Sources/RollingCaptureKit/Transport/**` (auth classification +
no-retry policy, updateConfig rotation diff, applyNetworkRecovery extraction,
production -1011→/activity probe) + `Tests/RollingCaptureKitTests/TransportResilienceTests.swift`.
Method: attack-path tracing against the committed code, race-ordering analysis,
timer/zombie enumeration, leak sweeps. Findings below with severity and disposition.

## 1. Retry-storm prevention

| Attack path | Analysis | Disposition |
|---|---|---|
| Auth rejection → retry loop | `handleAuthRejection` schedules NO reconnect; shared terminal-event dedup (`sessionLostHandledGeneration`) also blocks a later `.closed` for the same generation from scheduling one. Pinned: unit (C_TypedError, C_Deduplicated) + G4b live (10s silence > 2s+4s first delays). | MITIGATED + PROVEN |
| Offline tight loop | `attemptReconnect` guards `networkSatisfied` → pause; recovery transition resets attempts. Pinned: unit (A_OfflinePauses). | COMMITTED + PINNED |
| Backoff unbounded rate | Capped schedule [2,4,8,15,30]s forever — bounded rate, never gives up. Live-observed 2/4/8 in G4a. | COMMITTED + PROVEN |
| Duplicate scheduling from racing failure+close | One pending-retry slot (`pendingReconnectToken`) + per-generation terminal dedup. Pinned: A_BackoffSchedule (fail+close → one delay), C_Deduplicated. | COMMITTED + PINNED |
| Rotation storm | `updateConfig` diff guard: only token/host/port/TLS changes reconnect; repeated identical updates are no-ops (D_NonConnectionConfigChange). Pathological A→B→A→B alternation = one reconnect per change — bounded by caller, not a storm. | MITIGATED + PINNED |
| Probe amplification | One probe per -1011 handshake failure; no retry → no probe loop. Non-401 probes (500/hang) keep the original error → normal backoff bounds re-probes to ≤1/30s. Probe timeout 3s caps delivery latency. | BOUNDED |
| Rate-limiter interaction (server-side) | Each rejected handshake costs 2 auth failures (handshake + probe) vs the server's 12/60s limiter. With no-retry the total is bounded at 2 per rejection — far below block threshold. A retry loop would self-throttle into 429 anyway. Documented in g4-independent.log §G4b. | ACCEPTABLE (documented) |

## 2. Rotation races

| Race | Analysis | Disposition |
|---|---|---|
| updateConfig during in-flight auth probe | Probe completion re-checks `task === self.webSocketTask`; supersession swaps the task → stale probe result dropped. The new generation never sees a stale auth rejection. updateConfig→connectWebSocket is one synchronous main-queue chain — no interleave window on main. | SAFE (identity guard) |
| updateConfig during handleSessionLost | Production: both main-queue (path handler dispatches to main; VM didSet is SwiftUI main) — serialized. Test seam: fake delivers synchronously, client marshals to main; waitUntil drains. Assumption documented: ClaudeBridge state is main-thread-confined (pre-existing P5-T1 design). | SAFE (confinement) |
| Rotation while retry pending | `connectWebSocket` nils `pendingReconnectToken`; the stale closure's token re-check no-ops it. Pinned: D_RotationCancelsPendingRetry, A_RecoveryResetsBackoff. | SAFE + PINNED |
| Rotation while offline-paused | Recovery connect attempts once, fails fast (offline), re-pauses via `attemptReconnect` guard. One wasted attempt, no loop. | ACCEPTABLE |
| Auth rejection → persistent lock? | Rejection is NOT a lock: rotation via updateConfig diff reconnects with the new token (C_ThenTokenRotation pinned). Recovery path exists without manual connect. | SAFE + PINNED |
| Rotation window with isConnected=true | Connected (gen G) → rotation (gen G+1) → 401 at G+1 handshake: `wasConnected=true` → onDisconnect + isConnected=false + typed error. Correct teardown of the stale connected state. | CORRECT (traced) |
| Invalid host via raw updateConfig | Pre-existing surface: updateConfig always swapped config (P5-T1); wsURL falls back to the default URL on malformed components. My diff only adds reconnect-on-change; no new validation surface (store/pairing policy own validation upstream). | PRE-EXISTING (documented) |

## 3. Zombie timers / callbacks

| Surface | Analysis | Disposition |
|---|---|---|
| pingTimer | Invalidated on session-lost, auth-rejection, connectWebSocket, disconnect, deinit. Late ping completion: weak-self + captured-generation guard drops it (handleSessionLost generation check). | SAFE + PINNED (F tests) |
| Pending retry closure | Weak-self guard + token re-check; deinit nils the token. Pinned: F_DeinitDuringBackoff (no zombie connect after release). | SAFE + PINNED |
| Auth probe URLSession | `invalidateAndCancel()` in the data-task completion (always runs); identity guard drops superseded results; delivery marshalled to main. No leaked session, no zombie callback. | SAFE (traced) |
| deinit thread caveat | Last-release can occur off-main in theory; `pingTimer.invalidate()` + `transport.cancel()` then run off-main. Timer invalidation off-main is technically not thread-safe; in practice the UI owner releases on main. Pre-existing P5-T1 deinit pattern — NOT introduced by P5-T4; actor-isolation redesign is out of scope. | RESIDUAL (documented, pre-existing) |
| Superseded-session events | Generation guard (client) + task-identity guard (transport) + parked handlers in the fake. Pinned: B_SwitchMidSession, D_TokenRotation (stale message + failure both dropped). | SAFE + PINNED |
| isConnected persistence across proactive supersession | CHARACTERIZATION: connectWebSocket does generation bookkeeping only — isConnected stays true until the new session's first event/failure (committed oracle-parity behavior; self-correcting). Flagged for P6-T1 UI wiring: a "reconnecting…" state would be more honest during the switch window. | CHARACTERIZATION + HANDOFF NOTE |

## 4. Leak / R7 sweep (executed)

- 64-hex token-shape scan over owned sources + evidence scripts/logs: **0 hits**.
- `channelToken` sites in Transport: all header-only (`Authorization` Bearer) or the
  rotation diff comparison (equality, no material); pairing sink unchanged (P5-T3).
- No print/log line carries token, header or URL material in the P5-T4 delta
  (auth error message is a static string; probe request never logged).
- G4b output verified: the surfaced rejection message contains no token material.

## 5. Findings summary

| ID | Severity | Finding | Disposition |
|---|---|---|---|
| F-P5T4-1 | Low (residual) | deinit off-main timer invalidation (pre-existing pattern, not introduced here) | Documented; actor redesign out of scope |
| F-P5T4-2 | Info (handoff) | isConnected stays true during the proactive-supersession window until the new session confirms — P6-T1 UI should show a reconnecting state | Handoff note to P6-T1 |
| F-P5T4-3 | Info (handoff) | applyPairingURL now causes TWO connects (updateConfig rotation reconnect + VM's explicit connect()); second supersedes the first harmlessly (generation guard). Consolidation belongs to P6-T1 (single-owner Session wiring) | Handoff note to P6-T1 |
| F-P5T4-4 | Info | Probe doubles auth-failure count against the server rate limiter (bounded at 2 per rejection with no-retry) | Documented in g4-independent.log |

No HIGH/CRITICAL findings. The two real gaps fixed by this task (auth silent-loop,
rotation not superseding in-flight) are pinned red→green and black-box proven.

## 6. Honest accounting cross-check

- Real gaps FIXED (red→green): (c) auth classification + no-retry policy; (d) rotation
  supersede via updateConfig diff. Both failed against pre-P5-T4 behavior (stub-phase
  assertion reds) and pass now; (c) additionally proven against the real server (G4b).
- Correct-but-untested → CHARACTERIZED (green from start, NOT counted for G2 per §2):
  offline pause, backoff schedule through the client path, supersession stale-drop,
  deinit teardown, rapid-disconnect semantics, isConnected persistence, manual-
  disconnect rotation suppression, cold-client no-auto-connect.
- Behavior-preserving refactor: `applyNetworkRecovery` extraction (pathMonitor handler
  delegates; identical three statements).