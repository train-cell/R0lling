# Evidence — P8-T4 · Offline / failure behavior

- **Status:** DONE
- **Agent / Role:** sub-agent (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, prompt_engineer, eval_harness, security_reviewer]
- **Owned Paths Touched:** (final — `git status` scope proof below)
  - `Sources/R0lling/AI/AIErrorTaxonomy.swift` (MODIFIED +8: promoted 7204/7205 from AIRouter locals — values unchanged; NEW `directEmptyModel = 7009`)
  - `Sources/R0lling/AI/AIRetryPolicy.swift` (NEW, 71 lines — pure bounded retry policy, ReconnectBackoff pattern)
  - `Sources/R0lling/AI/AIHTTPClient.swift` (MODIFIED +14/−17: retry decisions/delays delegate to `AIRetryPolicy.production`; behavior identical — former inline constants mirrored)
  - `Sources/R0lling/AI/AIRouter.swift` (MODIFIED +12/−7: taxonomy references replace local 7204/7205; `askAssistant` gains `mode: VisionMode? = nil` → `systemPrompt` via `ModePromptBuilder.systemPrompt(for:)` — H-P8T3-2)
  - `Sources/R0lling/AI/DirectAPIConnector.swift` (MODIFIED +12/−1: empty-model typed guard 7009 pre-network; trimmed model sent — mirrors the R3-012 empty-key pattern)
  - `Tests/R0llingTests/AIFailureBehaviorTests.swift` (NEW, 24 tests — see Narrow Amendment)
  - `docs/merge-evidence/P8-T4/**` (this folder: README.md, g2-tdd.log, g3-regression.log, g4-independent.log, p8t4_mock_provider.py, p8t4_failure_probe.swift)
  - NOTHING else touched — foreign in-flight files at task start (AppState.swift/RollingBufferService.swift = P7-T2, committed mid-task as `ef28862`) left untouched (R5/R12).
- **Commit Hash (local):** N/A — orchestrator commits (R1). Suggested: `git add Sources/R0lling/AI docs/merge-evidence/P8-T4 Tests/R0llingTests/AIFailureBehaviorTests.swift`

## Contract (G1)

