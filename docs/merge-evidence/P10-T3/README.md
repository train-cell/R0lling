# Evidence — P10-T3 · Device E2E matrix (Xcode + Device Hub)

- **Status:** DONE
- **Agent / Role:** sub-agent (ROLLING-VISION-MERGE · device-matrix)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, e2e_tester, benchmark_methodology, a11y, godmode_audit]
- **Owned Paths Touched:** docs/DEVICE_TESTS.md (MODIFY), docs/merge-evidence/P10-T3/** (create)
- **Commit Hash (local):** N/A (R1 — sub-agent no commit)

## Contract (plan §8 P10-T3, as dispatched)

Contract scenarios (14): registration, camera, mic, server STT, TTS, assistant reply,
journal save, clip, Obsidian, backup/restore, HealthKit, encrypted stores, interruption,
lock/background. Ideal = REAL taps on real hardware via Xcode/Device Hub.

**DEV-3 consequence (user policy, VM-only):** physical hardware E2E is PROHIBITED.
Deliverables:
1. `docs/DEVICE_TESTS.md` matrix extended per contract scenario with honest status —
   `BLOCKED-hardware (DEV-3)` where physical taps are required, or `VM-executed` /
   `VM-substituted` with evidence where a VM-feasible proof exists.
2. **MockDevice MCP evaluation** (DAT 1.1.0 bundled `mockdevice_mcp_server.py`):
   feasibility IN THIS VM — locate in resolved DAT package, determine run path
   (plugin registration), execute DAT-dependent scenarios through it with logs if
   feasible; else exact reason + substitute used.
3. Simulator-level UI flow evidence where headless taps are blocked: DEV-10 hook
   (`R0LLING_INITIAL_DESTINATION`) + simctl screenshots for key flows (assistant
   destination, settings sections), documenting the tap-automation limitation.

## Gates

- **G1 Contract:** pass (this README created FIRST, before any other work)
- **G2 TDD:** n/a (documentation/evaluation task — no production behavior change)
- **G3 Regression:** n/a per dispatch (no code touched). Branch-head regression state inherited
  from P10-T1 (870/870, sim BUILD SUCCEEDED — docs-only commits since) + two fresh runs this
  task: `g3-context.log`, `g4-testfilter.log`, `g4-probe-rerun.log`.
- **G4 Independent:** pass (`g4-independent.log`) — 4 fresh methods, all exit 0:
  (a) persistence probe RECOMPILED + re-run (ALL PASS), (b) encrypted-store filter 28/28,
  (c) MockDevice MCP claim re-check (0 mcp files both checkouts, 0 machine-wide, plugin not
  installed, app links no mock product), (d) 3 fresh sim launches + screenshots (PIDs 90547/
  90608/90655, all alive, PNGs visually verified).
- **G5 Adversarial:** n/a

## Deliverable files

- `README.md` (this file)
- `mockdevice-mcp-evaluation.md` — MockDevice MCP feasibility: **NOT FEASIBLE in this VM**
  (B1 script absent from resolved package + plugin not installed; B2 app hosts no test server,
  fix forbidden by R12) + rejected alternative + substitutes used
- `sim-ui-evidence/p10t3-{assistant,settings,journal}-2026-12-09.png` — fresh rendered UI
- `g4-independent.log`, `g4-probe-rerun.log`, `g4-testfilter.log`, `g4-mockdevice-recheck.log`
- `g3-context.log` — branch-head suite/build state reference
- (G4.a probe binary intentionally NOT stored — 24 MB; reproducible verbatim via Commands Run #9)

## Matrix outcome (docs/DEVICE_TESTS.md §5)

14 contract scenarios: **6 BLOCKED-hardware (DEV-3)** · **4 VM-executed** · **4 VM-substituted**
· 0 false pass · 0 crashes · 0 data loss. Headless tap automation documented BLOCKED with the
DEV-10 `R0LLING_INITIAL_DESTINATION` substitution (3 destinations rendered + screenshot-verified).

## Commands Run

1. `git ls-tree --name-only HEAD` + `find … -iname "*mcp*"` (both DAT checkouts) → exit 0, 0 hits
2. `mdfind -name mockdevice_mcp_server` → 0 hits; `python3 -c …known_marketplaces.json` → ['claude-plugins-official']
3. `grep -c MWDATMockDevice Package.swift` → 0; `grep -rn startTestServer Sources/ Tests/` → 0
4. `xcrun simctl bootstatus EAE185CF… -b` → exit 0
5. `xcrun simctl install …/build-sim/…/R0llingApp.app` → exit 0
6. `simctl spawn … launchctl setenv R0LLING_INITIAL_DESTINATION {assistant,settings,journal}` → exit 0 ×3
7. `simctl launch com.personal.r0lling` → exit 0 (PIDs 90547, 90608, 90655); terminate between → exit 0 ×2
8. `simctl io … screenshot` ×3 → exit 0; `launchctl list` alive checks → status 0
9. `xcrun swiftc … p10t2-persistence-faults.swift libR0lling.a libRollingCaptureKit.a -o p10t3-persistence-reprobe` → exit 0
10. `./docs/merge-evidence/P10-T3/p10t3-persistence-reprobe` → exit 0 (ALL PASS)
11. `swift test --scratch-path .build-p10t2 --filter "EncryptedDiaryStoreTests|KeychainSecretStoreTests|ShamirKeyShardEngineTests"` → exit 0 (28/28)
12. G4.c combined re-check script → exit 0

## Notes / Deviations

- DEV-3 (VM-only policy) governs every hardware-dependent row; hardware matrix = documented
  BLOCKED, never faked. No deviation added to MERGE_DEVIATIONS.md (none needed: task executed
  within existing DEV-1/DEV-3/DEV-10 precedents; sub-agents do not edit the deviations ledger —
  orchestrator owns it).
- DEV-10 precedent (R0LLING_INITIAL_DESTINATION hook) reused for headless-tap substitution.
- DEV-1 (DEVELOPER_DIR=Xcode 27.2) for all swift/simctl invocations.
- R14 honored: no bridge instance launched by this task (STT/TTS/assistant rows cite P10-T2/P4-T2
  disposable-instance evidence; :18790 never contacted).