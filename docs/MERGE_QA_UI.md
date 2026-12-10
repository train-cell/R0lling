# MERGE QA UI — ROLLING-VISION-MERGE

> Accessibility / visual / localization QA report. Task **P10-T5** (master plan §8:
> «Ποιοτική εμπειρία» — VoiceOver, Dynamic Type XXXL, contrast, dark mode, μικρό/μεγάλο
> iPhone, ελληνικό/αγγλικό text, reduced motion). Date: 2026-12-09. Branch
> `merge/vision-bridge` @ P10-T3 commit (`15a98b5`) + fresh build from current tree.
> Evidence: `docs/merge-evidence/P10-T5/` (README, g4-independent.log, g4-testfilter.log,
> build-sim.log, g4-screenshots.log, 13 screenshots, tools/).
> **FIXES are out of P10-T5 scope (docs-only task):** every finding below is a remediation
> backlog item for the orchestrator, with severity and suggested owner. Nothing here was
> edited in Sources/** or Tests/** (read-only).

---

## 1. Scenario verdict table (7/7 contract scenarios)

| # | Scenario | Method (VM-feasible; DEV-3 substitutes documented, never faked) | Verdict | Evidence |
|---|---|---|---|---|
| 1 | **VoiceOver** | Source-level label/identifier audit over ALL `Sources/R0lling/UI/**` + App chrome: every interactive element has an explicit `accessibilityLabel`, visible text as accessible name, or is system-provided. Extends P6-T4's 14-row table with the P8-T3 additions (add/edit/delete custom-mode) and the AddCustomModeView sheet. Manual walkthrough **BLOCKED** (DEV-3: VM-only, headless sim has no accessibility permission) → substitution = audit + fresh re-run of `CaptureAssistantA11yTests` (16/16, exit 0). | **PASS with substitution** — 1 Low gap (F-P10T5-05) | g4-independent.log §VoiceOver; g4-testfilter.log |
| 2 | **Dynamic Type XXXL** | Source font inventory over UI/** + App: 293 semantic vs 174 fixed `.system(size:)`; each fixed size context-classified icon-vs-text; `@ScaledMetric` usage checked. Headless AX5 attempt once (R11): 1482 differing pixels ALL in the status-bar system band, app content 0-diff → no-op (2nd pixel proof after P6-T4) → source-audit substitution. Manual XXXL render **BLOCKED** (same). | **PASS for capture UI** (semantic fonts / @ScaledMetric); legacy fixed text = F-P10T5-03 (Medium) | g4-independent.log §Dynamic Type |
| 3 | **Contrast** | Fresh screenshots (2 devices × assistant/settings/journal) + stdlib PNG pixel measurement (P6-T4 tool reused): dominant-color histograms for backgrounds, exact-pixel scans for fg colors; WCAG 2.x ratios (4.5:1 normal / 3:1 large-non-text). G4 re-measured 3 pairs fresh. | **PASS except carried F-P10T5-01** (3.92:1 FAIL, Medium) | g4-independent.log §Contrast table |
| 4 | **Dark mode** | Source pin re-verified (`.preferredColorScheme(.dark)`, R0llingApp.swift:34) + 6 light-vs-dark full-image diffs (narrow+wide × 3 destinations): 5× 0-diff + journal-wide max delta 1 (dither). Light appearance N/A by design — pixel-proven, not assumed. | **PASS** (dark-only by design) | g4-independent.log §identity table |
| 5 | **Small / large iPhone** | Fresh shots: iPhone 17e (narrow, 1170×2532) + iPhone 18 Pro Max (wide, 1320×2868) × assistant/settings/journal. Visual clipping/overflow inspection of the 4 new surfaces (assistant narrow/wide, journal narrow/wide) + P6-T4's settings inspection (SettingsView provably unchanged since). | **PASS** — no clipping; horizontal pill rows scroll by design; banners wrap | screenshots + g4-independent.log |
| 6 | **Greek / English text** | String audit: localization infrastructure grep (0 hits app-wide) + per-surface language inventory + on-screen screenshot evidence. | **FINDING F-P10T5-02** (Medium): capture UI English-only vs Greek-primary app; no localization layer | g4-independent.log §Greek/English; screenshots |
| 7 | **Reduced motion** | Source audit of `accessibilityReduceMotion` guards over UI/** + App; pinned contract re-run inside the fresh 16/16 test pass (`testReducedMotionGuardsPinned`). | **PASS for capture UI** (guarded); legacy unguarded = F-P10T5-04 (Low) | g4-independent.log §Reduced motion; g4-testfilter.log |

Accept (plan): «Checklist pass ή τεκμηριωμένα findings με severity» → **met**: 7/7 rows have
method+verdict+evidence; 6 findings + observations below carry severities.

---

## 2. Findings & remediation backlog (FIXES out of scope — orchestrator assigns owners)

Severity scale: Critical / High / Medium / Low (better-interface convention). No Critical or
High findings in this task's scope.

| ID | Severity | Finding | Location | Remediation (backlog) |
|---|---|---|---|---|
| **F-P10T5-01** | **Medium** | Carried **F-P6T4-10 CONFIRMED**: SettingsView glasses connect/disconnect link renders `accentPurple #7068E8` on the settings card surface = **3.92:1** < 4.5:1 (fresh pixel measurement; P6-T4 measured 3.72:1 on its sampled region — same FAIL). Link text is the only state-critical purple text in Settings. | `Sources/R0lling/UI/SettingsView.swift:79-86` (link), card surface measured #1C1C1E | Settings owner: switch link fg to `accentLavender` (7.21:1 on the same card, PASS) or a ≥4.5:1 purple; re-measure with `tools/png_contrast.py`. |
| **F-P10T5-02** | **Medium** | Mixed-language UX + no localization layer: the NEW capture UI (`UI/Capture/**`) is English-only for user-facing strings AND VoiceOver labels (inherited from the English oracle), while the tab bar, legacy views and journal are Greek-primary — one screenshot shows a Greek tab bar under English assistant content. Zero `String(localized:)`/`.xcstrings` app-wide (all strings hardcoded, pre-merge pattern). One Greek placeholder exists in AddCustomModeView.swift:156. | `Sources/R0lling/UI/Capture/**` (all strings); app-wide infra | Product decision first: Greek-translate the capture UI, or add a string-catalog layer. Then owner pass over UI/Capture strings + VM a11y labels. Coordinate with F-P10T5-06 (same language decision). |
| **F-P10T5-03** | **Medium** | Fixed-size TEXT that never scales with Dynamic Type in legacy views (WCAG 1.4.4 / HIG): SettingsView.swift:403/454/457 (11-12pt), SovereignOSComponents.swift:46/49/332/335/359/368/420 (9-22pt, incl. the DEEP WORK timer digits), Components.swift:103/110/270/331/386/392/544/623/707/740 (10-14pt badges/timestamps). Capture UI and the @ScaledMetric cards are compliant. | as listed | View owners: migrate to semantic text styles (`.caption`, `.footnote`, …) keeping monospaced design where identity matters; P6-T4's F-P6T4-04 fix is the in-repo precedent. |
| **F-P10T5-04** | **Low** | Reduce-motion not respected outside the capture scope: two `repeatForever` pulses run regardless of the setting — Components.swift:552 (REC LIVE/SIMULATION badge) and :752 (scanline sweep); plus unguarded transitions/springs in DecisionJournalCardView:33/95, StrategicVaultHubView:100/142/638, BiohackingHubView:199, TodayView:154, FitnessView:328, AssistantView:38, R0llingApp MainTabView:108-109/319/325. Capture UI guards are intact (P6-T4 + re-verified). | as listed | View owners: add `@Environment(\.accessibilityReduceMotion)` guards / `.animation(reduceMotion ? nil : …)` per the CaptureAssistantView pattern. |
| **F-P10T5-05** | **Low** | `TextEditor` in the journal entry editor has no accessible name (VoiceOver announces a generic editor; the section header "Κείμενο" gives context only). | `Sources/R0lling/UI/EntryEditorSheet.swift:34` | Add `.accessibilityLabel("Κείμενο σημείωσης")` (or the localization decision's string). |
| **F-P10T5-06** | **Medium** (tracked deferral, not a regression) | Carried **H-P6T2-5**: `RayBanInstructionsView` setup-instructions sheet is STILL MISSING from the merged repo (0 grep hits in Sources/**); oracle copy at `vision-bridge/ios/ClaudeVision/Views/SettingsView.swift:939`. MERGE_FEATURE_INVENTORY row 94 assigns it to P10-T5/T6. Partial coverage today: GlassesPermissionStatusCard + Simulation Mode toggle. | merged repo: absent; oracle: SettingsView.swift:939 | Port the sheet (Settings owner) OR record explicit user acceptance; apply the F-P10T5-02 language decision to its strings when ported. |

### Observations (documented, no severity — carried or new)

- Add-custom-mode pill sits at the tail of the horizontal mode row (`showsIndicators(false)`)
  → off-screen at default scroll position on both devices; discoverable only by scrolling.
  Consider a persistent affordance or indicator (Low UX polish, owner: capture UI).
- Carried from P6-T4 (unchanged): per-mode accent icons can fall below 3:1 on their fills
  (decorative — mode name + `.isSelected` carry meaning); mic pulse-ring opacities below 3:1
  (redundant decoration); 34pt pills / 28px dismiss below Apple HIG 44pt but ≥ WCAG 2.5.8
  (24px); transient banners `lineLimit` can truncate at XXXL with full value exposed via
  `accessibilityValue`; system `ProgressView` spinner animates regardless of reduce-motion
  (same state carried by text label).
- Journal search placeholder truncates with ellipsis at narrow width (by design; field carries
  explicit label + hint).
- Headless Dynamic Type scaling is not achievable on this host (two independent pixel proofs:
  P6-T4 0-diff; P10-T5 status-band-only diff) — future QA tasks should not re-attempt it.

---

## 3. Carried-findings ledger (this task)

| Carried ID | Source | P10-T5 status |
|---|---|---|
| F-P6T4-10 (SettingsView purple link) | P6-T4 handoff | **CONFIRMED FAIL** → F-P10T5-01 (3.92:1 fresh) |
| H-P6T2-5 (RayBanInstructionsView sheet) | P6-T2 handoff / inventory row 94 | **STILL MISSING** → F-P10T5-06 (port or accept) |
| P6-T4 a11y fixes F-P6T4-01…09 | P6-T4 | Intact: capture UI labels/contrast/motion guards re-verified in source + fresh 16/16 tests |

## 4. Gates & deviations

- **G1** pass — evidence README opened IN_PROGRESS first (DEV-9 lesson).
- **G2** n/a — QA documentation task, no behavior change.
- **G3** pass — 7/7 scenario rows with method+verdict+evidence; findings carry severities.
- **G4** pass — 3 contrast pairs re-measured fresh (14.96:1 PASS / 3.92:1 FAIL / 7.21:1 PASS)
  + `CaptureAssistantA11yTests` re-run fresh (16/16, exit 0); exit codes in
  `docs/merge-evidence/P10-T5/g4-independent.log` + `g4-testfilter.log`.
- **G5** n/a — not in dispatch scope.
- **DEV-1** applies (DEVELOPER_DIR = Xcode 27.2 for all swift/xcodebuild/simctl commands).
- **DEV-3** applies (VM-only): manual VoiceOver, live-DAT states and real-device runs are
  documented BLOCKED with substitutions — never faked.
- **DEV-10** precedent used: headless navigation via the debug-only
  `R0LLING_INITIAL_DESTINATION` hook (assistant/settings/journal).
- **R7**: both simulator devices erased before capture → dummy/empty state only; screenshots
  inspected. **R12**: only `docs/MERGE_QA_UI.md` + `docs/merge-evidence/P10-T5/**` touched.
- No new MERGE_DEVIATIONS row needed (no plan deviation; substitutions are the documented
  DEV-3/DEV-10 mechanism). Orchestrator may add rows if it prefers tracking here.

## 5. Pointer for P10-T6 (same owned file)

P10-T6 (UI functional validation, Xcode/Device Hub) may append its own section below this
line; do not rewrite §1-§4 (P10-T5 evidence). Its flows (assistant, journal, fitness, health,
settings, permissions, error states with real taps) extend §1 row 5's static clipping checks.

---

## P10-T6 UI functional validation (Xcode + Device Hub) — 2026-12-09

> Task **P10-T6** (master plan §8: «Απόδειξη ότι το UI είναι λειτουργικό, όχι μόνο ότι
> χτίζει» — all main flows with visual response check). Date: 2026-12-09. Branch
> `merge/vision-bridge` @ `56fb8ce` (P10-T5) + fresh sim build from current tree.
> Evidence: `docs/merge-evidence/P10-T6/` (README, g3-flowtests.log, build-sim.log,
> g3-screenshots.log, journal-probe-save.log, g4-independent.log, 15 screenshots, tools/).
> **Method constraints (documented, never faked):** DEV-3 VM-only → physical iPhone via
> Device Hub PROHIBITED (BLOCKED with substitutes below). Headless tap injection blocked
> (DEV-10 precedent) → strongest VM-feasible proofs: (a) fresh re-runs of the REAL flow
> test stacks, (b) per-destination DEV-10 hook (`R0LLING_INITIAL_DESTINATION`) screenshots
> on iPhone 17 + iPhone 18 Pro Max, visually verified non-blank, (c) error-state renders
> reachable headless, (d) permissions via P3-T3/P6-T1 tests + source contract.
> §1–§4 above are P10-T5 evidence and were NOT rewritten (its §5 reservation honored).

### 1. Per-flow verdict table (7 contract flows + today baseline)

| # | Flow | Method (VM-feasible; substitutes documented) | Verdict | Evidence | What would close it on hardware |
|---|---|---|---|---|---|
| 1 | **Assistant** | Fresh `CaptureAssistantViewTests` 39/39 (G3 + G4 re-run, exit 0): honest disconnected idle, mic-toggle state transitions (connect/listen/interrupt), snap gating, reset confirmation, offline-CTA preview presentation. Visual: assistant destination rendered on BOTH devices — Disconnected pill, mode pills, «Bridge offline — tap to reconnect» CTA, telemetry disclosure, Reset/Reconnect/HD Snap controls. | **FUNCTIONAL** (VM-substituted for taps) | g3-flowtests.log; g4-independent.log §a1; p10t6-assistant-iphone17.png; p10t6-assistant-iphone18promax.png; g4-fresh-assistant-iphone17.png | Real taps (mic/snap/reset) on iPhone via Device Hub; or XCUITest target (§3) |
| 2 | **Journal** | Fresh `JournalStorageTests` 14/14 + `CaptureJournalIntegrationTests` 12/12 (G3; JournalStorage 14/14 re-run in G4, exit 0): save/retrieve, restart-survival (`testJournalSurvivesRestartViaNewInstance`), dedupe-after-restart, rollback-on-failure. **UI-level save→reopen:** P7-T1 probe pattern re-run fresh — probe wrote a TODAY-dated `.glasses` capture through the production persistence stack (exit 0), seeded into the iPhone 17 container; journal tab rendered entry card (36 chars, 706-byte decoded thumbnail, LOCAL FILE chip) and the render survived terminate→reopen (byte-identical PNGs, md5 `a21842de…`). G4 fresh re-shoot after test re-runs shows the same entry. | **FUNCTIONAL** (VM-substituted for taps) | journal-probe-save.log; g3-screenshots.log §seed-readback PASS; p10t6-journal-seeded-iphone17.png + …-reopen-… (identical md5); g4-fresh-journal-iphone17.png; p10t6-journal-iphone18promax.png (honest empty «Δεν βρέθηκαν καταγραφές») | Tap-driven entry creation/edit in the UI on hardware; XCUITest (§3) |
| 3 | **Fitness** | Fresh `FitnessActivityTests` 6/6 (G3, exit 0): Greek Monday-first weekday labels, 30-day buckets, month-grid alignment, duration series. Visual: «Fitness / Τελευταίες 30 ημέρες» with Δεκ 2026 grid, today (Τε 9) ringed, honest empty-day line, Activity Summary HealthKit-unavailable notice — both devices. | **FUNCTIONAL** (render + data layer; tap-logged workouts BLOCKED-substituted) | g3-flowtests.log; p10t6-fitness-iphone17.png; p10t6-fitness-iphone18promax.png | HealthKit workout data + tap logging on a physical iPhone (DEV-3) |
| 4 | **Health** (wellness/Υγεία) | Fresh `SovereignOSFeaturesTests` 36/36 (G3) + supplementary `SleepEpisodeAggregatorTests` 13/13 (G4, exit 0): wellness engines + sleep aggregation. Visual: «Βιο-Απόδοση & Ανάκαμψη» with RR/RHR/HRV/SpO2/Temp/Sleep cards in honest «Χωρίς πρόσφατη μέτρηση» state + «ΑΙΤΗΜΑ ΠΡΟΣΒΑΣΗΣ» CTA — both devices. | **FUNCTIONAL** (render + engines; live HealthKit read BLOCKED-substituted — sim has no HealthKit data, honest empty is correct behavior) | g3-flowtests.log; g4-independent.log §a3; p10t6-wellness-iphone17.png; p10t6-wellness-iphone18promax.png | HealthKit-authorized physical iPhone with real metrics (DEV-3) |
| 5 | **Settings** | Fresh `CaptureSettingsIntegrationTests` 17/17 + `AISettingsTests` 4/4 (G3, exit 0): gateway/STT/TTS/frame/token round-trips through the store seams, validation rejects, TLS port rule. Visual: «Ρυθμίσεις» with Meta Glasses Gen 2 card (Αποσυνδεδεμένα, Σύνδεση Γυαλιών link, SIMULATION ONLY badge), Rolling Buffer segmented control, voice-notes toggle — both devices. | **FUNCTIONAL** (persistence proven at store seams; tap-driven changes BLOCKED-substituted) | g3-flowtests.log; p10t6-settings-iphone17.png; p10t6-settings-iphone18promax.png | Toggling settings via taps on hardware; XCUITest (§3) |
| 6 | **Permissions** | `TelemetryMappingTests` 23/23 (G3, RollingCaptureKitTests bundle): denial copy pinned («Camera permission denied. Grant in Meta AI app.»), nil = «Permission not verified», stream-error denial copy preserved. Source contract: `CaptureAssistantViewTests` pins the card stays embedded for the denial path; `GlassesPermissionStatusCard` renders guidance + «Re-check» ONLY when `.denied`. Denial VISIBLE render **BLOCKED-substituted**: simulator gate keeps `cameraPermissionStatus = nil` (no live DAT), so the card is correctly hidden headless — not a blank/broken render. | **BLOCKED-substituted** (tests + source contract; render needs denied state) | g3-flowtests.log §TelemetryMappingTests; Sources/R0lling/UI/Capture/GlassesPermissionStatusCard.swift:39-50; CaptureAssistantView.swift:74-79 | Physical iPhone + glasses with camera permission denied (DEV-3), or XCUITest with injected `.denied` state (§3) |
| 7 | **Error states** | Fresh `AIFailureBehavior*` 24/24 (G3 correction run — the file holds 5 classes; first filter `AIFailureBehaviorTests` matched nothing, R9-corrected): typed no-provider/empty-token/empty-key/empty-model errors before network, bounded retry policy, malformed responses, voice-bridge-down. Visual: assistant screenshots show the reachable headless error renders — offline reconnect CTA + structural non-dismissible «Assistant session unavailable in this environment» banner on BOTH devices (P6-T1 G4a precedent). | **FUNCTIONAL** (honest error renders reachable headless) | g3-flowtests.log §correction; p10t6-assistant-*.png (both devices); P6-T1 g4-independent.log §G4a | Live bridge-down/STT-failure states on hardware (P10-T2/P10-T3 matrix) |
| 8 | **Today** (baseline landing, not a contract flow) | Visual: «Σήμερα, 9 Δεκεμβρίου» with daily rings; narrow device shows «1 καταγραφή · 0 λεπτά εστίασης» — cross-consistent with the seeded journal entry; wide (empty container) shows «0 καταγραφές» + Health Monitor cards. | **FUNCTIONAL** | p10t6-today-iphone17.png; p10t6-today-iphone18promax.png | n/a (render baseline) |

Accept (plan): «Κάθε flow pass με screenshot/video ή BLOCKED» → **met**: 7/7 contract flows
have verdict + evidence; 1 BLOCKED-substituted (permissions denial render) with tests,
source contract and a named hardware closure path; zero blank/broken renders in all 15
screenshots (each visually inspected — R7 gate also passed: erased containers, dummy
seed text only, no tokens/personal data).

### 2. Screenshot inventory (15 PNGs, `docs/merge-evidence/P10-T6/`)

| File | Device / destination | Verified content (non-blank) |
|---|---|---|
| p10t6-journal-seeded-iphone17.png | iPhone 17 / journal | Seeded entry: «1 καταγραφές», Meta Glasses card, 36 chars, decoded thumbnail, LOCAL FILE |
| p10t6-journal-seeded-reopen-iphone17.png | iPhone 17 / journal (after terminate→reopen) | Byte-identical to above (md5 `a21842dee004b120cdf4de89b80c0a75`) → render survives restart |
| p10t6-assistant-iphone17.png | iPhone 17 / assistant | Offline CTA + unavailable banner + controls + tab bar |
| p10t6-settings-iphone17.png | iPhone 17 / settings | Glasses card SIMULATION ONLY, buffer control, voice-notes toggle |
| p10t6-fitness-iphone17.png | iPhone 17 / fitness | Δεκ 2026 grid, today ringed, honest empty day + Health summary |
| p10t6-wellness-iphone17.png | iPhone 17 / wellness | Honest empty metric cards + ΑΙΤΗΜΑ ΠΡΟΣΒΑΣΗΣ |
| p10t6-today-iphone17.png | iPhone 17 / today | Daily rings + «1 καταγραφή» (cross-consistent with seed) |
| p10t6-assistant-iphone18promax.png | iPhone 18 Pro Max / assistant | Same renders, wide layout, no clipping |
| p10t6-settings-iphone18promax.png | iPhone 18 Pro Max / settings | Same sections + AI-provider pills row |
| p10t6-journal-iphone18promax.png | iPhone 18 Pro Max / journal | Honest empty state «Δεν βρέθηκαν καταγραφές» (0 καταγραφές) |
| p10t6-fitness-iphone18promax.png | iPhone 18 Pro Max / fitness | Wide month grid, today ringed, honest empty day |
| p10t6-wellness-iphone18promax.png | iPhone 18 Pro Max / wellness | Honest empty metrics + access CTA |
| p10t6-today-iphone18promax.png | iPhone 18 Pro Max / today | Rings (0/ΟΛ/—) + «0 καταγραφές» + Health Monitor |
| g4-fresh-assistant-iphone17.png | G4 fresh / assistant | Post-test-rerun render, same error states |
| g4-fresh-journal-iphone17.png | G4 fresh / journal | Post-test-rerun seeded entry still rendered |

Battery log: `g3-screenshots.log` (54 exit-0 steps; seed readback PASS; crash scan clean on
both devices). G4 log: `g4-independent.log` (39/39 + 14/14 + 13/13 exit 0; 2 fresh shots
exit 0; crash scan clean).

### 3. XCUITest recommendation (post-merge backlog — NOT in P10-T6 owned scope)

Real-tap E2E on the simulator would close the headless-tap gap (DEV-10) for flows 1/2/5
(tap mic/snap, tap-driven journal entry creation, toggle settings) and could inject a
`.denied` permission state to render flow 6's denial card. It requires a **UI-test target**
(`Apps/R0llingApp` has none today — `project.yml` defines only the app target; adding one
touches non-owned paths, hence backlog). Recommended shape: `R0llingAppUITests` target with
tab-bar tap navigation, journal save→reopen assertion, settings-toggle persistence assertion.
Note: XCUITest-on-simulator still cannot prove physical Device Hub paths — those remain
BLOCKED by DEV-3 user policy regardless.

### 4. Gates & deviations (P10-T6)

- **G1** pass — evidence README opened IN_PROGRESS first (DEV-9 lesson).
- **G2** n/a — validation task; Sources/**, Tests/** read-only (run, not edited).
- **G3** pass — 180/180 fresh flow tests (156 first run + 24 AIFailureBehavior correction),
  0 failures; sim BUILD SUCCEEDED (exit 0); 13 battery screenshots visually verified,
  zero blank/broken renders; crash scan clean on both devices.
- **G4** pass — 2 cited filters re-run fresh (`CaptureAssistantViewTests` 39/39,
  `JournalStorageTests` 14/14; supplementary `SleepEpisodeAggregatorTests` 13/13) +
  2 fresh screenshots, all exit codes logged in `g4-independent.log`.
- **G5** n/a — not in dispatch scope.
- **DEV-1** applies (DEVELOPER_DIR = Xcode 27.2 for all swift/xcodebuild/simctl commands).
- **DEV-3** applies (VM-only): physical Device Hub iPhone PROHIBITED → flows 1/2/3/4/5/7
  tap-level interaction and flow 6 denial render documented BLOCKED with named substitutes;
  never faked.
- **DEV-10** precedent used: `R0LLING_INITIAL_DESTINATION` hook for per-destination renders.
- **R7**: both simulators erased before capture → dummy/empty containers; seeded text is the
  probe's dummy Greek string; every screenshot visually inspected before retention.
- **R12**: only `docs/MERGE_QA_UI.md` (this append) + `docs/merge-evidence/P10-T6/**` touched;
  `docs/MERGE_PERFORMANCE.md` (P10-T4 in flight), Sources/**, Tests/**, scripts/**, ledger untouched.
- No new MERGE_DEVIATIONS row needed (substitutions are the documented DEV-3/DEV-10 mechanism;
  orchestrator may add rows if it prefers tracking here). One in-task correction (R9): the
  `AIFailureBehaviorTests` filter matched nothing because the file holds 5 differently-named
  classes; corrected to prefix `AIFailureBehavior` and re-run (24/24) — logged in
  `g3-flowtests.log` §correction.

### 5. BLOCKED list (physical-hardware closure paths)

| Blocked item | Cause | Closure |
|---|---|---|
| Real-tap flows (mic/snap/reset, journal entry creation, settings toggles) | headless tap injection blocked (DEV-10 precedent) + DEV-3 | XCUITest target (§3) for sim-level taps; Device Hub physical iPhone for real taps (user-policy gated) |
| Permissions denial visible render | sim gate → `cameraPermissionStatus = nil` (no live DAT) | Physical iPhone + glasses with denied camera permission, or XCUITest injected state |
| Live HealthKit / DAT-glasses states | simulator has no HealthKit data; Wearables.configure fails in sim (P6-T1 H-1) | Physical iPhone with HealthKit authorization + Meta glasses (DEV-3 gated) |
| Live bridge/STT/TTS error states in UI | no bridge in VM scope for this task (P10-T7 owns backend runtime) | P10-T7 backend validation + hardware E2E matrix (P10-T3) |