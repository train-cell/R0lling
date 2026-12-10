# Evidence — UD-1-2 (combined UD-1 + UD-2)

- **Status:** DONE
- **Agent / Role:** sub-agent · REMEDIATION implementer (ROLLING-VISION-MERGE)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, better-interface, a11y, uiux, tdd_guide]
- **Owned Paths Touched:** Sources/R0lling/UI/Capture/** (localization + NEW RayBanInstructionsView.swift), Sources/R0lling/UI/SettingsView.swift (glasses-section entry + §1 English strings), Tests/R0llingTests/UD12LocalizationTests.swift (NEW), docs/merge-evidence/UD-1-2/** — plus a DOCUMENTED DEVIATION: Tests/R0llingTests/CaptureAssistantViewTests.swift + CaptureAssistantA11yTests.swift English-pin updates (see §Deviation below; mechanically required by G3, flagged for orchestrator approval per DEV-7/11/12 precedent)
- **Commit Hash (local):** N/A (R1 — sub-agent never commits; orchestrator owns commit + §13 ledger)

## Scope (user decisions 2026-12-09, red-team report §5)

- **UD-1** (closes F-P10T5-02, Medium): «localize capture UI to Greek» — 17 unique user-facing
  English strings in `Sources/R0lling/UI/Capture/*.swift` (re-enumerated by grep — actual
  inventory below) + the 8 a11y label properties in CaptureAssistantViewModel.swift + any other
  user-facing English strings in UI/Capture/**. No localization infra exists app-wide → repo
  convention = **Greek literals** (matches older UI); decision documented here.
- **UD-2** (closes F-P10T5-06, Medium): port `RayBanInstructionsView` from oracle
  `vision-bridge/ios/ClaudeVision/Views/SettingsView.swift:937-1071` (R10 read-only) as NEW
  `Sources/R0lling/UI/Capture/RayBanInstructionsView.swift`, adapted to R0llingTheme + Greek
  strings; entry point = SettingsView §1 "Meta Glasses Gen 2" section, «Οδηγίες σύνδεσης» button
  presenting the sheet.

## Guard-conflict check (required FIRST)

`verification/verify_ui_source_contracts.py` pins: QuickAction enum/switch (R0llingApp),
FitnessView grid, TodayView/composer **Greek** strings («Ρυθμίσεις», «Επισκόπηση», …),
AssistantView Greek strings, SettingsView **Obsidian-section** Greek strings
(«Παρακολούθηση δραστηριότητας φακέλου ενεργή», «Η εισαγωγή και ο συγχρονισμός παραμένουν
χειροκίνητα»), Sleep/composer contracts. **NO English capture-UI string pins** in it or in the
other 4 guards (verify_all_subsystems / verify_theme_apple_meta_compliance /
verify_assistant_chat_context / verify_transcript_keyword_tagging — grep-verified; only
unrelated hits `clipCaptured` metric + `metaBackgroundCaptureRestricted` token).
→ **No guard conflict. Proceed.** Guards must still exit 0 at G3 (SettingsView edits must not
break the Obsidian-section pins — those sections are untouched).

## Test-pin conflict (documented deviation — orchestrator decides)

`Tests/R0llingTests/CaptureAssistantViewTests.swift` (:521-566) and
`CaptureAssistantA11yTests.swift` (:63-151, :251) pin the ENGLISH strings UD-1 must localize
(mic captions/labels, connection label, session-state label ×5, mode label, banner labels,
snap/reset/dismiss/journal/reconnect labels, transcript entry labels, preview-surface label).
Localizing without updating those pins makes G3 (full suite green) impossible; not localizing
contradicts UD-1's own acceptance («zero English user-facing strings + Greek a11y labels»).
Resolution: minimal literal-only updates to those two files' assertions (no structural changes;
UD-3 sanitizeBubbleText pins untouched and stay green). This touches files outside the Owned
list → recorded here + final report for orchestrator approval (DEV-7/11/12 narrow-amendment
precedent). MERGE_DEVIATIONS.md is NOT owned by this agent — orchestrator adds the row.

## UD-1 string inventory (re-enumerated by grep — superset of the red team's "17")

Localized per file (user-facing literals; SF Symbol names, accessibilityIdentifiers, hex
colors, product names Meta Ray-Ban/Cyclops/Hermes/HD and the pre-existing Greek placeholder
AddCustomModeView:156 are NOT user-facing English and stay):

- **CaptureAssistantViewModel.swift** (a11y + derived strings; the 8 dispatched properties are
  accessibilityLabel:49, micAccessibilityLabel:335, connectionAccessibilityLabel:351,
  sessionStateAccessibilityLabel:370, modeAccessibilityLabel:375, statusBannerAccessibilityLabel:
  381, reconnectCTAAccessibilityLabel:390, snapAccessibilityLabel:393): speaker labels You/
  Assistant, "Tools used:", sessionUnavailableMessage, micStatusCaption ×7 (Reconnect/LIVE/
  AUTO-MIC/Cancel/Stop/ARMED/Muted), mic labels ×4, mic hints ×3, connection parts (Bridge
  connected/disconnected, Source, Glasses battery N percent), "Session state:", " mode" suffix,
  banner labels ×2, snap label+hint, reset label+hint, dismiss label, journal label+hint.
- **CaptureAssistantView.swift**: confirmation dialog title + 2 buttons, Add custom mode a11y,
  Edit/Delete Mode context menu, "Bridge offline — tap to reconnect", "Waiting for frames from
  …", "Live preview is available on device", banner fallback label, thermal warning a11y,
  "Glasses telemetry", Reset/HD Snap button texts, bubble sender labels You/Assistant, status-bar
  state rawValue (→ Greek display map, UI layer), "Live preview from the glasses camera" a11y.
- **AddCustomModeView.swift**: Mode Name section + placeholder + a11y, Icon/Color sections +
  a11y ×2, Mode notes a11y, Notes (Optional) header + footer, Quick Actions a11y/header/footer,
  Preview section, Untitled Mode, Custom quick-action preset, New/Edit Custom Mode titles,
  Cancel/Save buttons.
- **GlassesPermissionStatusCard.swift**: denial guidance, Re-check button.
- **GlassesTelemetryPanel.swift**: row titles ×6 (Link/Battery/Charging/Hinges/Worn/Thermal),
  simulation banner, "Not reported" + a11y pattern.
- **SettingsView.swift §1** (capture-related section per task scope): "Simulation Mode (Δοκιμή
  χωρίς γυαλιά)" → full Greek; "SIMULATION ONLY" → «ΜΟΝΟ ΠΡΟΣΟΜΟΙΩΣΗ». §3b-§3f technical/
  protocol labels (Gateway Host/Port, Channel Token, HTTPS/TLS, STT/TTS engine names, model
  names) intentionally KEPT — product/protocol terms consistent with repo Greek-primary +
  English-technical convention; red team did not flag them (scope decision documented).

**Out-of-scope residuals (documented, NOT localized — owned by other modules):**
- `GlassesTelemetryMapping` display labels (RollingCaptureKit/DAT/TelemetryMapping.swift —
  "Connected", "Charging", "Worn", …) render through the panel; localizing them would edit a
  non-owned module + break its 23 pinned tests (TelemetryMappingTests). Follow-up for the
  CaptureKit/DAT owner if desired.
- `SessionState.rawValue`/`FrameSourceType.rawValue` stay English (CaptureKit data/logic);
  the UI layer maps SessionState → Greek display names for the status pill + a11y label
  (raw values untouched). FrameSource labels are product names (Meta Ray-Ban/iPhone Camera).
- VisionMode built-in names ("Cyclops", "QR & Docs") are CaptureKit data (proper-noun-like);
  the label FORMAT is localized («Λειτουργία X»). Custom-mode names are user data — never
  translated.

## Glossary (task starting glossary + documented refinements)

Task glossary kept verbatim (14 entries). Refinements (justification: compact status captions /
repo precedent «ακρόαση»/«Άκυρο»/«Αποθήκευση»):
You→Εσύ · Assistant→Βοηθός · Tools used:→Χρησιμοποιημένα εργαλεία: · Session state:→Κατάσταση
συνεδρίας: · Disconnected→Αποσυνδεδεμένη · Ready→Έτοιμη · Listening→Ακρόαση · Thinking→Σκέφτεται
· Speaking→Μιλάει · "X mode"→«Λειτουργία X» · Start listening→Έναρξη ακρόασης · Stop assistant
reply→Διακοπή απάντησης βοηθού · Reconnect→Επανασύνδεση · LIVE→ΖΩΝΤΑΝΑ · AUTO-MIC→ΑΥΤΟΜΑΤΟ
(compact; context = mic button) · Cancel→Ακύρωση · Stop→Διακοπή · ARMED→ΕΝΕΡΓΟ (armed = active
listening; literal «ΟΠΛΙΣΜΕΝΟ» inappropriate for UI) · Muted→Σε σίγαση · Source→Πηγή · Glasses
battery N percent→Μπαταρία γυαλιών N τοις εκατό (spelled-out style kept for VoiceOver) ·
capture session→συνεδρία σύλληψης (glossary «σύλληψη» consistency) · HD Snap→Σύλληψη HD.

## Gates
- **G1 Contract:** pass (this README opened IN_PROGRESS first — DEV-9 lesson)
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — RED exit 1 / 14 tests / 130 failures
  (English vs Greek expectations; RayBanInstructionsView.swift + Settings entry absent);
  GREEN exit 0 / 69 filtered tests (14 UD12 + 39 updated-pin/regression classes) / 0 failures.
  sanitizeBubbleText pin passed by design in RED (characterization — UD-3 regression).
- **G3 Regression:** pass (`g3-regression.log`) — full suite BOTH bundles **898/898**
  (304 RollingCaptureKitTests + 594 R0llingTests = 884 baseline + 14 new), exit 0;
  5 guards each exit 0; fresh final-state re-run of both (suite + guards) also green.
- **G4 Independent Check:** pass (`g4-independent.log` + 4 screenshots) — fresh sim build
  (BUILD SUCCEEDED), settings+assistant shots on iPhone 17e + iPhone 18 Pro Max (inspected),
  instructions-sheet tap BLOCKED headless → pre-approved substitution (source pins + build +
  entry-point render; ImageRenderer attempt rendered black — NavigationStack offscreen
  limitation, documented, temp test deleted).

## Commands Run
1. `swift test --scratch-path .build-ud12 --filter UD12LocalizationTests` (RED) → exit 1
2. `swift test … --filter "UD12LocalizationTests|CaptureAssistantA11yTests|CaptureAssistantViewTests|UD3RemediationTests"` (GREEN) → exit 0, 69/69
3. `swift test --scratch-path .build-ud12` (full, G3) → exit 0, 898/898
4. `python3 verification/verify_{all_subsystems,theme_apple_meta_compliance,assistant_chat_context,transcript_keyword_tagging,ui_source_contracts}.py` → 5× exit 0
5. `xcodegen generate` (Apps/R0llingApp) → exit 0
6. `xcodebuild build -scheme R0llingApp … BUILD_DIR=<repo>/build-sim-ud12` → exit 0 (BUILD SUCCEEDED)
7. `bash docs/merge-evidence/UD-1-2/g4-screenshot-battery.sh` → exit 0 (4 shots, inspected)
8. Fresh re-run: full suite → exit 0 (898/898); guards → 5× exit 0

## Notes / Deviations
- Test-pin deviation above (orchestrator to record in MERGE_DEVIATIONS.md).
- UD-2 app-name adaptation: oracle steps referencing "Vision Bridge" (steps 8/10/12, section
  header) reference the merged app (R0lling + its actual Settings §1 flow «Μeta Glasses Gen 2»
  → «Σύνδεση Γυαλιών») so the instructions stay truthful to the shipped UI; all oracle sections
  and all 12 steps + 3 external links ported faithfully (translated).