# MERGE UI DECISIONS — ROLLING-VISION-MERGE

> P6-T3 · UI checkpoint preparation (master plan §8: "Κλείδωμα τελικής θέσης του assistant πριν το polish").
> Purpose: make the written USER decision (plan Accept: «Γραπτή απόφαση χρήστη») informed and cheap.
> This document is analysis only — no code changed. The orchestrator grills the user, then fills §6.
> All current-state claims below were verified against actual source on 2026-12-09 (checks logged in
> `docs/merge-evidence/P6-T3/g4-independent.log`).

---

## 1. Current state (verified)

The assistant lives as a **primary destination** (tab-like full-screen surface), implemented in P6-T1
(commit `3ec9be2`, tree unchanged since — verified via `git diff 3ec9be2..HEAD` on the app file).

- `Sources/R0lling/App/R0llingApp.swift`:
  - `MainDestination` enum (lines 393–428) has 8 cases: `today`, `journal`, `fitness`, `wellness`,
    `vault`, `studio`, `assistant`, `settings`. `.assistant` renders `CaptureAssistantView()` (lines 137–141).
  - The floating nav bar shows only the 4 **primary** destinations (`primaryDestinations = [.today, .journal,
    .fitness, .wellness]`, line 76). The assistant is reached via the **quick-actions overlay** ("Βοηθός",
    `sparkles` icon — `QuickAction.assistant`, lines 356–385) or the debug hook
    `R0LLING_INITIAL_DESTINATION=assistant` (lines 48–74, DEV-10; never set in production).
  - `openQuickAction(.assistant)` sets `selectedDestination = .assistant` (lines 339–340) — one tap from any screen.
- `Sources/R0lling/UI/Capture/CaptureAssistantView.swift` (692 lines, thin by contract): six elements —
  preview, transcript, mic, mode picker, status, snap. The existing journal `AssistantView` (chat hub,
  observation game, meal review, agent memory) stays reachable via the status-bar "Journal assistant tools"
  button → `.sheet(AssistantView())` (line 97) — R8/D4 no-feature-lost, pinned by test.
- `Sources/R0lling/UI/TodayView.swift` (639 lines): **zero assistant references** (verified by grep) —
  it already presents 3 sheets (item sheet, share composer, date picker), so a sheet pattern exists there.
- App lifecycle policy: background/lock → honest pause/resume via `AppState.handleScenePhaseChange`
  (A07; AppState.swift lines 1207–1230). No background-audio continuation path exists today.

### Screenshots (P6-T1 evidence — referenced by path, not duplicated)

| Shot | Path |
|---|---|
| Assistant on iPhone 17 (pinned sim) | `docs/merge-evidence/P6-T1/g4-assistant-iphone17.png` |
| Assistant WIDE — iPhone 18 Pro Max | `docs/merge-evidence/P6-T1/g4-assistant-wide-iphone18promax.png` |
| Assistant NARROW — iPhone 17e | `docs/merge-evidence/P6-T1/g4-assistant-narrow-iphone17e.png` |
| Today / Journal / Fitness / Wellness tabs | `docs/merge-evidence/P6-T1/g4-nav-{today,journal,fitness,wellness}-iphone17.png` |

These satisfy the plan's P6-T3 independent check ("σύγκριση σε μικρό/μεγάλο iPhone"): WIDE/NARROW shots
show the assistant layout adapting with no clipping. No fresh simulator shot was taken for this task:
no simulator was booted at analysis time, the P6-T1 artifact is same-day and the app source is provably
unchanged since (`3ec9be2`), and booting a sim on this memory-constrained host is disproportionate for an
analysis-only checkpoint. (Documented deviation-free choice; a fresh shot remains possible before the grill.)

---

## 2. Alternatives

### (a) TAB — current implementation (primary destination)

**Description.** `MainDestination.assistant` → full-screen `CaptureAssistantView`, entered via the global
quick-actions overlay ("Βοηθός") or deep link/debug hook. The journal `AssistantView` tools remain a sheet
inside it.

