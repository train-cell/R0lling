# Evidence — P7-T4 · Backup / Obsidian / corruption

- **Status:** DONE
- **Agent / Role:** sub-agent (ROLLING-VISION-MERGE)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, tdd_guide, cv_migration
- **Owned Paths Touched:** Tests/R0llingTests/BackupCorruptionRoundTripTests.swift (NEW, 9 tests), docs/merge-evidence/P7-T4/**. Production delta: **NONE** — `BackupRestoreEngine.swift` and `Obsidian/**` required no changes (engine already fail-closed; Obsidian format already byte-stable — P7-T4 *proves* preservation per contract, it does not alter behavior).
- **Commit Hash (local):** N/A (R1: no commits by sub-agent)

## Contract (plan §8 P7-T4)
Backup round-trip με νέα media/entries · Obsidian format αμετάβλητο · corrupted JSON fails closed χωρίς overwrite. **All three proven** (tests + independent probe).

## Gates
- **G1 Contract:** pass (README opened before code changes, per DEV-9)
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — 2 round-trip tests genuine RED (cache-vs-disk date-resolution divergence, finding F-P7T4-1) → test-side reference-point correction (1 iteration) → GREEN 9/9. 7 characterization tests green from start (document existing fail-closed behavior + format stability; NOT counted as G2 reds per protocol §2).
- **G3 Regression:** pass (`g3-regression.log`) — baseline d42c923+delta: **865/865**; final-state b8a9870+delta (tree healed, retry per instruction): **870/870** = RCKT 304 + R0lling 566, 0 failures; guards **5/5 exit 0** on both copies. Isolated-copy pattern (git archive, read-only) because main tree carried other agents' transiently-broken in-flight work at task start (98 compile errors, zero in P7-T4 files).
- **G4 Independent Check:** pass (`g4-independent.log`) — two-process standalone probe (public API only, no XCTest): stage seeds P7-T1 captures via the REAL importer stack → verify (fresh process) restores into clean target: entries+media byte-identical vs on-disk truth, corrupted manifest fails closed (typed error, pre-seeded target untouched, no leftovers), Obsidian export parsed at file level (frontmatter/markers/attachment links → byte-identical vault files). **26/26 ALL PASS**. Simulator-container variant: documented substitution (UI-driven flow, headless taps blocked per DEV-10 precedent; DEV-3 VM-only respected — nothing physical attempted).
- **G5 Adversarial:** n/a (not assigned)

## Commands Run (all with DEVELOPER_DIR per DEV-1; exit codes)
1. `swift test --scratch-path .build-p7t4-iso --filter BackupCorruptionRoundTripTests` (isolated copy) → RED run3 exit 1 (2 failures) → GREEN run4 **exit 0, 9/9**
2. `swift test --scratch-path .build-p7t4-g3` (git archive d42c923 + delta) → **exit 0, 865/865**
3. `swift test --scratch-path .build-p7t4-final` (git archive b8a9870 + delta, final-state retry) → **exit 0, 870/870**
4. `python3 verification/verify_{all_subsystems,assistant_chat_context,theme_apple_meta_compliance,transcript_keyword_tagging,ui_source_contracts}.py` → **5/5 exit 0** (baseline + final-state copies)
5. `xcrun swiftc … p7t4-backup-restore-probe.swift libR0lling.a libRollingCaptureKit.a -o p7t4-probe` → **exit 0**
6. `./p7t4-probe stage <work>` → **exit 0**; `./p7t4-probe verify <work> <target> <vault>` → **exit 0, 26/26 PASS**

## Findings / Deviations
- **F-P7T4-1 (for orchestrator; owner = JSONFileStorageService, NOT a P7-T4 path):** `saveEntry` caches full-precision dates in memory while flushing second-resolution `.iso8601` to disk; the backup manifest applies the same system-wide resolution, so in-session backup→restore yields second-precision dates vs the source's in-memory cache (identical to what any app restart produces). Empirical proof: `datecheck.swift` (Date .123456 → "…T13:20:09Z"). Round-trip tests therefore assert against ON-DISK truth (the persisted record) — full-Equatable assertion preserved, reference point = the component boundary P7-T4 owns. Fixing manifest encoding alone would change the wire format without fixing the root cause (journal.json truncation) — rejected as symptomatic (R8/R12).
- **Scope limit (honest, documented):** manifest v1 carries `byteSize` but no per-file content hashes → same-size content corruption inside a bundle is undetectable by design. Truncated / zero-byte / missing / non-regular (directory/symlink) media all fail closed with typed errors (unit tests + probe).
- **Probe-side quirk (not an app defect):** Foundation `resolvingSymlinksInPath()` maps `/private/var/…` → `/var/…` for the DARWIN user-temp area; the bridge canonicalizes the vault root by design. Probe compares canonical paths; unit tests unaffected (TMPDIR already /var-form). Byte-level evidence in `g4-independent.log`.
- DEV-1, DEV-3 applied as recorded; DEV-9 lesson honored (G1-first). No deviations from the Owned list. R1: no commits/push/state-changing git (git archive = read-only). R7: synthetic fixtures only.