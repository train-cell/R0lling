# Evidence — P3-T2 · Camera source switching & high-res snap

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, tdd_guide, webapp_reviewer
- **Owned Paths Touched:**
  - `Sources/RollingCaptureKit/Camera/CaptureSourceCoordinator.swift` (new — 161 lines: `CaptureSourceCoordinator` @MainActor + `HighResPhotoSource` protocol)
  - `Tests/RollingCaptureKitTests/CameraSourceSwitchingTests.swift` (new — 479 lines, 14 tests)
  - `docs/merge-evidence/P3-T2/**` (this directory, incl. `stress_probe.swift` G4(a) harness)
  - **NOT created:** `Sources/R0lling/UI/Capture/**` — the switching affordance does not genuinely need UI here; a service-level coordinator is the cleaner seam (dispatch preference honored). No file created in that path.
- **Commit Hash (local):** N/A — orchestrator commits (R1: this agent made no git state changes)

## Gates
- **G1 Contract:** pass — goal/owned paths/contract per master plan §8 P3-T2 + dispatch prompt. Contract: ONE active capture source; switching tears down the previous source safely (no double-start, no zombie session); photo output is JPEG. Acceptance: tests green + manual matrix (manual = BLOCKED DEV-3, substituted — see G4).
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — red: 14 tests written first, compile-fail "cannot find type 'HighResPhotoSource'/'CaptureSourceCoordinator' in scope", exit 1; green: `swift test --filter CameraSourceSwitching` → Executed 14 tests, 0 failures, exit 0. Two test-side correction iterations of 3 (MainActor helper isolation; `await` bound outside XCTAssertEqual/XCTUnwrap autoclosures; `split()` tuple destructuring) — zero production-code corrections needed.
- **G3 Regression:** pass (`g3-regression.log`) — main-tree full suite 564/564 (162 CaptureKit incl. my 14 + 402 R0lling), exit 0; isolated-copy proof on current HEAD `7ba1f64` + only my 2 files → 564/564, exit 0 (diff self-containment); guards 5/5 exit 0 each, separately, at final state. Sim build SKIPPED (no UI files created — gate not applicable per dispatch).
- **G4 Independent Check:** pass with one documented blocked sub-check (`g4-independent.log`) — (a) 50× rapid-switch stress probe as a standalone XCTest-independent executable: ALL PASS 13/13, exit 0 (no double-start, zombies=0, exact start/stop accounting 25+25/25+24, frame-buffer counters linear/bounded, baseline restored); (b) JPEG validity probe: snap bytes pass SOI+APPn+EOI structural check + ImageIO decode, PNG-magic negative control rejected; (c) in-suite stress test green. Manual hardware switching + device memory monitoring **BLOCKED per DEV-3** (VM-only policy; never faked) — substitutions and limits documented in the log.
- **G5 Adversarial:** n/a — red-team coverage scheduled in P11-T2 per the master plan (dispatch: "G5: n/a — note in README").