```
┌─────────────────────────────┐        quick-actions overlay (any screen)
│  CaptureAssistantView       │                 ┌──────────────┐
│  preview / transcript /     │   tap Βοηθός →  │ Νέα σημείωση │
│  mic / mode / status / snap │                 │ Εισαγωγή     │
│                             │                 │ Βοηθός  ←─── │
│  [Journal assistant tools]  │                 │ Studio/Vault/│
│   → sheet(AssistantView)    │                 │ Settings     │
├─────────────────────────────┤                 └──────────────┘
│ ⌂ Σήμερα  📖 Ημερολ.  …    │   floating nav (4 primary tabs)
└─────────────────────────────┘
```

- **Delta from current state:** none — already implemented, 38/38 tests green (P6-T1 G2), screenshot-verified.
- **Navigation impact:** assistant is a peer of Today/Journal/Fitness/Wellness; one tap from anywhere via the
  overlay. No modal layering; state persists per visit (session is per-destination `@StateObject` — handoff H-2).
- **Accessibility (feeds P6-T4):** full-screen focus order = screen order; 12+ explicit accessibility labels
  already present (verified: status capsule, state pill, mode pills, mic, snap, reset, error dismiss, bubbles);
  Dynamic Type reflows at full width. **Lowest P6-T4 workload.**
- **Pros:** zero cost; proven headless test path (DEV-10 hook); richest surface for the 6-element composition;
  R8 reachability pinned by test; global one-tap entry already exists.
- **Cons:** assistant is not one of the 4 primary tabs — users must know the overlay (discovery cost);
  full-screen context switch away from Today.
- **Risks:** minimal. Per-visit session lifetime (H-2) is orthogonal to placement.

### (b) TODAY SHEET — assistant presented as a sheet from TodayView

**Description.** A new entry point in `TodayView` (button/section) presents `CaptureAssistantView` as a
`.sheet`. The quick-actions "Βοηθός" entry would be rewired to present the same sheet (or removed — but
removal is a navigation feature change; R8 requires an entry to remain).

```
┌─────────────────────────────┐      tap "Βοηθός"        ┌─────────────────────────────┐
│  TodayView                  │ ───────────────────────→ │ ╔═ sheet (modal) ═════════╗ │
│  Σήμερα header              │                          │ ║ CaptureAssistantView   ║ │
│  [Βοηθός] ← new entry       │      (Today dims)        │ ║ preview/transcript/mic  ║ │
│  entries list…              │                          │ ║ mode/status/snap        ║ │
│                             │                          │ ║ [Done / dismiss]        ║ │
└─────────────────────────────┘                          ╚════════════════════════╝ │
```

- **Delta:** ~2 files — `TodayView.swift` (+entry button, +sheet state; pattern already used 3× there),
  `R0llingApp.swift` (`.assistant` destination case removal or keep-as-fallback + quick-action rewire).
  Estimate: small–medium (≈1–2 h incl. test updates; existing navigation tests reference `.assistant`).
- **Navigation impact:** assistant becomes modal-over-Today; leaves the destination list; the DEV-10 debug
  hook no longer reaches it (headless tap automation is blocked — P6-T1 G4c precedent — so a fresh debug
  affordance or manual VM interaction would be needed for screenshot regression).
- **Accessibility:** iOS sheets trap focus by default (good); needs an explicit labeled dismiss control
  (pattern exists: `keyboardShortcut(.cancelAction)` in the quick-actions panel); content labels carry over
  unchanged. Dynamic Type inside sheet insets — minor reflow risk. **Medium P6-T4 workload.**
- **Pros:** assistant adjacent to the daily hub; clear modal semantics ("open, use, close"); TodayView sheet
  pattern already proven in-repo.
- **Cons:** loses peer-status (no persistent assistant surface); sheet-over-content hurts the preview area
  (glasses frames need vertical room); new test/debug path needed; rewires a tested navigation contract.
