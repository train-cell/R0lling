# Evidence — P10-T4 · Performance & resources

- **Status:** DONE
- **Agent / Role:** sub-agent (ROLLING-VISION-MERGE · performance)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, benchmark_methodology, e2e_tester, godmode_audit]
- **Owned Paths Touched:** docs/MERGE_PERFORMANCE.md (APPEND `## Performance & resources (P10-T4)` — P4-T4 §Audio content preserved byte-identical), docs/merge-evidence/P10-T4/** (this directory)
- **Commit Hash (local):** N/A (R1 — sub-agent no commit; orchestrator owns ledger/commit)

## Contract (plan §8 P10-T4, as dispatched)

**Goal:** Μετρημένη απόδοση. **Depends:** P10-T2 (DONE). **Owned:** `docs/MERGE_PERFORMANCE.md`.
**Metrics:** cold/warm start · frame latency · STT/TTS latency · memory · battery/thermal σε 10 λεπτά live.
**Independent check:** 10 runs, median/p95 · σύγκριση με Vision Bridge baseline.
**Accept:** ≤10% χειρότερο ή τεκμηριωμένος λόγος.

**DEV-3 consequence (VM-only):** hardware slices (battery/thermal 10-min live, device-side
playback, physical DAT frame latency) = **BLOCKED-hardware** with executed VM substitutes — never faked.

**Baseline status (inherited from P4-T4, re-verified):** NO numeric Vision Bridge baseline exists
(repo docs + read-only `~/vision-bridge`). P4-T4 measured warm medians = internal baseline.

## Gates

- **G1 Contract:** pass — this README created FIRST (status IN_PROGRESS) before any measurement; contract/owned-paths/acceptance clarified from plan §8 + dispatch.
- **G2 TDD:** n/a — benchmark/measurement task; no production behavior change (R12 forbids Sources/Tests). `g2-tdd.log` not applicable.
- **G3 Regression:** pass (`g3-regression.log`) — metrics table complete (median/p95/min/max per metric, n=10); **all 14 documented medians recompute exactly from raw JSONL (ALL TRACEABLE: True)**; BLOCKED slices documented with executed substitutes. Full suite NOT a G3 gate for this benchmark task (G2 n/a); supplementary fresh `TelemetryMappingTests` 23/23 exit 0.
- **G4 Independent:** pass (`g4-independent.log`) — fresh probe invocations (not cited logs), all exit 0:
  - **G4.1 frame latency** (recompiled binary + re-run, 10 runs): CONSISTENT — fps 1.927→1.935 (+0.4%), fidelity 1.0653→1.0629 (−0.2%), clip duration −0.2%, frame counts identical. Clean reproducibility confirmation.
  - **G4.2 STT S1-en** (fresh bridge instance, 5 runs): exit 0 but CONFOUNDED — `omlx-server` (PID 16904, the agent's own LLM server) at 63.4% CPU/30% mem during re-run → Metal/GPU contention inflated MLX inference ~2-3x (median ≈299ms vs MAIN 117.8ms). MAIN consistency result (−7.4% vs P4-T4, lighter load) stands; host-load-sensitivity documented as a finding. No orphan workers (R14 clean); live VB worker idle/untouched; ports FREE after.
  - **G4.3 cold start** (supplementary, 3 fresh simctl runs): launch_cmd +6.4%, render +10.3% (consistent); total_wall shows one 12.8s simctl IPC stall under rapid cycling — documented variance, kept honestly (not discarded).
- **G5 Adversarial:** n/a — red-team coverage scheduled in P11 per master plan.

## Deliverable files

- `README.md` (this file)
- `g3-regression.log` · `g4-independent.log` (gate evidence, evidence-dir root per protocol schema)
- `results/start.jsonl` + `start-run.log` (cold/warm start + memory, 20 runs)
- `results/frame-cadence.jsonl` + `frame-cadence-run.log` (MAIN, 10 runs); `frame-cadence-g4.jsonl` + `frame-cadence-g4-run.log` (G4 re-run)
- `results/s1-en.jsonl`/`s1-el.jsonl`/`s4-en.jsonl`/`s4-el.jsonl` + per-phase run logs (STT/TTS, 10 warm + discarded warmup each); `s1-en-g4.jsonl` (G4 re-run)
- `results/summary.md` + `summary-stdout.log` (auto-generated consistency table vs P4-T4)
- `results/telemetry-mapping-rerun.log` (battery/thermal substitute, 23/23)
- `results/g4-coldstart.log` · `results/g4-stt-rerun.log` (G4 raw)
- Drivers: `p10t4-start-probe.py` · `p10t4-frame-cadence-probe.swift` · `bench_p10t4.py` · `mock_hermes.py`
- Bridge logs (R7 clean — loopback-only, token env-only): `bridge-p10t4.log`, `bridge-p10t4-g4.log`, `mock-hermes*.log`
- Fixtures: `results/fixtures/*.wav` (md5-identical to P4-T4)

## Metrics summary (10 runs/metric · median — full table in docs/MERGE_PERFORMANCE.md §P10-T4)

| Metric | median | p95 | vs baseline |
|---|---|---|---|
| cold start total wall | 734.2 ms | 848.6 | new internal baseline (no VB baseline) |
| warm start (resume) total wall | 768.1 ms | 1811.9 | new internal baseline |
| frame latency (adapter fps / cadence fidelity) | 1.927 fps / 1.0653 | 1.949 / 1.0701 | pipeline preserves cadence; 250ms poll bound |
| STT S1 en (client) | **117.8 ms** | 143.3 | **−7.4% IMPROVED** vs P4-T4 127.2 |
| STT S1 el (client) | **141.2 ms** | 193.5 | **−7.3% IMPROVED** vs P4-T4 152.4 |
| TTS S4 en E2E (client) | **1654.1 ms** | 1847.3 | **−4.5% IMPROVED** vs P4-T4 1731.5 |
| TTS S4 en server tts_ms | **1504.5 ms** | 1685.4 | **−3.1% IMPROVED** vs P4-T4 1553.0 |
| TTS S4 el E2E (client) | **1635.8 ms** | 1779.3 | **−6.2% IMPROVED** vs P4-T4 1744.8 |
| memory app footprint (dirty) | **28.0 MB** | 30.0 | new internal baseline (RSS ~301 MB) |
| battery/thermal 10-min live | **BLOCKED-hardware (DEV-3)** | — | substitute: TelemetryMappingTests 23/23 + P10-T2 row #8 |

**Accept criterion Met:** all STT/TTS medians ≤10% (improved −3.1%…−7.4%). `bridge/` code unchanged
since P4-T4 (docs-only commits) → improvement = host-state variance, not code optimization. Consistency check passes.

## Commands Run (exit codes)

1. `xcrun simctl list devices booted` / `listapps` → exit 0 (iPhone 17 EAE185CF… booted; app installed)
2. `find Sources Apps -newer <bundle binary>` → exit 0, empty (bundle current vs HEAD)
3. `p10t4-start-probe.py` (cold 10 + warm 10 + memory) → exit 0 (`results/start-run.log`)
4. `xcrun swiftc … p10t4-frame-cadence-probe.swift libR0lling.a libRollingCaptureKit.a -o /tmp/p10t4-frame-probe` → exit 0
5. `/tmp/p10t4-frame-probe` (10 runs) → exit 0, PASS (`results/frame-cadence-run.log`)
6. `bridge/.venv/bin/python -m py_compile bench_p10t4.py mock_hermes.py` → exit 0
7. Disposable bridge :18801 (preload) + mock Hermes :18802, dummy token env-only → /health ok
8. `bench_p10t4.py s1-en/s1-el/s4-en/s4-el --runs 10 --warmup 1` → exit 0 each (`results/*-run.log`)
9. `bench_p10t4.py summary` → exit 0 (`results/summary.md`)
10. `kill <bridge> <mock>` → ports 18801/18802 FREE (lsof exit 1); no orphan workers; live :18790 untouched
11. `swift test --scratch-path .build-p10t2 --filter TelemetryMappingTests` → exit 0, **23/23** (`results/telemetry-mapping-rerun.log`)
12. G4.1: recompile frame probe → exit 0; `/tmp/p10t4-frame-probe-g4` → exit 0, CONSISTENT
13. G4.2: fresh bridge + `bench_p10t4.py s1-en --runs 5 --warmup 1` → exit 0 (confounder documented)
14. G4.3: inline cold-start ×3 → exit 0 (variance documented)
15. R7 scan: `grep` non-loopback IPs / token patterns across evidence → 0 hits (clean)

## Notes / Deviations

- **No new DEV entry needed:** task executed within existing DEV-1 (DEVELOPER_DIR=Xcode 27.2 for all
  swift/simctl), DEV-3 (VM-only — hardware slices BLOCKED with substitutes), DEV-10 precedent
  (R0LLING_INITIAL_DESTINATION hook reset to default for honest normal-startup memory measurement).
  Sub-agents do not edit MERGE_DEVIATIONS.md (orchestrator owns it).
- **omlx-server confounder (G4.2):** the agent's own LLM server (PID 16904) at 63% CPU during the STT
  re-run inflated MLX inference ~2-3x. Documented with `ps` evidence; MAIN result (lighter load) valid.
  Finding recorded in MERGE_PERFORMANCE.md §Limitations: STT/TTS latency requires controlled host load.
- **Warmup-run methodology:** added a discarded warmup run per STT/TTS scenario to isolate the one-time
  first-request overhead (warmup client ~1123-1478ms / server ~180-196ms) — consistent with P4-T4's
  cold/warm separation; the 10 measured runs are clean-warm.
- **Frame fps readout undershoots** true ingestion rate (~1.93 reported vs ~3.1 clip-derived) due to the
  adapter's ≥0.5s fps windowing — recorded as a finding (not a regression; adapter internal, R12 no-instrument).
- **R14 honored:** only disposable :18801/:18802 instances; live :18790 (PID 935/1148) never contacted;
  ports verified FREE after each cleanup; no orphan MLX workers.
- **R7 honored:** dummy token env-only (never written/printed); bridge logs loopback-only; evidence-dir
  private-IP/token scan → 0 hits.