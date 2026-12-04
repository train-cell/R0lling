# Evidence — UD-3

- **Status:** DONE
- **Agent / Role:** sub-agent · REMEDIATION implementer (ROLLING-VISION-MERGE)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, better-interface, a11y, uiux, tdd_guide]
- **Owned Paths Touched:** Sources/R0lling/UI/SettingsView.swift, Sources/R0lling/UI/SovereignOSComponents.swift, Sources/R0lling/UI/Components.swift, Sources/R0lling/UI/EntryEditorSheet.swift, Sources/R0lling/UI/Capture/CaptureAssistantView.swift, Tests/R0llingTests/UD3RemediationTests.swift (NEW), docs/merge-evidence/UD-3/** — **Theme.swift NOT touched** (see token-vs-site decision)
- **Commit Hash (local):** N/A (R1 — sub-agent never commits; orchestrator owns commit + §13 ledger)

## Scope (user-approved 2026-12-09, red-team report §5 UD-3 verbatim)

«quick remediation of F-P10T5-01/03/04/05 + F-P11T3-1 as a small task right after this
report, before Wave 13»

## Per-finding fix summary

| Finding | Fix | Where |
|---|---|---|
| **F-P10T5-01** (Medium) | SITE-level: all 6 `accentPurple` sites → `accentLavender` (link :85, toggle tint :138, save buttons :238/:292/:450/:472 — task listed 4; the other 2 are the same defect class in the same owned file). Token untouched. | SettingsView.swift |
| **F-P11T3-1** (Low) | Pure `AssistantBubbleText.sanitizeBubbleText(_:)` (link/image syntax → honest `label (url)` plain text; plain text + bare URLs byte-identical) + `Text(verbatim:)` render seam (markdown parsing disabled → zero tappable link attributes). Bridge wire untouched. | CaptureAssistantView.swift |
| **F-P10T5-03** (Medium) | QA-listed fixed-size TEXT sites → semantic styles (`.caption`/`.caption2`/`.footnote`/`.title2`/`.subheadline`, monospaced/rounded identity kept via `.monospaced()` / `.system(.style, design:)`). +3 same-class collision sites (see below). Icon-only fixed sizes stay (P10-T5 classification). | SettingsView ×3, SovereignOSComponents ×7(+1), Components ×10(+2) |
| **F-P10T5-04** (Low) | `@Environment(\.accessibilityReduceMotion)` + `guard !reduceMotion` before both `repeatForever` animations (LiveStreamBadge pulse, LiveViewfinderCard scanline); static state under the setting. | Components.swift :534/:555, :692/:759 |
| **F-P10T5-05** (Low) | `.accessibilityLabel("Κείμενο σημείωσης")` + `.accessibilityIdentifier("entryEditorContentText")` on the journal TextEditor. | EntryEditorSheet.swift :34-40 |

## Token-vs-site decision (F-P10T5-01) — measurement evidence

**Decision: SITE level.** Measured (fresh iPhone 17e screenshots, P6-T4/P10-T5 pixel method,
`png_contrast.py`): before = accentPurple #7068E8 on card #1C1C1E → **3.92:1 FAIL**;
after = accentLavender #A3A0F5 on the same card → **7.21:1 PASS** (g4-independent.log §1).
Token-level change rejected because: (a) `verify_theme_apple_meta_compliance.py` pins Theme
token values against docs/DESIGN.md ("update both together") and DESIGN.md is NOT owned — a
token edit would fail the guard or force an unowned doc edit (R12); (b) ~30 accentPurple
consumers live in NON-owned files (fills, ring strokes, gradients, bubbles) — lightening the
token would shift their non-text contrast measurements and visuals outside this task's scope.
App-wide accentPurple inventory verified unchanged (grep) → zero regression outside owned paths.

## Same-class additions beyond the QA list (documented, not scope creep)

Three fixed-size TEXT sites whose legacy strings COLLIDE with the file-wide absence pins in
UD3SourceContractTests (same defect class, same owned files) were converted for a coherent
regression contract: SovereignOSComponents.swift:33 (ZETTELKASTEN CONNECTIONS, identical
string to listed :420), Components.swift:201 (footer status, identical string to listed
:386/:740), Components.swift:453 (stat unit label, same). Each carries an in-code comment.

## Residual fixed-size sites (NOT converted — outside the approved QA list; observations)

- Components.swift TEXT: :213/:216 (journal-card title/time), :266 (pill label 9pt),
  :315 («Χωρίς ήχο» badge), :379 (media-type folder name), :743 (SIMULATION — NO CAMERA
  FEED), display numerals :450/:460/:978/:982/:997. Icons stay: :96/:119/:198/:263/:313/
  :360/:375/:597/:739.
- SovereignOSComponents.swift: :31/:141 are icon fonts (stay).
Rationale: P10-T5's scenario-2 classification scoped F-P10T5-03 to the QA list; converting
the residuals would exceed the user-approved «small task» scope. Orchestrator may fold them
into a later UI-polish wave.

## Gates
- **G1 Contract:** pass (this README opened IN_PROGRESS first — DEV-9 lesson)
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — RED exit 1 / 35 assertion failures (stub
  scaffold, tdd_guide: type errors fixed before useful red); GREEN exit 0 / 14-15 tests.
  R11 correction iterations: 3 used, all resolved (Font.rounded toolchain gap; self-comment
  tripping my own pin; existing `private struct` pin vs test seam → reverted, see below).
- **G3 Regression:** pass (`g3-regression.log`) — full suite `swift test --scratch-path
  .build-ud3` exit 0: RCKT 304/304 + R0lling 580/580 = **884/884** (baseline 870 + 14 new);
  5 guards exit 0 twice (pre- and post-correction-3); sim build exit 0
  (`BUILD_DIR=Apps/R0llingApp/build-sim-ud3`).
- **G4 Independent Check:** pass (`g4-independent.log`) — before/after contrast re-measurement
  on the fixed pair (3.92 FAIL → 7.21 PASS, fresh pixels both sides); fresh settings
  screenshots (default size, R7-inspected); bubble render artifact + platform-engine probe;
  reduced-motion source grep + test.
- **G5 Adversarial:** n/a (not in dispatch scope). R13 retest of F-P11T3-1 by the P11-T3
  reviewer remains the orchestrator's follow-up (retest matrix row: `p11t3_markdown_probe`
  + wire A3).

## Commands Run
1. `swift test --scratch-path .build-ud3 --filter UD3` (RED, stub) → exit 1 (35 failures)
2. `swift test --scratch-path .build-ud3 --filter UD3` (GREEN) → exit 0
3. `swift test --scratch-path .build-ud3` (full, run #1) → exit 1 (1 pre-existing-pin failure; g2-tdd.log correction 3)
4. `swift test --scratch-path .build-ud3` (full, final tree) → exit 0 (884/884 both bundles)
5. `python3 verification/{verify_all_subsystems,verify_theme_apple_meta_compliance,verify_assistant_chat_context,verify_transcript_keyword_tagging,verify_ui_source_contracts}.py` → exit 0 ×5 (twice)
6. `xcodebuild build … BUILD_DIR=${PWD}/build-sim-ud3` (pre-fix + post-fix) → exit 0 ×2
7. `xcrun simctl … screenshot` (before + after settings, iPhone 17e dark) → exit 0 ×2
8. `python3 docs/merge-evidence/P10-T5/tools/png_contrast.py … region/ratio` → exit 0 ×6

## Notes / Deviations
- DEV-1, DEV-3 apply (Xcode 27.2 toolchain; VM-only). No new MERGE_DEVIATIONS row needed:
  substitutions use the documented DEV-3/DEV-10 mechanism; the +3 same-class sites and the
  render-seam revert are documented here (not plan deviations).
- **Render-seam provenance:** `g4-bubble-link-injection-render.png` was produced at the green
  step by ImageRenderer on the REAL bubble struct while a temporary private→internal seam
  existed. The existing pin `CaptureAssistantA11yTests.testTranscriptBubbleUsesAccessibleTokensAndEntryLabel`
  (non-owned file) requires `private struct CaptureAssistantMessageBubble` → seam reverted
  (R8/R12). Visibility does not affect rendering, so the pixels reflect current code; the
  artifact is not auto-reproducible post-revert and is documented instead of faked.
- **Interactive tap confirmation** of non-tappable bubbles: BLOCKED headless (no tap
  injection; DEV-3/DEV-10 precedent — P11-T3 documented the same limitation for this Low
  finding). Closure: R13 reviewer retest + optional XCUITest target (BL-5 backlog).
- R7: iPhone 17e container fresh/empty at capture; injection text uses `.invalid` canaries
  only; all three PNGs visually inspected before retention. R12: only owned paths touched
  (git status verified). R10: vision-bridge oracle untouched.