- **Risks:** medium — touches two owned files of other phases' contracts (TodayView is P6-adjacent,
  R0llingApp.swift was P6-T1's narrow amendment); headless verification path regresses.

### (c) EMBEDDED PANEL — assistant inline within an existing screen

**Description.** `CaptureAssistantView` rendered as an inline section inside a host screen (natural hosts:
`TodayView` or `CalendarView`), no navigation of its own.

```
┌─────────────────────────────┐
│  Host screen (e.g. Today)   │
│  header / entries…          │
│  ┌───────────────────────┐  │
│  │ ▓ Assistant panel ▓   │  │  ← inline, height-constrained
│  │ preview (small)       │  │    nested inside host ScrollView
│  │ transcript (scroll)   │  │
│  │ [mic] mode status snap│  │
│  └───────────────────────┘  │
│  more host content…         │
└─────────────────────────────┘
```

- **Delta:** ~3 files — host screen (+section), `CaptureAssistantView.swift` (692-line full-screen
  composition needs height-constrained adaptation: preview sizing, internal scroll vs parent scroll),
  `R0llingApp.swift` (destination removal). Estimate: medium–large; the largest layout refactor of the three.
- **Navigation impact:** none (no entry/exit); assistant visibility competes with host content; on small
  screens the panel would be heavily compressed or collapsed.
- **Accessibility:** highest risk — VoiceOver swipe order interleaves host and panel content; nested scroll
  containers confuse rotor/scroll gestures; Dynamic Type at inline width is the worst reflow case of the
  three options. **Highest P6-T4 workload** (likely needs its own layout pass + label re-audit).
- **Pros:** always-visible assistant; no context switch; "companion" feel.
- **Cons:** biggest cost and a11y risk; preview/transcript/mic cramped inline; host screen (TodayView/Journal)
  is already content-dense; breaks the P6-T1-verified full-screen layout and its screenshots.
- **Risks:** high — rework of committed, tested UI; regression surface across host + panel; VM-only testing
  (DEV-3) makes the layout iteration loop slower (no headless tap path).

---

## 3. Recommendation

**Keep (a) TAB — the current P6-T1 implementation.** Rationale: it is the only option with zero delta
(already implemented, 38/38 tests, WIDE/NARROW screenshot-verified), it preserves the proven headless
verification path (DEV-10 hook — options b/c would need new debug affordances because headless tap
automation is blocked), it carries the lowest P6-T4 accessibility workload (full-screen focus order,
existing labels, full-width Dynamic Type reflow), and its main UX weakness (assistant not among the 4
primary tabs) is already mitigated by the global quick-actions one-tap entry from any screen. The
journal-tools sheet coexistence (R8/D4) is pinned by test and works identically under any host, so no
option loses features — but only (a) avoids paying re-implementation, re-testing and re-screenshotting
cost for a layout that is already green. If the user's real concern is assistant *discovery* (not knowing
about the overlay), a cheap middle path exists within (a): promote `.assistant` into `primaryDestinations`
(one-line change, tab bar grows to 5 buttons — needs a narrow-width legibility check) rather than moving
the assistant into a sheet or panel.

---

## 4. Secondary decision item (same grill) — Info.plist background modes

**Question.** Add `audio` and/or `processing` to `UIBackgroundModes` in `Apps/R0llingApp/Info.plist`?

**Verified facts.**
- Oracle (`~/vision-bridge/ios/ClaudeVision/Info.plist`, read-only) declares 5 modes:
  `audio`, `bluetooth-central`, `bluetooth-peripheral`, `external-accessory`, `processing`.
- Merged plist declares 3 (the bluetooth/external-accessory ones) → the 2 `plist_bgmode` parity gaps
  flagged at P3 close and re-flagged at P5 close, attribution pending, explicitly deferred to this
  checkpoint (`docs/merge-evidence/parity/P3/README.md`, `…/P5/README.md`).