## Commands Run
1. `swift test --scratch-path .build-p3t2 --filter CameraSourceSwitching` (RED capture) → exit 1 (missing P3-T2 types — expected red; g2-tdd.log)
2. `swift test --scratch-path .build-p3t2 --filter CameraSourceSwitching` (GREEN attempt #1) → exit 1 (test-side actor-isolation/autoclosure errors; correction iteration 1 of 3)
3. `swift test --scratch-path .build-p3t2 --filter CameraSourceSwitching` (GREEN attempt #2) → exit 1 (`split()` tuple destructuring; correction iteration 2 of 3)
4. `swift test --scratch-path .build-p3t2 --filter CameraSourceSwitching` → exit 0, **Executed 14 tests, 0 failures** (GREEN)
5. `swift test --scratch-path .build-p3t2` (main-tree full suite, HEAD ac848f6 + P5-T1 uncommitted files) → exit 0 — RollingCaptureKitTests **162/162** + R0llingTests **402/402** = **564/564**, both bundles passed (g3-regression.log §1)
6. `swift build --build-tests --scratch-path .build-p3t2` (error-attribution scan after P5-T2's in-flight file broke the main tree) → all errors confined to `Tests/RollingCaptureKitTests/ConfigMigrationTests.swift` (P5-T2 red phase, untracked); **zero errors in P3-T2 files** (g3-regression.log §4)
7. Isolated-copy proof: `git archive HEAD` (now `7ba1f64`, P5-T1 committed) + only the 2 P3-T2 files → `swift test --scratch-path .build-p3t2-iso` → exit 0 — **162/162 + 402/402 = 564/564** (g3-regression.log §2)
8. `swift test --scratch-path .build-p3t2-iso --filter CameraSourceSwitching` → exit 0, 14/14 (g4-independent.log G4(b))
9. `xcrun swiftc FrameSource.swift CaptureSourceCoordinator.swift stress_probe.swift -o probe` → exit 0; `./probe` → exit 0, **ALL PASS 13/13** (g4-independent.log G4(a))
10. Guards, 5 run separately at final state: `python3 verification/verify_all_subsystems.py` → exit 0; `verify_assistant_chat_context.py` → exit 0; `verify_theme_apple_meta_compliance.py` → exit 0; `verify_transcript_keyword_tagging.py` → exit 0; `verify_ui_source_contracts.py` → exit 0 (g3-regression.log §3)

## Notes / Deviations

### Coordinator design (contract: one active source; safe teardown; JPEG output)
- **`CaptureSourceCoordinator`** (`@MainActor`, pure Foundation — runs on macOS with fakes; CameraManager/RayBanManager never instantiated in tests). Registered sources keyed by `FrameSourceType` (last wins on duplicates — the app registers exactly one iPhone + one Ray-Ban source, CaptureSessionViewModel.swift:75-76).
- **Invariant enforcement points:**
  - *No double-start:* `activate(type)` returns early when `type` is already active AND running (`activeSourceType == type, source.isRunning`).
  - *Safe teardown on switch:* before starting the new source, EVERY registered source still reporting `isRunning` is stopped and **verified stopped**; a source whose `stop()` leaves it running (zombie) blocks the switch with `.teardownIncomplete` — the new source is NEVER started, so two concurrent sessions are impossible. Checking all registered sources (not just `activeSourceType`) also catches zombies left by an earlier best-effort `stopActive()`.
  - *Known state on failure:* if the new source's `start()` throws, bookkeeping resets to `activeSourceType = nil` — the teardown above proved nothing is running, so idle is honest, not half-active. The error propagates; retry works (tested).
  - *JPEG output:* `captureHighResPhoto()` routes through `HighResPhotoSource` when the active source has it (RayBanManager shape — SDK `capturePhoto(format: .jpeg)` with its 10s timeout + 3.5s app-level fallback, MERGE_DAT_1_1_0_NOTES.md §2 B5/§5.4), else falls back to `consumeFrame()` (CameraManager's pipeline frames are already JPEG). Bytes pass through verbatim — the coordinator never fabricates or re-encodes image data; nil only when no source is active.
- **Behavioral oracle:** the current ad-hoc flow — `switchFrameSource()` (CaptureSessionViewModel.swift:374-387) stops BOTH managers then starts the active one; `disconnect()` (:313-323) stops both. The coordinator generalizes that pattern into an enforced invariant with the teardown-completeness guard the ad-hoc flow lacks. `stopAll()` is the disconnect() counterpart.
- **Bookkeeping semantics:** `activeSourceType` records the SELECTED source; liveness is the source's own `isRunning`/`connectionStatus` (a source whose start() succeeded but failed internally — e.g. RayBanManager's not-registered path, RayBanManager.swift:151-156 — reports that through its status, exactly as the current app flow does). Documented in the file header.
- **Scope boundary (per dispatch design note):** the coordinator does NOT duplicate P3-T1's adapter selection (`GlassesAdapterFactory` chooses simulation vs live glasses). It owns CAMERA SOURCE switching (iPhone ↔ Ray-Ban DAT) for capture/snap flows only.
- **Test oracle pattern:** JPEG structural check is a test-local independent inspector (SOI `FF D8` + APPn marker + EOI `FF D9`) plus ImageIO decode — WAVEncoderGapTests-style oracle, with PNG-magic and truncated-byte negative controls proving the check has teeth. Fake lifecycle semantics mirror the real conformers as pinned by FrameSourceContractTests (idempotent start, synchronous stop, non-destructive consumeFrame).

### P7-T1 handoff items (CaptureSessionViewModel.swift / AppState.swift are NOT owned by P3-T2 — no edits made there)
1. **Wire the coordinator into `CaptureSessionViewModel`:** replace `switchFrameSource()`/`startActiveFrameSource()` (:374-405) with `coordinator.activate(activeFrameSource)`; route `snapHighResAndAsk` (:334-370) through `coordinator.captureHighResPhoto()`; call `coordinator.stopAll()` in `disconnect()` (:313-323). Construct once: `CaptureSourceCoordinator(sources: [cameraManager, rayBanManager])` (both already conform to `FrameSource`).
2. **Platform guards:** on macOS builds neither `CameraManager` (UIKit-guarded) nor `RayBanManager` (MWDAT-guarded) exists — the construction site needs the same `#if canImport(...)` treatment as `GlassesAdapterFactory`, or a source-registry that adapts per platform.
3. **Audio routing on switch:** the current `switchFrameSource()` performs `AudioSessionManager.configureForVoiceChat()` + delayed `routeToBluetoothMicIfAvailable()` for the rayBan branch (:378-385). The coordinator is deliberately source-agnostic (no Audio import — P4-T1 owns the single audio-session owner); keep that routing in the session layer around `coordinator.activate(.rayBan)`.
4. **`HighResPhotoSource` conformance proof on iOS:** the test `testRayBanManagerSatisfiesHighResPhotoSourceContract` is `#if canImport(MWDATCore) && canImport(MWDATCamera)`-guarded (compiles away on macOS). An iOS/sim build should confirm `RayBanManager` satisfies it structurally (it declares `captureHighResPhoto() async -> Data?` at RayBanManager.swift:471) — not executable under the macOS-only `swift test` gate.

### DEV-3 blocked manual matrix + VM substitutions (g4-independent.log)
| Manual check (plan §8 P3-T2) | Status | VM-level substitution executed |
|---|---|---|
| Manual εναλλαγή πολλές φορές (repeated hardware switching) | **BLOCKED DEV-3** (VM-only policy; never faked) | 50× rapid alternating switches through the coordinator with recording fakes — standalone executable (13/13 PASS) + in-suite stress test; exactly-one-active-session after EVERY switch; zombies=0 |
| Έλεγχος ότι η μνήμη παραμένει σταθερή (memory stays stable) | **BLOCKED DEV-3** for device memory | Frame-buffer accounting via fake pipeline counters: linear growth with deliveries (25+25 after 50 switches), baseline restored after `stopAll()`. **Limit:** MetalFrameBufferPool / DAT H264 buffers are NOT part of this seam (coordinator moves `Data?` bytes only; no Metal in owned paths) — real-buffer memory stability requires the blocked hardware matrix |
| JPEG validity of captured photos | Covered in VM | Structural SOI+APPn+EOI check + ImageIO decode on fake-pipeline snap bytes (both routes), negative controls rejected |

### Concurrency observations (R12 — other agents' files, no action taken)
- HEAD moved during the task: `ac848f6` (P3-T1) → `7ba1f64` (P5-T1 committed mid-flight; purely additive — +826-line TransportTests.swift with 44 tests). The isolated proof was taken against the NEW HEAD, so P3-T2's diff is proven self-contained on top of P5-T1's committed work.
- The main tree became transiently uncompilable by **P5-T2's in-flight red phase** (`ConfigMigrationTests.swift`, untracked — "cannot find type 'CaptureConfigStore' in scope"). All compile errors were confined to that file; the isolated-copy pattern (dispatch-sanctioned) was used for the final regression proof. P3-T2 files were never the cause of any red build in this task except the intentional TDD red.