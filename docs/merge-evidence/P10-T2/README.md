# Evidence — P10-T2 · Fault injection matrix

- **Status:** DONE
- **Agent / Role:** sub-agent (ROLLING-VISION-MERGE)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, e2e_tester, benchmark_methodology, a11y, godmode_audit
- **Owned Paths Touched:** docs/MERGE_FAULT_MATRIX.md (NEW), docs/merge-evidence/P10-T2/**. Production delta: **NONE** (Sources/**, Tests/**, scripts/**, ledger untouched — read-only evidence per dispatch).
- **Commit Hash (local):** N/A (R1: no commits by sub-agent)

## Contract (plan §8 P10-T2)
Behavior under failure conditions. 17 scenarios executed; every scenario has a matrix row with injection method → observed behavior → recovery path → verdict + evidence. Accept: every scenario pass or documented acceptable behavior; zero crashes/data loss.

## Gates
- **G1 Contract:** pass (this README opened IN_PROGRESS before execution, per DEV-9 lesson)
- **G2 TDD:** n/a (matrix execution task; no production code change — plan TDD N/A per dispatch)
- **G3 Regression:** pass (`g3-batch1.log` 69/69, `g3-batch2.log` 79/79 [RCKT 39 + R0lling 40], `g3-batch3.log` 24/24, `g3-pytest.log` 10/10 — **172 Swift + 10 pytest, 0 failures**; probes 15/15 + 12/12 + 15/15; black-box 28/28; **zero crashes, zero data loss**). Full-suite baseline 870/870 cited from P10-T1 on the identical tree (git diff HEAD vs Sources/Tests/bridge/Package.swift empty — no source change since).
- **G4 Independent:** pass (`g4-independent.log`) — 5-scenario sample re-run via FRESH invocations (not cited logs): G4.1 token expired `swift test --filter TransportResilienceTests/testScenarioC` 6/6 exit 0 · G4.2 corrupted backup `--filter BackupCorruptionRoundTripTests` 9/9 exit 0 · G4.3 STT/slow-network/TTS fresh probe RECOMPILE (exit 0) + run ALL PASS exit 0 · G4.4 clock change fresh recompile + run ALL PASS exit 0 · G4.5 Hermes down/bridge down/WS drop fresh black-box process run ALL PASS exit 0. Sample covers 8+ distinct scenarios across all four evidence methods.
- **G5 Adversarial:** n/a (not assigned; P11 red team owns adversarial)

## Commands Run (all with DEVELOPER_DIR per DEV-1; exit codes)
1. `swift build --scratch-path .build-p10t2` → **exit 0** (15.75s)
2. `xcrun swiftc … p10t2-persistence-faults.swift libR0lling.a libRollingCaptureKit.a` → **exit 0**; run → **exit 0, 15/15** (`probe-persistence.log`)
3. `xcrun swiftc … p10t2-timecapsule-clock.swift …` → **exit 0**; run → **exit 0, 12/12** (`probe-timecapsule.log`)
4. `xcrun swiftc … p10t2-speech-faults.swift …` → **exit 0**; run → **exit 0, 15/15** (`probe-speech.log`)
5. `bridge/.venv/bin/python docs/merge-evidence/P10-T2/p10t2-bridge-blackbox.py` → **exit 0, 28/28** (`probe-blackbox.log`; disposable instances :18801/:18802/:18803 + dead :18999, dummy tokens, all killed in finally — R14)
6. `swift test --scratch-path .build-p10t2 --filter "TransportResilienceTests|SpeechPipelineTests|TelemetryMappingTests"` → **exit 0, 69/69** (`g3-batch1.log`)
7. `swift test … --filter "AudioSessionTests|CameraSourceSwitchingTests|FrameSourceContractTests|BackupCorruptionRoundTripTests|MediaStorageTests|JournalStorageTests"` → **exit 0, 79/79** (`g3-batch2.log`)
8. `swift test … --filter "AIFailureBehavior"` → **exit 0, 24/24** (`g3-batch3.log`)
9. `cd bridge && .venv/bin/python -m pytest -q test_bridge.py` → **exit 0, 10/10** (`g3-pytest.log`)
10. G4 fresh re-runs (see Gates) → all **exit 0** (`g4-independent.log`)

## Matrix result (docs/MERGE_FAULT_MATRIX.md)
**13 PASS · 4 BLOCKED-substituted (DEV-3 hardware slices: camera busy contention, real glasses disconnect mid-clip, real low battery/thermal, physical background/lock — each with documented VM substitute) · 0 FAIL · 0 crashes · 0 data loss.**
Permission-denied row: PASS at storage level (probe); iOS TCC prompt flow noted → P10-T3 per DEV-3.

## Notes / Deviations
- **DEV-1, DEV-3 applied as recorded.** No deviations from the Owned list. R1: no commits/push/state-changing git. R7: synthetic/dummy tokens only; bridge stderr captures IPv4-redacted (`bridge-*-stderr.log`); no real token file read/written (launcher injects dummy token; `~/.config/vision-bridge/token` untouched). R10: oracle repos untouched. R12: only owned paths written.
- **Probe-side correction (1 iteration, persistence probe):** bad-schema assertion initially expected top-level code 1; actual shape is code 2 wrapping underlying code 1 (the code-1 throw occurs inside the `do` block → outer catch rewraps). App behavior correct (fail-closed either way); probe assertion corrected to the real shape and documented in the probe comment.
- **Black-box driver corrections (2 iterations):** (1) `ws.receive()` returns WSMessage → `.data`; (2) rate-limit accounting — earlier wrong-token checks consume 2 of the 12 failure slots, so the bound engages mid-loop (limiter correct; check reworded); hard TCP abort replaced with public `ws.close()` (identical bridge disconnect path — documented substitution, no private transport access).
- **WS drop mid-utterance substitution:** public close instead of hard TCP abort; bridge disconnect path identical (`async for` exit → finally discard). Documented in matrix row 2.
- **Bridge-down SIGKILL:** real OS process (launcher) — true SIGKILL mid-session, ECONNREFUSED while dead, restart-on-same-port recovery verified. Audio worker disabled via `audio_python=/nonexistent` (no MLX load on memory-constrained host) — this also exercises the STT-503/TTS-skip degraded path.
- **TimeCapsuleEngine test gap (documented, not fixed):** no existing unit tests for the engine; Tests/** is read-only per dispatch → new standalone probe is the evidence (12/12). Orchestrator may want a committed test in a future task.
- **Manifest v1 scope limit (inherited, documented in P7-T4):** no per-file content hashes → same-size content corruption inside a backup bundle undetectable by design; truncated/zero-byte/missing/non-regular media all fail closed.