# Evidence — P8-T3 · Modes & prompts

- **Status:** DONE
- **Agent / Role:** sub-agent (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, prompt_engineer, eval_harness, security_reviewer
- **Owned Paths Touched:**
  - `Sources/RollingCaptureKit/Modes/ModePromptBuilder.swift` (NEW, 54 lines — pure system-prompt mapping + user-text pollution guard)
  - `Sources/RollingCaptureKit/Modes/ModeManager.swift` (MODIFIED, +17 → 131 lines — `updateCustomMode` edit API, built-in guard)
  - `Sources/R0lling/UI/Capture/AddCustomModeView.swift` (NEW, 237 lines — custom-mode editor sheet, H-P6T2-4)
  - `Sources/R0lling/UI/Capture/CaptureAssistantViewModel.swift` (MODIFIED, +91/-2 → 576 lines — live ModeManager sync sinks + custom-mode intents)
  - `Sources/R0lling/UI/Capture/CaptureAssistantView.swift` (MODIFIED, +55 → 778 lines — "+" pill, custom-mode context menu, editor sheet)
  - `Tests/RollingCaptureKitTests/ModePromptTests.swift` (NEW, 169 lines — 8 tests)
  - `Tests/R0llingTests/ModePromptSystemRoleTests.swift` (NEW, 299 lines — 12 tests; narrow amendment, see Deviations)
  - `docs/merge-evidence/P8-T3/**` (this directory: README, g2-tdd.log, g3-regression.log, g4-independent.log, probe + proxy + ws-client scripts, captured payload, screenshot)
- **Commit Hash (local):** N/A — orchestrator commits (R1: this agent made no git state changes)

## Gates
- **G1 Contract:** pass — README created IN_PROGRESS before any edit (G1-first, DEV-9 correction honored). Contract per master plan §8 P8-T3 + dispatch: mode prompt → `system` role; `[Mode: …]` never in user text; custom modes persisted; visibility toggles respected in picker.
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — RED-1: 4 picker-sync tests fail at ASSERTION level (stale init-time copy; EXIT=1). RED-2: full test files compile-fail "cannot find 'ModePromptBuilder' in scope" (EXIT=1, P6-T1/P6-T2 precedent). RED-3: intent members missing ("has no member 'requestAddCustomMode'" ×6, EXIT=1). GREEN: 20/20 (8 + 9 + 3) EXIT=0 after one correction iteration (sanitizer trailing-whitespace `\s*` — test-defined contract, implementation adapted).
- **G3 Regression:** pass (`g3-regression.log`) — full suite `swift test --scratch-path .build-p8t3`: **RollingCaptureKitTests 304/304 + R0llingTests 498/498 = 802/802, exit 0** (baseline 782 @ P7-T1 commit 316d3c9 + 20 new). 5 guards each exit 0 first try. Sim build: `xcodegen generate` exit 0 + `xcodebuild … BUILD_DIR=${PWD}/build-sim-p8t3` **BUILD SUCCEEDED** exit 0.
- **G4 Independent Check:** pass (`g4-independent.log` + screenshot) — (1) app-side probe on REAL compiled sources: serialized WS frame clean + serialized OpenAI body has mode prompt in `system` role and clean user text (PROBE_RESULT=PASS); (2) disposable bridge :18800 + dummy token + Hermes logging proxy :18801 (R14): app's exact WS frame accepted, turn completed end-to-end, captured bridge→Hermes body shows `system` role (bridge persona) + clean user text, instances killed after, :18790 never touched; (3) simulator render: picker composes on the new build, app alive, zero new crashes. BLOCKED (never faked): interactive mode-switching/sheet tap-through per DEV-3 + no headless input injection (P6-T1 precedent) — substituted by VM intent tests + render screenshot + source-contract guard.
- **G5 Adversarial:** n/a — not in P8-T3 gates (per dispatch).

## Prompt-role wiring design (system role path)
- **Seam (unchanged, R9-read first):** `AIRequestPayload.systemPrompt` → `OpenAIChatRequestBuilder.buildMessages` puts it in the `system` role (`payload.systemPrompt ?? defaultSystemPrompt`). No AI/** changes were needed.
- **New pure mapping:** `ModePromptBuilder.systemPrompt(for:)` returns the mode's trimmed prompt, or **nil** for an empty custom prompt so `?? defaultSystemPrompt` preserves the connector persona (AddCustomModeView "Notes (Optional)" semantics) instead of blanking it.
- **Pollution guard:** `ModePromptBuilder.sanitizedUserText(_:)` strips leading `[Mode: …]` (+ separator whitespace) forms; mid-text "[Mode:" is user content and passes through. Defense in depth over the P0 fix (CaptureSessionViewModel never injects markers into bridge user text).
- **Adoption path (documented handoffs, not wired here):** text path via AIRouter (AI/** not owned → H-P8T3-2); bridge voice/vision path needs a WS protocol field (H-P8T3-1). The seam + guard are proven by tests and the G4 probe so adoption is mechanical.

## AddCustomModeView implementation summary
- Oracle parity (R10 read-only: vision-bridge SettingsView.swift:752-935): name field, 52-symbol SF Symbol icon grid, 12 hex color presets, optional Notes editor, comma-separated quick actions, live preview; Save disabled on empty name; Cancel/Save toolbar.
- Architecture adaptation (P6-T1 pattern): dumb form state + single `onSave` callback → `CaptureAssistantViewModel.saveCustomMode` is the only writer to ModeManager (add vs update by `editingCustomMode`); picker live-syncs via the new sinks.
- Edit support (`editingMode != nil` pre-fills; title "Edit Custom Mode") — extension beyond the oracle's add-only sheet, required by dispatch test (c) edit round-trip; entry point = long-press context menu on custom pills (Edit/Delete); built-ins get no menu (immutable).
- Theme: R0llingTheme surfaces + guarded haptic helpers; adaptive icon-grid columns for narrow widths (oracle's fixed 8-column clips); a11y labels/identifiers on every control (P6-T4 pattern).

## Commands Run
1. `swift build --scratch-path .build-p8t3` (baseline) → exit 0
2. `swift test --scratch-path .build-p8t3 --filter CaptureAssistantModePickerSyncTests` (RED-1) → exit 1 (4 assertion failures)
3. `swift test --scratch-path .build-p8t3 --filter 'ModePrompt|CaptureAssistantModePickerSync'` (RED-2/RED-3) → exit 1 (compile: missing symbols/members)
4. Same filter after implementation (GREEN) → exit 0 — **20/20** (one correction iteration: sanitizer `\s*`)
5. `swift test --scratch-path .build-p8t3` (full suite) → exit 0 — **304 + 498 = 802/802**
6. Guards ×5 separately → each exit 0 (verify_all_subsystems, verify_theme_apple_meta_compliance, verify_assistant_chat_context, verify_transcript_keyword_tagging, verify_ui_source_contracts)
7. `xcodegen generate` → exit 0; `xcodebuild build -scheme R0llingApp … BUILD_DIR=${PWD}/build-sim-p8t3 CODE_SIGNING_ALLOWED=NO` → **BUILD SUCCEEDED** exit 0
8. G4 probe: `swiftc` source-closure compile → exit 0; probe run → exit 0 (PROBE_RESULT=PASS)
9. G4 bridge: proxy + disposable bridge (:18800/:18801, dummy tokens) → WS client exit 0 (turn PASS); payload inspection exit 0 (5/5 PASS); `kill` → ports free; :18790 untouched
10. G4 sim: boot/install/setenv/launch/screenshot → app alive (PID 70340), 0 new crash reports
11. `git status --short` scope proof → only owned paths modified/added (R12)

## Notes / Deviations
- **Deviation (narrow amendment, orchestrator to add a MERGE_DEVIATIONS row at commit):** `Tests/R0llingTests/ModePromptSystemRoleTests.swift` is outside the dispatch's owned list. Mechanical necessity: dispatch test (a) requires the OpenAIChatRequestBuilder seam, importable only from R0llingTests (Package.swift target deps; plan §4 boundary — RollingCaptureKitTests cannot import R0lling). Precedent: DEV-7. The owned-list file `ModePromptTests.swift` carries the pure-builder + manager suites as specified.
- **Design extension (documented, not a feature loss):** AddCustomModeView supports EDIT (oracle sheet was add-only) — dispatch test (c) requires the edit round-trip; built-ins remain immutable.
- **Picker freshness fix (real behavior change, red-proven):** the view-model previously copied `visibleModes`/`activeMode` once at init; toggles/adds/deletes on a shared ModeManager were invisible until relaunch (H-P6T2-1 adjacent). Now three @Published sinks mirror the manager live (willSet-safe: each sink uses its own emitted value + the counterpart property, which no single operation mutates simultaneously).
- **Environment:** P7-T1 committed mid-task (316d3c9, baseline 782/782); my suite/sim runs covered that tree state. No isolated-copy pattern needed (tree compiled clean throughout).
- **R7:** dummy tokens/keys only (`dummy-p8t3-token`, `dummy-key`); proxy captures request BODY only (never Authorization headers); screenshot contains no secrets. **R10:** oracle read-only, never modified. **R12:** git-status proof above; `docs/merge-evidence/P8-T2/`, `node_modules/`, `package.json`, `pnpm-lock.yaml` untracked entries are NOT mine (other sessions) — untouched.
- **Handoffs:**
  - **H-P8T3-1 (bridge owner / P9):** bridge WS protocol carries no system/mode field (`BridgeOutboundMessage.chat` = id/text/source/image; bridge owns VOICE_SYSTEM_PROMPT). Mode prompts over the voice/vision path need a protocol field + bridge-side handling; until then the P0 fix (no user-text injection) remains the correct behavior.
  - **H-P8T3-2 (P8-T2 / AI owner):** `AIRouter.askAssistant` builds `AIRequestPayload` without `systemPrompt`; adopting mode prompts on the text path = pass `ModePromptBuilder.systemPrompt(for:)` through a router/connector parameter (seam proven; AI/** not owned here).
  - **H-P8T3-3 (P7-T1 / AppState owner):** app-wide shared ModeManager — SettingsView creates its own instance (SettingsView.swift:570), so cross-surface live sync (settings toggles → assistant picker) still needs the app-level owner (H-P6T2-1). My sinks sync within a shared instance.
  - **H-P8T3-4 (future UI):** `VisionMode.quickActions` persist but no quick-action chips render in the picker (P6-T1 deliberate omission; out of P8-T3 scope).
- **Parity/ledger (R15/R5):** feature-inventory row 94 can move MISSING → covered (AddCustomModeView landed in P8-T3); §13 ledger update is orchestrator-only.