Master plan §8 P8-T4: «Καθαρά error states, χωρίς ψευδοδεδομένα».
Contract: **Model missing → error state · timeout → retry policy · καμία εφεύρεση απάντησης (never fabricate an answer)**.
Depends: P8-T1 (DONE — `1e8ff0d`). DO NOT touch: AppState.swift / Buffer/** / DAT/** (P7-T2 in flight), Modes/**, UI/Capture/**, ledger.

Handoffs to absorb:
1. **P8-T1 item 1:** promote local router codes 7204/7205 into `AIErrorTaxonomy.swift` (values unchanged).
2. **H-P8T3-2:** `AIRouter.askAssistant` doesn't pass systemPrompt — adopt `ModePromptBuilder.systemPrompt(for:)` (seam proven in P8-T3).
3. **P8-T2 boundary:** bridge WS frames bypass the request builder — documented, not silently claimed (see Notes).

## Design (settled after R9 reads — zero guessing)

Reads before design: `AIRouter.swift`, `AIErrorTaxonomy.swift`, `HermesConnector.swift`, `DirectAPIConnector.swift`, `AIHTTPClient.swift`, `AIConnectorProtocol.swift`, `OpenAIChatRequestBuilder.swift` (parse path), `ModePromptBuilder.swift`, `VisionMode.swift`, `AIRoutingPolicy.swift`, `ReconnectBackoff.swift` + `VisionBridgeClient/Transport` (READ-ONLY backoff context), `SpeechPipeline.swift` (P4-T2 classify contract), `KeychainSecretStore.swift`, `AISettings` (Models.swift), existing tests (`AIHTTPClientTests` URLProtocol seam, `AIRouterCancellationTests`, `ModePromptSystemRoleTests`), guards (`verify_assistant_chat_context.py` pins the exact AIRouter context line — preserved), P8-T1/T2/T3 evidence READMEs.

### Failure-state design

- **(a) Model/provider missing → typed error state, honest message, NO fabricated reply:**
  - Provider-missing: already typed via P8-T1 policy → 7204 `noTextProviderConfigured` (pinned by new tests at router level).
  - **NEW gap closed:** `DirectAPIConnector` with empty/whitespace `modelName` currently sends `"model": ""` to the provider (reachable: Settings model field is free text; only URLs are validated). Adds a pre-network typed guard `directEmptyModel = 7009` (same class as R3-012 empty-key 7004/7104). Hermes hardcodes its model → not applicable.
  - Empty token/key guards (7104/7004) pinned by new tests.
  - UI-visible honesty: typed NSError carries `NSLocalizedDescriptionKey`; AppState's existing catch renders `error.localizedDescription` (read-only evidence: AppState.swift:795-797). No AI-layer path returns a fabricated reply on failure (recall's local fallback is explicitly labeled "Το AI δεν ήταν διαθέσιμο" — already pinned by AIRouterCancellationTests, not duplicated).
- **(b) timeout → bounded retry policy:**
  - NEW pure `AIRetryPolicy` (ReconnectBackoff pattern — repo precedent for a pure, injectable backoff seam): production constants moved from AIHTTPClient (maxRetryCount=2 → **3 total attempts**, baseDelay 0.4s, capped-exponential delays 0.4/0.8s, retryable statuses {408,425,429,500,502,503,504}). `AIHTTPClient.postJSON` delegates to it — behavior preserved exactly (existing AIHTTPClientTests stay green).
  - Timeout (`URLError.timedOut`) flows through the transport-error retry branch → bounded retries → typed `retryExhausted` (7006/7106). Pinned at unit level via the established URLProtocol stub seam (AIHTTPClientTests pattern): timeout → exactly 3 attempts → typed error; non-retryable 400 → 1 attempt (fail fast); retryable 503 → 3 attempts then typed httpRejected.
  - Alignment with transport backoff: same shape as `ReconnectBackoff` (deterministic, capped-exponential, finite schedule — no infinite loop); HTTP request retries are intentionally shorter than the WS reconnect schedule (2/4/8/15/30s) because a request retry budget must not stall the UI for minutes.
- **(c) empty/malformed provider response → typed error, never silent success:**
  - `OpenAIChatRequestBuilder.parseChatCompletionResponse` already throws typed 7107/7007 on invalid JSON / empty content / missing choices. Pinned by new tests, including that the (dead) `fallbackReply` parameter is NEVER emitted — it stays in the public signature because `OpenAIChatRequestBuilderTests.swift:225` (not owned, R12) pins it; documented as reserved-unused.
- **(d) bridge-down voice path → error state aligned with P4-T2:**
  - `routingDecision(.voice, bridgeReachable: false)` → `.error(.bridgeUnavailable)` (typed, honest message — P8-T1).
  - Alignment proof: `ServerSTTPipeline.classify` with a failing client → `.fallbackRequired(.transportFailed)`; empty transcript → `.fallbackRequired(.emptyTranscript)`. Voice failure = typed fallback signal (Apple on-device STT per P4-T2 contract), never a fabricated transcript. The runtime fallback stays owned by SpeechManager (P4-T2) — not re-implemented here.
- **(e) systemPrompt flows through askAssistant (H-P8T3-2 pinned):**
  - `askAssistant(prompt:contextEntries:agentMemory:)` gains `mode: VisionMode? = nil` (source-compatible — AppState call site untouched, P7-T2 in flight). When a mode is given: `systemPrompt: ModePromptBuilder.systemPrompt(for: mode)` → `AIRequestPayload` → builder system role (P8-T3 seam). nil mode → nil systemPrompt (connector default persona preserved). Empty custom prompt → nil is already pinned upstream (ModePromptTests, P8-T3) — not duplicated.
  - Production call-site wiring (AppState/UI passing the active mode) is a handoff item — AppState not owned here (R12).

### Taxonomy additions
- `directEmptyModel = 7009` (Direct family, pre-network model-missing guard).
- Promoted: `routerNoProviderConfigured = 7204`, `routerPolicyInvariantViolation = 7205` (from AIRouter locals; values unchanged; no test pinned the local declarations — verified by grep).

### Narrow Amendment (documented, DEV-11 precedent)
The dispatch pins the new test file to `Tests/RollingCaptureKitTests/AIFailureBehaviorTests.swift`. That target depends ONLY on `RollingCaptureKit` (Package.swift:70-77; plan §4 boundary — CaptureKit never imports R0lling, verified: zero `import R0lling` in Tests/RollingCaptureKitTests). Tests (a)(b)(c)(e) exercise `AIRouter`/connectors/`AIHTTPClient`/`OpenAIChatRequestBuilder` — importable only from `R0llingTests`. The file therefore lives at **`Tests/R0llingTests/AIFailureBehaviorTests.swift`** — the exact mirror of DEV-11 (P8-T3 added `Tests/R0llingTests/ModePromptSystemRoleTests.swift` for the same mechanical necessity, orchestrator-approved). Orchestrator to add a MERGE_DEVIATIONS row at commit.

## Gates
- **G1 Contract:** pass — this README opened IN_PROGRESS before any code edit (DEV-9 lesson applied).
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — RED-A: tests written FIRST against unchanged sources → exit 1, compile-fail on all four new API surfaces (`routerNoProviderConfigured`/`directEmptyModel` absent, `AIRetryPolicy` not found, extra argument `mode`). RED-B: stub phase (wrong retry values 9/5.0, mode param ignored, no empty-model guard) → exit 1, **24 executed / 13 assertion failures** on exactly the new-behavior surfaces (one test-file URL-host bug diagnosed + fixed between RED-B runs — R9, test-side only). GREEN: real implementation (tests NOT touched) → exit 0, **43/43** (24 new + AIHTTPClientTests 5 + AIRouterCancellationTests 2 + OpenAIChatRequestBuilderTests 12 — the AIHTTPClient delegation preserved behavior). R11 budget: 0 product-side correction iterations.
- **G3 Regression:** pass (`g3-regression.log`) — FULL `swift test --scratch-path .build-p8t4`: **856/856, 0 failures, exit 0** — RollingCaptureKitTests **304/304** + R0llingTests **552/552**. Baseline arithmetic vs dispatch (832/832 incl. P7-T2 in-flight): 832 + 24 new = 856 ✓ (R0llingTests 528 + 24 = 552; P7-T2 committed mid-task as `ef28862` "832/832" — consistent; P9-T3 `af49baa` is docs-only, 0 Swift/Py files). **5/5 guards each exit 0** (verify_all_subsystems, verify_theme_apple_meta_compliance, verify_assistant_chat_context — pins the exact AIRouter context line, preserved — verify_transcript_keyword_tagging, verify_ui_source_contracts). Tree compiled clean throughout (P7-T2 landed committed mid-run; isolated-copy pattern NOT needed).
- **G4 Independent Check:** pass (`g4-independent.log`) — black-box failure injection, production stack outside XCTest: **26/26 probe checks PASS** (router 7/7: typed 7204 no-fabrication + bridge-down decisions + empty-model 7009 pre-network; mock 12/12: H-P8T3-2 E2E wire proof — mode prompt in system role of captured bytes + clean user text, empty/malformed → typed 7107 never-silent, 503 → typed 7102 after exactly 3 server-observed attempts, dead port → 7106; timeout 5/5: REAL 20s URLSession timeouts vs 21s slow provider → bounded 3 attempts (64.2s wall) → typed 7106; signal lifecycle 2/2: disposable bridge :18800 UP → `.bridgeVoice`, KILLED → typed `.error(.bridgeUnavailable)` + honest message). R14: mock :18804 + bridge :18800 dummy tokens, killed after; live :18790 never contacted (confirmed listening throughout). Manual device matrix **BLOCKED per DEV-3** (documented, never faked).
- **G5 Adversarial:** n/a per task prompt.

## Commands Run
1. `swift test --scratch-path .build-p8t4` (baseline pre-change, incl. P7-T2 in-flight) → exit 0
2. `swift test --scratch-path .build-p8t4 --filter AIFailureBehavior` (RED-A — tests first, sources unchanged) → exit 1 (compile-fail: new API absent — expected red)
3. `swift test --scratch-path .build-p8t4 --filter AIFailureBehavior` (RED-B stub phase, first run) → exit 1 (17 failures; 2 tests failed for a test-side URL-host reason — diagnosed R9, fixed)
4. `swift test --scratch-path .build-p8t4 --filter AIFailureBehavior` (RED-B rerun) → exit 1 (**24 executed / 13 assertion failures** — clean new-behavior red)
5. `swift test --scratch-path .build-p8t4 --filter 'AIFailureBehavior|AIHTTPClientTests|AIRouterCancellationTests|OpenAIChatRequestBuilderTests'` (GREEN) → exit 0 (**43/43**)
6. `swift test --scratch-path .build-p8t4` (G3 FULL) → exit 0 (**856/856**: 304 CaptureKit + 552 R0lling)
7. `python3 verification/verify_all_subsystems.py` → exit 0
8. `python3 verification/verify_theme_apple_meta_compliance.py` → exit 0
9. `python3 verification/verify_assistant_chat_context.py` → exit 0
10. `python3 verification/verify_transcript_keyword_tagging.py` → exit 0
11. `python3 verification/verify_ui_source_contracts.py` → exit 0
12. `swiftc -parse-as-library -I .build-p8t4/debug -L .build-p8t4/debug -lR0lling -lRollingCaptureKit docs/merge-evidence/P8-T4/p8t4_failure_probe.swift -o /tmp/p8t4-failure-probe` → exit 0
13. `/tmp/p8t4-failure-probe router` → exit 0 (7/7)
14. `python3 p8t4_mock_provider.py` (background, :18804) → MOCK-LISTENING
15. `/tmp/p8t4-failure-probe mock` → exit 0 (12/12)
16. `/tmp/p8t4-failure-probe timeout` (background, ~64s) → exit 0 (5/5)
17. Disposable bridge `VISION_BRIDGE_TOKEN=p8t4-dummy-token-not-real … server.py --port 18800` → health 200; `/tmp/p8t4-failure-probe signal 18800` → exit 0 (UP); `kill` bridge; `signal 18800` again → exit 0 (DOWN → typed error)
18. Cleanup: mock/bridge killed; `lsof -i :18804/:18800` → 0 lines; `:18790` (PID 935) still listening, never contacted

All swift/swiftc commands ran with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer` (DEV-1).

## Notes / Deviations
- **Narrow Amendment (orchestrator: add a MERGE_DEVIATIONS row at commit — DEV-12 candidate):** the dispatch pinned the new test file to `Tests/RollingCaptureKitTests/AIFailureBehaviorTests.swift`, but that target depends ONLY on `RollingCaptureKit` (Package.swift:70-77; plan §4 — zero `import R0lling` in Tests/RollingCaptureKitTests, verified). Tests (a)(b)(c)(e) exercise R0lling-module seams → the file lives at `Tests/R0llingTests/AIFailureBehaviorTests.swift`. Exact mirror of DEV-11 (P8-T3, orchestrator-approved), reverse direction. Tests-only; no production behavior impact.
- **Handoffs absorbed:** (1) P8-T1 item 1 — router codes 7204/7205 promoted into `AIErrorTaxonomy.swift` (values unchanged; AIRouter locals removed; no test pinned the locals — grep-verified). (2) H-P8T3-2 — `askAssistant` now adopts `ModePromptBuilder.systemPrompt(for:)` via a new optional `mode:` parameter (source-compatible; AppState call sites unchanged — P7-T2/P7-owner territory). **Remaining handoff:** the app-layer call sites (AppState/UI) may now pass the active mode to get mode-aware text chats; wiring them is NOT owned by P8-T4 (R12). (3) P8-T2 WS boundary — see below.
- **P8-T2 WS boundary (documented, not silently claimed):** bridge WS frames (`VisionBridgeClient.sendMessage/uploadImage/chatREST`) bypass `OpenAIChatRequestBuilder` by design (Transport layer; read-only context here). P8-T4 failure paths do NOT touch that boundary: the typed failure states are produced at the routing-policy and HTTP-connector layers. WS-frame redaction/retry policy remains a Transport-owner decision (P8-T2 handoff item 1, still open).
- **Bridge WS voice-path failure behavior** (session-lost UI state, reconnect backoff) is owned by Transport/P5-T4 (read-only context: `ReconnectBackoff` capped schedule, typed auth errors). P8-T4 pins the AI-layer error state for bridge-down (typed routing decision + `ServerSTTPipeline.classify` fallback alignment) and proves it black-box against the real disposable-bridge lifecycle (UP → `.bridgeVoice`; killed → typed `.error(.bridgeUnavailable)`).
- **`parseChatCompletionResponse.fallbackReply` parameter:** dead (never emitted — the function throws on empty/malformed) but kept in the public signature because `OpenAIChatRequestBuilderTests.swift:225` (not owned, R12) pins it. New tests prove it NEVER surfaces (assertion: the distinctive fallback string never appears in any thrown message or result). Reserved-unused; a future owner may remove it with the pinned test.
- **Mid-task commits (orchestrator-owned):** P7-T2 landed as `ef28862` ("832/832" — matches the dispatch baseline exactly) and P9-T3 as `af49baa` (docs-only, 0 Swift/Py files) DURING this task. My G3 run covered the tree including P7-T2's changes; baseline arithmetic verified (832 + 24 = 856). No conflict with owned paths.
- **R15/G6 parity sweep + §13 ledger:** orchestrator-only (R5) — reminder passed in the report.
- **R7:** dummy credentials only (`p8t4-dummy-token-not-real`, `p8t4-dummy-key`); probe Keychain keys unique (`p8t4.probe.*`) and self-deleted; captured wire body synthetic-only (deleted after run); no real secret read/written. **R10:** oracle untouched. **R12:** `git status` scope proof — only owned paths modified/added.