- **No consumer exists in either codebase:** zero `BGTask`/`BGProcessingTask`/`beginBackgroundTask` hits
  in merged `Sources/` and in vision-bridge (grep-verified). `processing` would be a declaration with no
  user today.
- Product behavior is honest-pause: background/lock → `handleScenePhaseChange` → glasses lifecycle event
  (A07). There is no background voice-session continuation path; assistant voice runs in the foreground
  destination.
- No plan task owns Info.plist background-mode additions (P3 README justification).

**Options.**
1. **Add both now** — closes the parity gaps cosmetically; but `audio` without a real background-audio use
   case is a classic App Review rejection vector (background modes must match actual behavior), and
   `processing` has no consumer at all. Parity-for-parity's-sake here creates review risk, not value.
2. **Keep as-is (recommended)** — the 2 gaps stay open with the written justification already on record
   (P3/P5 parity READMEs). Zero risk, zero cost; the gaps are "unjustified" only until a background flow
   is defined, which none is.
3. **Conditional add (future policy)** — add `audio` only when a background assistant-voice session becomes
   a defined feature (new task; Audio owner per plan §6 ownership matrix; would also need the real
   background playback path, not just the plist line). Defer `processing` indefinitely unless a DAT/BGTask
   consumer actually appears.

**Recommendation:** option 2 now, with option 3 as the recorded future policy. The plist line is not the
feature; the background flow is. If the user *wants* background voice continuation as a product goal, that
is a feature decision that spawns an Audio-phase task — say so in the grill and we will scope it there.

---

## 5. What the grill needs to decide (summary for the orchestrator)

1. **Assistant placement:** keep TAB (recommended) / move to Today sheet / embed inline — or keep TAB +
   promote assistant to a 5th primary tab button (discovery fix within option a).
2. **Background modes:** keep current 3-mode plist with justified gaps (recommended) / add `audio`+`processing`
   now / commit to the conditional-add policy.

---

## 6. User Decision

**Status: DECIDED** — grill held 2026-12-09 (orchestrator + user, question tool).

### Decision 1 — Assistant placement: **(a+) TAB + promote to 5th primary tab**
The user chose option (a+): the assistant stays a full-screen destination (current P6-T1
implementation) AND `.assistant` is promoted into the primary tab bar as a 5th button
(currently `[.today, .journal, .fitness, .wellness]`). Rationale accepted from §3: zero-delta
base + better discovery; the narrow-width legibility check is REQUIRED before closure
(implemented + screenshot-verified in the P6-T3 completion commit).

### Decision 2 — Info.plist background modes (`audio`, `processing`): **KEEP AS-IS + CONDITIONAL POLICY**
The user chose the recommended option: do NOT add the two missing background modes now.
Recorded conditional policy (binding for future tasks):
- `audio`/`processing` bgmodes are added ONLY when a background voice/session flow becomes a
  DEFINED feature (spawns an Audio-phase task with its own use-case documentation).
- Until then the app policy remains honest-pause on background (A07) — no background-audio path exists.
- The 2 plist_bgmode parity gaps stay OPEN-BY-POLICY in the inventory (written justification per
  R15 — this section IS the justification); they do NOT block phase closes.
- App Review risk of declaration-without-use-case explicitly accepted as avoided by this choice.

### Implementation note (Decision 1)
Promotion implemented in the P6-T3 completion commit: `primaryDestinations` extended with
`.assistant` + source-contract test pinning it + narrow-width (iPhone 17e) tab-bar legibility
screenshot in `docs/merge-evidence/P6-T3/`. AssistantView reachability (R8/D4 sheet route)
unaffected.

- **Date:** ____-__-__
- **Decision 1 — assistant placement (a/b/c or a+promote):**
- **Decision 2 — bgmode audio/processing (keep / add now / conditional policy):**
- **User wording (verbatim):**
- **Consequences / follow-up tasks spawned:**