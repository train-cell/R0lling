# Evidence — BND-1

- **Status:** DONE
- **Agent / Role:** orchestrator (completed personally after two sub-agent attempts died on host
  Metal/GPU OOM during sim builds — DEV-16 candidate). The sub-agent opened this evidence IN_PROGRESS
  and captured the G2 RED phase (`g2-tdd.log`); the orchestrator executed the remediation, the G2
  GREEN phase, G3/G4, the probe fixes, and the commit. Ledger id BND-1 (post-audit §4 boundary remediation).
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, tdd_guide, architect]
- **Owned Paths Touched:** Sources/R0lling/Glasses/MetaGlassesAdapter.swift (rewritten simulation-only),
  Sources/R0lling/Glasses/MetaDATStreamBridge.swift (DELETED), Sources/R0lling/Glasses/GlassesAdapterFactory.swift
  (comment only), Sources/R0lling/UI/SettingsView.swift (gate line), Tests/R0llingTests/BND1BoundaryGuardTests.swift
  (NEW), Tests/R0llingTests/MetaGlassesComplianceTests.swift (removed superseded bridge test),
  Tests/R0llingTests/MetaGlassesLiveAdapterTests.swift (comment only), verification/run_portable_source_probes.sh
  (removed meta-dat block), verification/meta_dat_bridge_probe.swift (DELETED),
  verification/run_glasses_connection_cancellation_probe.sh (shim swap + portable timeout), docs/merge-evidence/BND-1/**
- **Commit Hash (local):** see §13 ledger row BND-1 (R1 — orchestrator owns the commit; no push).

## Violation (audit finding)

Master plan §4 dependency boundary: «R0lling ΔΕΝ κάνει import MWDATCore/MWDATCamera
απευθείας· όλο το DAT lifecycle περνά μέσα από το RollingCaptureKit».

`grep -rn "import MWDAT" Sources/R0lling/` (pre-fix, verified):

```
Sources/R0lling/Glasses/MetaDATStreamBridge.swift:4:import MWDATCore
Sources/R0lling/Glasses/MetaDATStreamBridge.swift:5:import MWDATCamera
```

Only file in Sources/R0lling with direct MWDAT imports. Package.swift's R0lling-target
comment documents the intent: «MetaDATStreamBridge keeps its imports until P3-T1 rewires
Glasses» — P3-T1 built the newer live path (LiveMetaGlassesAdapter + GlassesAdapterFactory
+ CaptureKit RayBanManager/LiveGlassesTransport, wired into AppState in P7-T1/P7-T2) but
left the superseded bridge in place. BND-1 completes that rewire.

## Approach chosen: (b) — remove the superseded live path (EXECUTED)

**Decision:** MetaGlassesAdapter becomes simulation-only per D4; SettingsView:105's gate
repoints to `GlassesAdapterFactory.isLiveGlassesAvailable` (CaptureKit
`LiveGlassesAvailability.isDATLinked` — no direct MWDAT import); `MetaDATStreamBridge.swift`
and its private helper `MetaDATH264Encoder.swift` are deleted.

**Rationale (vs option (a) — rewrite bridge internals on CaptureKit seams):**
1. Every live hook of the bridge was permanently fail-closed: `einaiLiveYlopoiimeno` is a
   hardcoded `false`, so `MetaGlassesAdapter` could never leave simulation, and audio/IMU
   hooks always threw «δεν έχει γίνει wire». Option (a) would preserve a shim whose every
   live method still throws — dead abstraction, no behavior change (Karpathy: simplicity).
2. R8 feature mapping — nothing is lost:
   - Live DAT connection/streaming/photo → `LiveMetaGlassesAdapter` (P3-T1) over
     `LiveGlassesTransport`/`RayBanManager` (CaptureKit), selected by
     `GlassesAdapterFactory.makeAdapter` and wired in `AppState.setGlassesSimulationMode`
     (P7-T1/P7-T2, H-1 simulator gate intact).
   - Registration flow (old codes 4012 etc.) → RayBanManager runs registration inside its
     own start()/connect flow (documented in GlassesAdapterFactory header + LiveMetaGlassesAdapter).
   - Camera-permission handoff (old `zitaCameraPermissionMetaAIHandoff`) → RayBanManager
     requests permission inside start() (documented no-op on LiveMetaGlassesAdapter).
   - H.264 raw-video ingestion (old `MetaDATH264Encoder`, referenced ONLY by the bridge) →
     superseded: the live path consumes RayBanManager JPEG frames (independently decodable,
     pinned by MetaGlassesLiveAdapterTests). Encoder deleted with the bridge.
   - Simulation fallback → `MetaGlassesAdapter` simulation path untouched (D4 default).
3. Post-fix invariant: `grep -rn "import MWDAT" Sources/R0lling/` = ZERO hits, locked by
   `Tests/R0llingTests/BND1BoundaryGuardTests.swift` (source-scan, red-first).

**Execution notes (orchestrator):**
- The sub-agent's partial edit had deleted the 3 live-only bookkeeping properties
  (`reconnectAttempts`, `lastDATFrameTimestamp`, `datFrameIntervals`) but left their usages in the
  live ingestion loop → the working tree did not compile. The orchestrator completed the rewrite:
  `MetaGlassesAdapter` is now unambiguously simulation-only (no `#if canImport(MWDAT*)` live
  branches, no bridge references, `isSimulationMode == true`, `toggleSimulationMode` a documented
  factory-owned no-op), which removes all usages of those properties consistently.
- Guard tests (a)+(b) are naive substring scans over Sources/R0lling **including comments**, so the
  literal strings `import MWDAT` and `MetaDATStreamBridge` were purged from every comment under
  Sources/R0lling (adapter header, factory header) — not just from code.
- `verification/run_glasses_connection_cancellation_probe.sh` compiles the real adapter against a
  shim; its `MetaDATStreamBridge` shim was replaced with a minimal `GlassesAdapterFactory` shim
  (the adapter's only new dependency), and its bare `timeout 5` call was made portable (GNU
  `timeout` on Linux CI; direct run on macOS) — the pre-existing `timeout` incompatibility had
  nothing to do with BND-1 but blocked running the probe on this host.

**Note:** Package.swift keeps the iOS-conditioned MWDAT product dependencies on the R0lling
target. They are still REQUIRED: `GlassesAdapterFactory.makeAdapter` and the
`RayBanManager: LiveGlassesTransport` extension in `LiveMetaGlassesAdapter.swift` are
`#if canImport(MWDATCore) && canImport(MWDATCamera)`-guarded, so the dependency must stay for
`canImport` to resolve on DAT-linked iOS builds. Package.swift is NOT an owned path (R12) and was
left untouched; no removal is needed.

## Gates
- **G1 Contract:** pass (this README opened IN_PROGRESS first — DEV-9 lesson)
- **G2 TDD (Red → Green):** PASS — `g2-tdd.log` (RED: 3 tests / 2 failures on the §4 scans;
  GREEN: 3 tests / 0 failures after remediation)
- **G3 Regression:** PASS — `g3-regression.log` (full suite 910/910 green, 0 failures; RCKT 304 +
  R0lling 606; compile clean, only pre-existing warnings) + **sim build SUCCEEDED** (iOS Simulator,
  single attempt, SIMBUILD_EXIT=0, .app universal binary produced — DEV-16 env blocker did NOT
  materialize under 50% free memory / single process)
- **G4 Independent Check:** PASS — `g4-independent.log` (fresh boundary grep zero hits; portable
  cancellation probe PASS; guards 5/5; live capability preserved)
- **G5 Adversarial:** n/a (boundary remediation, not in dispatch scope)

## Residuals / findings for orchestrator
1. **PRE-EXISTING (NOT caused by BND-1), discovered during this task:**
   `verification/run_portable_source_probes.sh` first block (ai-privacy-flow) fails to compile
   `Sources/R0lling/AI/AIRouter.swift`, which has `import RollingCaptureKit` (in HEAD since the P8
   routing merges) and genuinely uses RCKT types (`AIRoutingPolicy`, `AIRoutingDecision`,
   `AIRoutingAvailability`, `AIRoutingFailureReason`, `AIRoutingModality`). The portable probe
   compiles individual files with swiftc and never provides the RollingCaptureKit module, so this
   block has been broken since P8-T1/P8-T4 — independent of §4/BND-1. It was never caught because
   CI is PENDING/never pushed (R1) and the five `verify_*.py` guards do not run this script.
   Fixing it properly requires building/providing the RCKT module to that swiftc invocation
   (non-trivial) or splitting AIRouter's routing types out of the probe's file set. **Deferred as
   out-of-BND-1-scope**; recommended as a separate follow-up. The BND-1-relevant probe
   (`run_glasses_connection_cancellation_probe.sh`) compiles and PASSES.
2. `verification/run_on_device_vision_probe.sh` also uses a bare `timeout` (same pre-existing macOS
   incompatibility) and is a hardware probe — BLOCKED under DEV-3 (VM-only) regardless. Left
   untouched (out of scope; not runnable on VM).

## Commands Run
```
# G2 GREEN (guard tests, warm build)
DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer swift test --scratch-path .build-bnd1 --filter BND1BoundaryGuardTests
# G3 full regression
DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer swift test --scratch-path .build-bnd1
# G4 independent
grep -rn "import MWDAT" Sources/R0lling/            # zero hits
grep -rn "MetaDATStreamBridge" Sources/R0lling/     # zero hits
bash verification/run_glasses_connection_cancellation_probe.sh   # PASS
for g in all_subsystems theme_apple_meta_compliance assistant_chat_context transcript_keyword_tagging ui_source_contracts; do python3 verification/verify_$g.py; done   # 5/5 PASS
```

## Notes / Deviations
- DEV-1 applies (DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer for swift/xcodebuild).
- DEV-3 applies (VM-only; no device probes in this task's gates). The two earlier sub-agent sim-build
  attempts died on host Metal/GPU OOM (oMLX ~37GB + concurrency) — a DEV-16 candidate. The
  orchestrator's single sim-build attempt SUCCEEDED (50% free memory, single process), so DEV-16 did
  NOT materialize for BND-1 and no deviation entry is required; the iOS app builds clean with the
  remediation in place.
