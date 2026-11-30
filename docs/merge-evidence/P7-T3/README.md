# Evidence — P7-T3 · Vision notes / nutrition

- **Status:** DONE
- **Agent / Role:** sub-agent (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, tdd_guide, cv_migration
- **Owned Paths Touched:**
  - `Sources/R0lling/AI/MealNutritionVisionLogger.swift` (MODIFIED, +137/−8 — purely additive vision-model seam; behavior-preserving extraction of meal-type inference + markdown body)
  - `Sources/R0lling/App/AppState.swift` (MODIFIED, +52/−0 — additive P7-T3 block: estimator seam + typed error state + snap→estimate→save router)
  - `Tests/R0llingTests/VisionNotesNutritionTests.swift` (NEW, 307 lines — 5 tests, TDD red→green)
  - `docs/merge-evidence/P7-T3/**` (this directory: README, g2-tdd.log, g3-regression.log, g4-independent.log, standalone probe source)
- **Commit Hash (local):** N/A — orchestrator commits (R1: this agent made no git state changes). Base HEAD at task start/final: `d42c923` (P8-T4). Parallel P7-T4 in-flight file (`Tests/R0llingTests/BackupCorruptionRoundTripTests.swift`, untracked) present in the tree — NOT touched (R12); see isolated-copy note.

## Gates
- **G1 Contract:** pass — evidence opened IN_PROGRESS before any edit (G1-first per DEV-9). Goal/owned paths/contract per master plan §8 P7-T3 + dispatch: Snap → estimate → save; καμία μυθοπλασία όταν λείπει το model (error state). Acceptance: red→green tests + full suite + 5 guards + independent probe; manual snap on device BLOCKED per DEV-3 (documented, never faked).
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — RED: 5 tests written FIRST → compile-fail "cannot find type 'VisionNutritionError'/'VisionMealEstimating'/'VisionMealEstimate'… has no member 'estimateMealFromSnap'" (98 error lines), exit 1 (legitimate red, P7-T1/P3-T1 precedent). GREEN: isolated run 5/5 after ONE correction iteration — test-side assertion fix (importer trims payload text per JournalMediaImporter.swift:180; fixture markdown ended with "\n"); implementation unchanged. Refactor: none beyond the documented behavior-preserving extractions.
- **G3 Regression:** pass (`g3-regression.log`) — isolated copy (HEAD + P7-T3 diff, P7-T4 in-flight file excluded): **RCKT 304/304 + R0llingTests 557/557 = 861/861, exit 0** (baseline 856 + my 5; exact arithmetic vs P8-T4's 304+552). Live-tree final-state retry (P7-T4 file stabilized + compiles): **304 + 566 = 870/870, exit 0** (the +9 over 861 is P7-T4's in-flight file, green, not mine). 5 guards each exit 0 TWICE (mid + final tree). Sim build: `xcodegen generate` exit 0 + `xcodebuild … BUILD_DIR=${PWD}/Apps/R0llingApp/build-sim-p7t3` **BUILD SUCCEEDED** exit 0 (first attempt; only pre-existing stale P9-T3 artifact warning).
- **G4 Independent Check:** pass (`g4-independent.log`) — standalone two-process probe (XCTest-independent, public API only): process 1 snap→estimate(fake structured model)→save through the REAL persistence stack, EXITS; process 2 (fresh) recovers entry (source .ai, content with 480 kcal + honest disclosure), attachment bytes == snap bytes, post-restart dedupe of identical snap, and model-missing/malformed paths throw typed errors writing NOTHING — **10/10 PASS**, both processes exit 0. Plus file-level container read-back (journal_v1.json schemaVersion 1, byteSize==disk 706, JPEG SOI/EOI valid). BLOCKED (never faked): manual snap on physical device (DEV-3 VM-only); interactive tap UI flow (no session-side snap→nutrition wiring exists — handoff H-P7T3-2; file-level probe is the dispatch-sanctioned method).
- **G5 Adversarial:** n/a — not in P7-T3 gates (per dispatch).

## Commands Run
1. `swift test --scratch-path .build-p7t3 --filter VisionNotesNutritionTests` (RED, live tree) → exit 1 — cannot-find-type compile fail (g2-tdd.log §RED)
2. Same filter after implementation (live tree) → exit 1 — blocked by P7-T4's in-flight untracked test file (NOT owned; not touched) → isolated-copy pattern
3. `(in .iso-p7t3) swift test --scratch-path .build-iso --filter VisionNotesNutritionTests` → exit 0 — **5/5** (one test-side correction iteration: trim assertion)
4. `(in .iso-p7t3) swift test --scratch-path .build-iso` (full suite, isolated) → exit 0 — 304 + 557 = 861/861 (first attempt 1 failure = missing Apps/ copy artifact; Apps/ added; re-run green, no source change)
5. Guards ×5 separately → each exit 0 (mid + final tree, twice)
6. `xcodegen generate` (Apps/R0llingApp) → exit 0; `xcodebuild build -scheme R0llingApp -destination 'generic/platform=iOS Simulator' BUILD_DIR=…/build-sim-p7t3 CODE_SIGNING_ALLOWED=NO` → **BUILD SUCCEEDED** exit 0
7. `xcrun swiftc … vision-nutrition-probe.swift libR0lling.a libRollingCaptureKit.a` → exit 0 (first try)
8. `probe save <dir>` → exit 0; `probe verify <dir>` (fresh process) → exit 0 — ALL PASS 10/10
9. Container read-back (python3 json parse + attachment byte check) → exit 0
10. `swift test --scratch-path .build-p7t3` (FINAL live tree: HEAD + my diff + P7-T4 in-flight file) → exit 0 — 304 + 566 = 870/870
11. `git status --short` / `git diff --numstat` scope proof → only owned paths modified/added (R12)

## Notes / Deviations

### Snap → estimate → save design (model-missing error state)
- **Seam (`MealNutritionVisionLogger.swift`, additive):** `VisionMealEstimating` protocol = the vision-model seam; models return STRUCTURED `VisionMealEstimate`/`VisionMealItem` — free text is never parsed into macros (zero guessing). `estimateMealFromSnap(imageJPEG:estimator:hourOfDay:)` is fail-closed: empty image → `.kenoEikona`; **nil estimator (model missing) → `.modelMissing` thrown BEFORE any estimate exists**; model-side errors propagate; empty/blank-name items → `.mhEpistrefanProionta`; negative/non-finite values → `.arnhtikesTimes`. Model-explicit `mealType` wins; nil → shared hour-based inference (`propoSimhMerida`, extracted from the heuristic — behavior identical, its tests pin it).
- **No fabrication (instinct 72 / P8-T4 pattern):** every failure path is a typed `VisionNutritionError`; nothing is produced, persisted, or toasted as success. The OCR heuristic (`analyzeDetectedFoodTokens`/`formatObsidianMarkdown`) is untouched behaviorally (R8); the vision markdown carries its own honest disclosure ("Έκτιμηση από vision model· οι ποσότητες και οι τιμές δεν μετρήθηκαν…").
- **App wiring (`AppState.swift`, additive):** `logMealFromVisionSnap(imageJPEG:source:captureTimestamp:)` — estimate via the seam, then commit through the P7-T1 `journalCaptureOutcome` router: EntrySource (default `.ai`) + photo attachment from the snap bytes + SHA-256 dedupe (same capture twice → one entry) + media rollback + honest per-outcome toasts. `visionNutritionError` (@Published, private(set)) is the visible typed error state; returns `true` only for a committed entry. `visionMealEstimator` defaults to **nil** → production shows the honest model-missing error state until a real structured-output model is wired (H-P7T3-1).

### Isolated-copy pattern (dispatch-sanctioned)
P7-T4's in-flight untracked `Tests/R0llingTests/BackupCorruptionRoundTripTests.swift` (mid-edit at GREEN time; compiled cleanly during my RED run, then broke the test-module compile) is NOT owned by P7-T3 (R12) → not touched. Suite verification ran in `.iso-p7t3/` (HEAD + P7-T3 diff, that one file excluded; all 52 tracked test files + Apps/ verified present). Live-tree retry at final state: P7-T4's file stabilized and compiles → live suite 870/870 green (their 9 tests included, attributed to them).

### Handoffs (residual — documented, not absorbed; R12)
- **H-P7T3-1:** wire a real structured-output vision nutrition model into `AppState.visionMealEstimator` (AI/** not owned; P8-T4 committed — read-only). Until then the production path is the honest model-missing error state.
- **H-P7T3-2:** session-side snap button → `logMealFromVisionSnap` wiring (UI/Capture/** + RollingCaptureKit/Session not owned). The AppState-side acceptance seam consumes real snap/high-res JPEG bytes today.
- **OnDeviceVisionService:** inspected — OCR-only, no changes needed (not a nutrition model); untouched.

### Environment / rules
- DEV-1: all swift/xcodebuild/simctl commands with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer`.
- DEV-3: VM-only testing; physical-device manual snap recorded BLOCKED, never faked.
- R7: probe/test fixtures are synthetic (structural/8×8 ImageIO JPEGs, fake model outputs); no secrets in any log/screenshot.
- No ledger/feature-inventory/MERGE_DEVIATIONS update: orchestrator-owned (R5/R12). No MERGE_DEVIATIONS row needed: no non-owned file touched, no scope change (the isolated-copy pattern was pre-authorized by the dispatch).