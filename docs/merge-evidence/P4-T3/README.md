# Evidence — P4-T3

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, tdd_guide, benchmark_methodology]
- **Owned Paths Touched:**
  - `Tests/RollingCaptureKitTests/AudioSessionTests.swift` (NEW — 16 characterization/resilience tests, macOS-runnable via the P4-T1 seam)
  - `docs/merge-evidence/P4-T3/**` (this folder: README.md, g2-tdd.log, g3-regression.log, g4-independent.log, g4-trace-artifact.log)
- **Commit Hash (local):** N/A — orchestrator commits (R1). Suggested: `git add Tests/RollingCaptureKitTests/AudioSessionTests.swift docs/merge-evidence/P4-T3`

## Contract (G1)

Master plan §8 P4-T3 (lines 462-470): resilience to interruptions and route
changes. Contract: interruption begun/ended, route change, media services reset →
restore correctly, WITHOUT zombie listening. Depends on P4-T1 ✓ (d997da4: single
AVAudioSession owner — AudioSessionManager.swift, 430 lines). TDD per plan: "Red:
simulated notifications. Green." — reframed by the task prompt as characterization
+ resilience proofs because the owner logic is already committed (P4-T3 owns no
Sources paths; R12). Accept: tests + manual matrix (manual documented BLOCKED per
DEV-3 — VM-only policy; unit-level substitution recorded in g4-independent.log §G4a).

## What the tests pin (16 tests — full list with accounting: g2-tdd.log)

- **Interruption lifecycle:** began → zero session calls (test 1); ended+shouldResume
  → re-apply ACTIVE profile + re-activate once (tests 2-4); ended WITHOUT shouldResume
  after OS-side teardown → no reactivation, session stays inactive (test 5); stray ended
  without began → no-op (test 6); post-deactivate events never reactivate (tests 8-9).
- **Route changes:** owner core is route-agnostic; facade re-routes mic via
  setPreferredInput on newDeviceAvailable (route selection only — category/mode never
  touched), log-only fallback on oldDeviceUnavailable (static source pin, test 10).
- **Media services reset:** FINDING F-P4T3-1 — no observer exists (static pin test 11 +
  repo-wide grep); stale-claim runtime repro (test 12); deactivate+activate recovery
  pinned (test 13).
- **No-claim-stack limitation:** single slot, last-wins; deactivate fully releases exactly
  once; matches pre-merge behavior (test 14); resume does not double the teardown (test 15).
- **Stale claim after non-resumed interruption:** FINDING F-P4T3-3 repro (test 16).

## Gates

- **G1 Contract:** pass — scope, owned paths and acceptance confirmed before any file was
  written; owner code (430 lines) + P4-T1 seam tests read in full before designing tests (R9).
- **G2 TDD (Red → Green):** pass — CHARACTERIZATION accounting (`g2-tdd.log`). First run:
  16/16 immediate green (EXIT=0, isolated copy) — no red phase exists because P4-T3 adds no
  new production behavior (owner logic committed in P4-T1; owned paths = tests + evidence).
  Per §6.1, immediate-green = characterization; contract gaps are documented as FINDINGS with
  executable repros (tests 7, 11, 12, 16) instead of intentionally-red tests that would break
  the green-suite acceptance. Main-tree first attempt failed to COMPILE on P5-T1's in-flight
  Transport sources (not owned, R12) — excerpt in g2-tdd.log.
- **G3 Regression:** pass (`g3-regression.log`) — FULL suite **489/489** in the ISOLATED
  verification copy (RollingCaptureKitTests 104/104 = 88 baseline + 16 new; R0llingTests
  385/385; 0 failures). 5/5 python guards exit 0 from repo root. Zero compiler warnings in
  the owned file. ISOLATION NOTE: main-tree compilation is blocked by P5-T1's in-flight
  untracked `Sources/RollingCaptureKit/Transport/VisionBridgeTransport.swift` (:93, :101
  argument-label errors — mid-TDD, not owned); the END-STATE main-tree retry still fails
  (EXIT=1), so the final numbers reflect the isolated state: committed baseline d997da4
  (`git archive HEAD`) + only the owned test file (owner + seam tests diff-verified
  byte-identical). Once P5-T1 lands, the orchestrator may re-run in the main tree.
