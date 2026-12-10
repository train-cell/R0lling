# Evidence — P7-T1 · Capture → journal

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, tdd_guide, cv_migration
- **Owned Paths Touched:**
  - `Sources/R0lling/App/AppState.swift` (MODIFIED, +115/−21 — factory-based glasses adapter selection + capture→journal router)
  - `Sources/R0lling/Persistence/JournalMediaImporter.swift` (MODIFIED, +216/−0 — purely additive: CaptureJournalPayload/Importer/Error/Outcome seam)
  - `Tests/R0llingTests/CaptureJournalIntegrationTests.swift` (NEW, 416 lines — 12 tests, TDD red→green)
  - `docs/merge-evidence/P7-T1/**` (this directory: README, g2-tdd.log, g3-regression.log, g4-independent.log, standalone probe source, 3 screenshots)
- **Commit Hash (local):** N/A — orchestrator commits (R1: this agent made no git state changes). Base HEAD at task start: `843fbda`; parallel P8-T1 committed `1e8ff0d` mid-task (AI/Transport paths only — zero overlap, verified via `git show --stat`).

## Gates
- **G1 Contract:** pass — evidence opened IN_PROGRESS before any edit (G1-first per DEV-9 correction). Goal/owned paths/contract per master plan §8 P7-T1 + dispatch prompt. Contract: `EntrySource` (.glasses/.voice/.ai), attachments from frames/high-res, dedupe, καμία σιωπηλή απώλεια. Acceptance: red→green tests + full suite + guards + sim build + terminate/reopen recovery + journal file export/read-back; manual flows BLOCKED per DEV-3 (documented, never faked).
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — RED: 12 tests written FIRST → compile-fail "cannot find type 'CaptureJournalPayload' in scope" (10 error lines), exit 1 (legitimate red, P3-T1/P6-T2 precedent). GREEN: 12/12 first production run after ONE correction iteration (AppState.swift:355 actor-isolated `configuredBufferTargetSeconds` needed `await` — compile error, my bug). Refactor: none needed beyond the documented seam.
- **G3 Regression:** pass (`g3-regression.log`) — full suite `swift test --scratch-path .build-p7t1`: **RollingCaptureKitTests 296/296 + R0llingTests 486/486 = 782/782, exit 0** (R0lling baseline 474 at P6-T4 + my 12; RCKT 282 + P8-T1's 14 in-flight-then-committed AIRoutingPolicyTests). Re-run at final tree (HEAD 1e8ff0d + my diff): EXIT=0, R0lling 486/486 explicit. 5 guards each exit 0 twice (mid + final tree): verify_all_subsystems, verify_assistant_chat_context, verify_theme_apple_meta_compliance, verify_transcript_keyword_tagging, verify_ui_source_contracts (113 Swift files; pinned simulation-mode string intact). Sim build: `xcodegen generate` exit 0 + `xcodebuild … BUILD_DIR=${PWD}/build-sim-p7t1` **BUILD SUCCEEDED** exit 0 (first attempt; the only warning context was pre-existing LiveMetaGlassesAdapter.swift:436, P3-T1 file, untouched).
- **G4 Independent Check:** pass with documented blocked sub-checks (`g4-independent.log` + 3 screenshots) — (a) standalone two-process probe (XCTest-independent, public API only): process 1 saves a .glasses capture through the REAL JSONFileStorageService/MediaStorageService/CaptureJournalImporter and EXITS; process 2 (fresh) recovers the entry, verifies source/content/attachment bytes == frame bytes, and dedupes the identical capture post-restart — 7/7 PASS; (b) simulator lifecycle (iPhone 17 EAE185CF-3E58-405F-BD6F-AB0AB2BDE439, DEV-3 VM-only): seeded today-dated capture entry (probe-written) → terminate → reopen renders it in the journal tab with decoded thumbnail + LOCAL FILE chip (g4b-journal-reopen1.png) → terminate → reopen again, still recovered (reopen2.png), app alive both launches, zero r0lling crash reports; (c) file-level export read-back: container journal_v1.json parsed (schemaVersion 1, 1 entry, source=glasses, content verbatim) + attachment meta byteSize == disk bytes (706) + SOI/EOI valid. BLOCKED (never faked): interactive tap-driven UI save (no simctl tap injection / no a11y permission — P5-T3/P6-T1 precedent; substitution = probe-seeded entry rendered by the app), live DAT capture on simulator (DEV-3 + H-1), physical device (DEV-3).
- **G5 Adversarial:** n/a — not in P7-T1 gates (per dispatch).

## Commands Run
1. `swift test --scratch-path .build-p7t1 --filter CaptureJournalIntegrationTests` (RED) → exit 1 — cannot-find-type compile fail (g2-tdd.log §RED)
2. Same filter after implementation (GREEN) → exit 0 — **12/12** (one correction iteration: missing `await`)
3. `swift test --scratch-path .build-p7t1` (full suite, mid) → exit 0 — 296 + 486 = 782/782
4. Guards ×5 separately → each exit 0 (mid + final tree, twice)
5. `xcodegen generate` (Apps/R0llingApp) → exit 0; `xcodebuild build -scheme R0llingApp -destination 'generic/platform=iOS Simulator' BUILD_DIR=${PWD}/build-sim-p7t1 CODE_SIGNING_ALLOWED=NO` → **BUILD SUCCEEDED** exit 0
6. `xcrun swiftc … capture-journal-persistence-probe.swift libR0lling.a libRollingCaptureKit.a` → exit 0 (first try; recompiled once after decodable-fixture upgrade)
7. `probe save <dir>` → exit 0; `probe verify <dir>` (fresh process) → exit 0 — ALL PASS 7/7
8. `xcrun simctl boot/bootstatus/install/launch/terminate/screenshot/spawn launchctl setenv/get_app_container/shutdown` ×iPhone 17 → exits 0; alive checks (launchctl list) status 0 both reopens
9. Container journal read-back (python3 json parse + media byte check) → exit 0; crash scan → 0 r0lling reports
10. `swift test --scratch-path .build-p7t1` (FINAL tree HEAD 1e8ff0d + diff) → exit 0 — R0lling 486/486 explicit
11. `git status --short` scope proof → only owned paths modified/added (R12); P8-T1's 1e8ff0d verified non-overlapping

## Notes / Deviations

### EntrySource + attachment + dedupe design (contract semantics)
- **EntrySource:** the existing `EntrySource` enum already carries `.glasses`/`.voice`/`.ai` (Core/Models.swift) — no schema change. The capture→journal seam accepts any `EntrySource` (type-system-validated); the contract's three are the capture-path sources.
- **Attachments:** `CaptureJournalPayload.frameJPEG`/`.highResJPEG` (Data?) → persisted as `.photo` MediaAttachments via the existing `MediaStorageService.saveMediaFile`; `captureTimestamp` set to the payload capture time (never save time). Structural JPEG gate (SOI `FF D8` + EOI `FF D9`, P3-T2 oracle precedent) rejects empty/garbage/non-JPEG containers with typed errors BEFORE anything touches storage — a corrupt capture can never become a fake photo.
- **Dedupe:** capture identity = SHA-256 over (source, resolved content, sorted attachment byte hashes); timestamp deliberately excluded so a retried identical capture dedupes. Existing entries whose media files are missing/unreadable are never deduped against (unverifiable → a duplicate is visible; a silent loss is not). `.dyploplotypo(existingEntryID:)` is an honest visible skip, never silent.
- **No silent loss:** every path is typed — `.apothikeftike(entry)` / `.dyploplotypo(id)` / `.paraleipthike(.kenoPayload)` or a thrown `CaptureJournalImportError`/storage error; media saved before a failed commit is rolled back (no orphans); the original error is never swallowed. AppState.journalCaptureOutcome toasts each outcome honestly (addNote pattern) and returns Bool only for saved.

### AppState wiring (handoffs absorbed)
- **P3-T1 item 1:** `glassesAdapter` stays the concrete simulation adapter (SettingsView calls the concrete-type-only `setBufferTargetSeconds` through it — SettingsView is NOT owned here, R12); NEW `activeGlassesAdapter: any MetaGlassesAdapterProtocol` = the factory-selected adapter every glasses operation routes through (the handoff's sanctioned "live variant" branch). Live instance retained in `liveGlassesAdapter`, constructed via `GlassesAdapterFactory.makeAdapter(simulationModeRequested: false, …)`.
- **P3-T1 item 2:** `setGlassesSimulationMode` RE-SELECTS via the factory (never `toggleSimulationMode` on a live no-op); switching back to simulation tears down the live adapter (stop+disconnect, state reset — no zombie stream); the old misfiring toast now fires only when selection actually stays in simulation.
- **P3-T1 item 3:** the `cameraPermissionConfirmed` flow already routes through the protocol hook `requestCameraPermissionAfterUserConfirmation()` — now on the ACTIVE adapter. Adapter-side wiring of the live no-op to `RayBanManager.requestCameraPermission()` (P3-T3 handoff) lives in Glasses/** — NOT owned here → residual handoff H-P7T1-1.
- **P3-T1 item 4:** `MetaGlassesAdapter.normalizedBufferTarget` untouched and still the shared normalization (factory call passes `configuredBufferTargetSeconds`).
- **H-2 (partial):** `isSimulationMode` is now factory-truthful after selection; app-level SessionViewModel lifetime + device-state-seam real value need UI/Capture consumption changes (NOT owned) → residual handoff H-P7T1-2. **H-1:** simulator gate in `setGlassesSimulationMode` mirrors P6-T1's honest factory gate (Wearables.configure fails in sim; every later `.shared` access fatal) until the DAT owner exposes a readiness signal → residual handoff H-P7T1-3.
- **H-P6T2-1/-2 (ModeManager live sync, frame-source picker):** need SettingsView/SessionViewModel consumption ownership → residual handoffs H-P7T1-4 (documented, not absorbed — R12).

### Concurrency / environment notes
- Parallel P8-T1 (wave 8) committed `1e8ff0d` mid-task; their files were in-flight during my first suite run and are now committed. `git show --stat` proves zero overlap with owned paths; final-tree suite + guards re-run green.
- DEV-1: all swift/xcodebuild/simctl commands with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer`.
- DEV-3: VM-only testing; physical-device and live-DAT checks recorded BLOCKED, never faked.
- `g4b-journal-after-seed.png` is an INTERMEDIATE-state screenshot (structural-only fixture → honest "MISSING/Δεν αποκωδικοποιήθηκε" decode-failure UI); the final decodable-fixture evidence is reopen1/reopen2. Kept as honesty data, labeled here.
- R7: probe/test fixtures contain no secrets; screenshots contain no secrets; crash scan clean.
- No ledger/feature-inventory/MERGE_DEVIATIONS update: orchestrator-owned (R5/R12). No MERGE_DEVIATIONS row needed: no non-owned file touched, no scope change (the simulator gate is an in-owned-path honest fallback mirroring the established P6-T1 pattern, documented above).