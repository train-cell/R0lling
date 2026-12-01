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
*(P10-T6 section starts here — reserved.)*