- **G4 Independent Check:** pass with manual matrix BLOCKED (`g4-independent.log`,
  `g4-trace-artifact.log`) — (a) manual call/Siri/AirPods/glasses matrix: **BLOCKED per
  DEV-3** (VM-only user policy; no hardware calls/Siri/AirPods/glasses) — never faked;
  per-scenario unit-level substitution documented. (b) Independent method beyond unit
  tests: P4T1_TRACE=1 sequence-trace artifact — begun→ended→resume ordering (centerpiece,
  7 lines), zombie-proof trace (zero calls after OS-side teardown), route-change handling
  (zero owner calls — route-agnostic core), OS-side sim-event census (3 teardowns + 2
  resets). (c) FINDING F-P4T3-1 scope proof: repo-wide grep zero matches (exit 1).
  (d) English compliance: Greek-char scan of authored content → 0 hits. (e) Scope proof:
  owned paths only (git status at end state).
- **G5 Adversarial:** n/a — per task prompt (audio sequencing red-team scheduled in P11/P12,
  same as P4-T1's precedent).

## Commands Run

1. `swift test --scratch-path .build-p4t3 --filter AudioSessionTests` (MAIN tree, first run) → exit 1 — compile interference: P5-T1's in-flight `VisionBridgeTransport.swift:101` (not owned, R12; excerpt in g2-tdd.log)
2. `git archive HEAD | tar -x` into `$TMPD/p4t3-verify` + overlay owned test file; `diff -q` ×3 (owner, seam tests, new test) → exit 0 (byte-identical)
3. `swift test --scratch-path .build-p4t3 --filter AudioSessionTests` (ISOLATED copy, first run) → exit 0 — **16/16 immediate green** (characterization; g2-tdd.log)
4. `swift test --scratch-path .build-p4t3` (ISOLATED copy, FULL) → exit 0 — **489/489** (104 CaptureKit + 385 R0lling, 0 failures)
5. `python3 verification/verify_all_subsystems.py` → exit 0
6. `python3 verification/verify_theme_apple_meta_compliance.py` → exit 0
7. `python3 verification/verify_assistant_chat_context.py` → exit 0
8. `python3 verification/verify_transcript_keyword_tagging.py` → exit 0
9. `python3 verification/verify_ui_source_contracts.py` → exit 0
10. `P4T1_TRACE=1 swift test ... --filter AudioSessionTests` (ISOLATED) → exit 0 — 78 trace lines
11. `P4T1_TRACE=1 swift test ... --filter 'AudioSessionTests/testResumeThenDeactivateReleasesExactlyOnce'` (ISOLATED) → exit 0 — centerpiece trace artifact
12. `P4T1_TRACE=1 swift test ... --filter 'AudioSessionTests/testNoZombieReactivationAfterInterruptionEndedWithoutResume'` (ISOLATED) → exit 0 — zombie-proof trace
13. `swift test --scratch-path .build-p4t3` (MAIN tree, END-STATE retry) → exit 1 — P5-T1 still mid-TDD (`VisionBridgeTransport.swift` :93, :101); final numbers reflect the isolated state
14. `grep -rn "MediaServicesWereReset" Sources/ Tests/` → exit 1 (ZERO matches — F-P4T3-1 scope proof)
15. Greek-char scan of authored content (test file + evidence folder) → 0 hits

All swift commands ran with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer`
(DEV-1). Main `.build`, `.build-p3t1`, `.build-p4t1`, `.build-p5t1` never touched; scratch
`.build-p4t3` used for main-tree attempts and copy-local for isolated runs.

## Notes / Deviations

- **Isolated verification copy (forced deviation, documented):** parallel agent P5-T1's
  in-flight untracked Transport sources break main-tree compilation independently of P4-T3;
  R12 forbids editing them. All test evidence ran against committed baseline d997da4 + only
  the owned test file. The end-state main-tree retry (command #13) confirms the blocker is
  still active — recorded honestly; re-run in the main tree once P5-T1 goes green.
- **G2 characterization accounting:** no red phase (owner logic pre-existing; P4-T3 owns no
  Sources paths). Immediate-green tests are accounted as characterization per §6.1; the
  three findings below carry executable repros so a future fix will turn them red and force
  re-characterization (regression pins).

### FINDINGS (owner-code gaps — documented, NOT fixed; R12)

- **F-P4T3-1 (medium) — media-services reset is not handled.**
  `Sources/RollingCaptureKit/Audio/AudioSessionManager.swift:361-376` — `setupNotifications()`
  observes ONLY `interruptionNotification` + `routeChangeNotification`; the string
  `MediaServicesWereReset` appears NOWHERE in the repository (command #14, exit 1). After an
  `AVAudioSessionMediaServicesWereResetNotification` the system reverts category/mode/options
  and invalidates the session, but the owner keeps its stale claim: re-activating the SAME
  profile is a complete no-op (`:152` skips apply because `activeProfile == profile`; `:157`
  skips setActive because `wasIdle == false`) — the app believes the session is active while
  the system says otherwise (silent-failure state; inverse of zombie listening). The P4-T3
  contract requirement "media services reset → restore correctly" is NOT met.
  Repro: tests 11-12 (`testNoMediaServicesResetObserver_pinsFindingF1`,
  `testMediaServicesResetLeavesStaleClaim_pinsFindingF1`). Partial mitigation pinned:
  `deactivate()` + fresh `activate()` always recovers (test 13). Suggested fix (owner/orchestrator):
  observe the reset notification and clear owner state (`activeProfile = nil`, keep or re-snapshot)
  so the next activation reconfigures from scratch.
- **F-P4T3-2 (low, edge) — activation during an interruption supersedes the pending resume.**
  `AudioSessionManager.swift:174` — a successful `activate(_:)` clears `isInterrupted`
  unconditionally; `:201` — the later `ended(shouldResume: true)` is then a no-op. If the OS
  tore the session down during the interruption, an interrupt-time profile switch leaves it
  configured-but-inactive until a further profile change or deactivate+activate. Plausible path:
  TTS requested while a call is up. Repro: test 7
  (`testActivationDuringInterruptionSupersedesPendingResume`).
- **F-P4T3-3 (medium) — non-resumed interruption leaves a stale profile claim.**
  `AudioSessionManager.swift:198-203` — `ended(shouldResume: false)` clears `isInterrupted` but
  KEEPS `activeProfile`; a subsequent same-profile `activate` is then a no-op against the
  torn-down session (`:152`, `:157`). Plausible path: an always-on assistant whose voice-chat
  claim survives a call that ends without `shouldResume`; the next `configureForVoiceChat()`
  would silently do nothing. Repro: test 16
  (`testStaleClaimAfterNonResumedInterruption_pinsFindingF3`). Recovery requires an explicit
  `deactivate()` (pinned in the same test). Note: `.audioInterruptionEnded` is posted by the
  facade ONLY in the shouldResume branch (`:416`) — app-level listeners get no ended signal for
  non-resumed interruptions (facade-level characterization, iOS-only code).

### P4-T1 handoff items — characterization results

1. **Resume-active-profile semantics** ✓ PINNED (tests 2-4): resume re-applies the ACTIVE
   profile (playbackMixing / dictationRecord / voiceChat) and re-activates once — confirmed as
   P4-T1's intentional deviation from the vision-bridge oracle's unconditional voiceChat
   re-config; no test asserts voiceChat on resume of other profiles.
2. **Route-change handling** ✓ CHARACTERIZED (test 10 + trace artifact §3): the owner core is
   route-agnostic (no route API — category/mode untouched by Bluetooth route changes); the iOS
   facade re-routes the mic via `setPreferredInput` on newDeviceAvailable (route selection only,
   not category configuration) and does a log-only fallback on oldDeviceUnavailable. No zombie
   listening is introduced by route loss (recording continuity is system/recorder-level, outside
   the owner seam). Facade payload handling is iOS-only: characterized via source pins + dispatch
   order, not macOS runtime execution (AVAudioSession unavailable on macOS — P4-T1 seam pattern).
3. **No-claim-stack limitation** ✓ PINNED (test 14): single slot, last-wins; `deactivate()` fully
   releases exactly once (no per-claim release for an overwritten profile); matches pre-merge
   per-service behavior (P4-T1 README "Known limitation"); a claim stack remains a future
   candidate only if device testing shows nested-activation needs.
4. **Zombie-listening proof** ✓ PINNED (tests 5, 8, 9 + trace artifact §2): ended WITHOUT
   shouldResume after OS-side teardown → zero re-apply/re-activation, modeled session stays
   inactive; post-deactivate interruption events never reactivate; deactivate mid-interruption
   cancels the pending resume. The inverse silent-failure states (stale claim) are documented as
   F-P4T3-1/F-P4T3-3 — they are NOT eavesdropping risks but ARE recovery gaps.

- **Pre-existing facade observations (context, no action):** `.audioInterruptionBegan` is posted
  unconditionally on began (even when the owner is idle); observed at
  `Sources/RollingCaptureKit/Session/CaptureSessionViewModel.swift:475`. `.audioInterruptionEnded`
  has no in-repo observer. `routeToBluetoothMicIfAvailable()` calls `setPreferredInput` directly
  (route selection — outside the setCategory/setActive single-owner rule, which remains intact).
- **Deviations:** none beyond the documented isolation note and G2 characterization accounting.