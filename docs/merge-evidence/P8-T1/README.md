# Evidence — P8-T1 · Ενιαίο AI routing

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, prompt_engineer, eval_harness, security_reviewer]
- **Owned Paths Touched:**
  - `Sources/RollingCaptureKit/Transport/AIRoutingPolicy.swift` (NEW, 117 — pure decision type: modality × availability → routing decision)
  - `Sources/R0lling/AI/AIRouter.swift` (MODIFIED, 352 → 401: +59/−10 — delegates text routing to the policy; new public `routingDecision(for:bridgeReachable:)` single entry point)
  - `Tests/RollingCaptureKitTests/AIRoutingPolicyTests.swift` (NEW, 255 — 14 tests: full decision table + independence + sweep + R7 pins)
  - `docs/merge-evidence/P8-T1/**` (this folder, G1-first: README.md, g2-tdd.log, g3-regression.log, g4-independent.log, p8t1_routing_probe.swift, p8t1_router_probe.swift)
  - `HermesConnector.swift` / `DirectAPIConnector.swift`: **UNCHANGED** — signatures preserved (task: "unchanged where possible"; the policy operates above them, zero diff needed).
  - Nothing else touched — `git status --short` scoped to owned paths proves it. Foreign in-flight files (AppState.swift = P7-T1, JournalMediaImporter.swift, CaptureJournalIntegrationTests.swift, docs/merge-evidence/P7-T1/) left untouched (R5/R12).
- **Commit Hash (local):** N/A — orchestrator commits (R1). Suggested: `git add Sources/RollingCaptureKit/Transport/AIRoutingPolicy.swift Sources/R0lling/AI/AIRouter.swift Tests/RollingCaptureKitTests/AIRoutingPolicyTests.swift docs/merge-evidence/P8-T1`

## Contract (G1)

Master plan §8 P8-T1: «Ένα μοντέλο επιλογής provider αντί για δύο ασύνδετα stacks».
Contract: Text → Hermes/Direct κατά policy· audio/vision → `VisionBridgeClient` → bridge → Hermes· ένα `AIRoutingPolicy` με tests.
Depends: P5-T1 (DONE — transport seam). DO NOT touch: Audio/**, Session/**, UI/**, AppState.swift (P7-T1 in flight), ledger.

## Design (settled after R9 reads — zero guessing)

Reads before design: `AIRouter.swift`, `HermesConnector.swift`, `DirectAPIConnector.swift`, `AIConnectorProtocol.swift`, `AIErrorTaxonomy.swift`, `VisionBridgeClient.swift` (ClaudeBridge), `VisionBridgeTransport.swift`, `SpeechPipeline.swift`/`SpeechManager.swift` (READ-ONLY), `CaptureAssistantLiveSession.swift` (READ-ONLY consumer), `bridge/server.py` routes (:470-483, handle_message :977, handle_ws :1007-1030 — READ-ONLY), P5-T1/P4-T2 evidence, existing AIRouter tests (no test pins provider-selection or router-missing codes; ask*-tests use `connectorOverrideForTesting`).

- **`AIRoutingPolicy`** in `Sources/RollingCaptureKit/Transport/` (owned; the new test file lives in `RollingCaptureKitTests`, which depends only on CaptureKit — plan §4 boundary: CaptureKit never imports R0lling, so the policy is a pure value-type decision table with its own enums).
- **Inputs:** modality (.text/.voice/.vision) + availability signals exactly per task DESIGN: `hermesTextAvailable` (Hermes token present), `directTextAvailable` (Direct API key present), `bridgeReachable`.
- **Decision table (8 rows = every modality × availability combination):**

  | Modality | hermes | direct | bridge | Decision |
  |---|---|---|---|---|
  | text | ✓ | any | any | `.hermes` (primary) |
  | text | ✗ | ✓ | any | `.direct` (fallback — NEW; previously a dead end) |
  | text | ✗ | ✗ | any | `.error(.noTextProviderConfigured)` (typed, no fake data — instinct 72) |
  | voice | any | any | ✓ | `.bridgeVoice` |
  | voice | any | any | ✗ | `.error(.bridgeUnavailable)` |
  | vision | any | any | ✓ | `.bridgeVision` |
  | vision | any | any | ✗ | `.error(.bridgeUnavailable)` |

  Modality isolation: text never consults `bridgeReachable`; voice/vision never consult the text signals (pinned by independence tests + 24-combination sweep).
- **Voice-fallback alignment (don't duplicate):** Apple on-device STT fallback stays owned by `ServerSTTPipeline.classify` → `.fallbackRequired` → `SpeechManager` (P4-T2 contract). A `.bridgeUnavailable` voice decision means "do NOT route via the bridge" — the policy does not re-implement the runtime fallback.
- **AIRouter delegation:** `activeConnector()` consults the policy for `.text` (override seam preserved first); new public pure `routingDecision(for:bridgeReachable:)` is the single entry point for voice/vision consumers (session layer owns the live `bridgeReachable` signal; consumer rewiring is out of P8-T1 scope — AppState/UI not owned).
- **Error typing:** routing failures are typed NSErrors via the existing public `AIErrorTaxonomy.makeError` (domain `R0lling.AI`, router family 72xx: new local codes 7204 no-provider / 7205 policy-invariant). Promotion into `AIErrorTaxonomy.swift` belongs to P8-T4 (owns `Sources/R0lling/AI/**`; file not owned by P8-T1 — R12). Handoff note in code.
- **Behavior change (flagged for orchestrator):** text routing is now availability-driven (Hermes primary / Direct fallback). `AISettings.activeProvider` remains persisted for Settings-UI compatibility but no longer hard-selects the connector. No existing test pinned the old selection (verified by grep + green suite). P7-T1 (AppState) / P6-T2 (Settings) owners decide the toggle's UI fate.

## Gates
- **G1 Contract:** pass — this README opened IN_PROGRESS before any code edit (DEV-9 lesson applied).
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — RED-A: tests written FIRST against unchanged sources → exit 1 (compile-fail, `AIRoutingPolicy` absent). RED-B: stub phase (`decide()` always `.hermes`) → exit 1, **assertion-level** red: 14 executed / 34 failures on every non-hermes row. GREEN: full implementation (tests NOT touched) → exit 0, **14/14**. R11 budget: 0 product-side correction iterations (all reds were intentional TDD phases).
- **G3 Regression:** pass (`g3-regression.log`) — FULL `swift test --scratch-path .build-p8t1`: **770/770, 0 failures, exit 0** — RollingCaptureKitTests **296/296** + R0llingTests **474/474** (baseline 756 + 14 new AIRoutingPolicyTests; baseline pre-change run exit 0 confirmed arithmetically). 5/5 python guards each exit 0. Tree state includes parallel P7-T1 in-flight files (shared merge branch, R5 disjoint paths) — suite green as a whole.
- **G4 Independent Check:** pass (`g4-independent.log`) — production code executed OUTSIDE XCTest: (a) policy matrix 8/8 rows + 24-combination isolation sweep via probe compiled with the full CaptureKit sources; (b) live bridge reachability → production decisions (UP → `.bridgeVoice`/`.bridgeVision`; DOWN dead-port → `.error(.bridgeUnavailable)`); (c) **production ClaudeBridge WS turn flow** vs disposable bridge :18800 + dummy token (R14): connect → status connected → chat frame → thinking+reply frames (bridge log: Turn start/done, hermes=1ms) — the voice/vision routing path end-to-end; (d) curl battery /health 200, /activity 401/200, /transcribe 401/400; (e) production AIRouter delegation black-box (14/14: typed 7204 error no fake data, hermes primary, direct fallback, connector-reached proof via stub replies, voice/vision signal decisions). Manual hardware matrix **BLOCKED per DEV-3** (documented, never faked). Cleanup: PIDs killed, ports free, live :18790 untouched.
- **G5 Adversarial:** n/a per task prompt (PII redaction boundary = P8-T2).

## Commands Run
1. `swift test --scratch-path .build-p8t1` (baseline pre-change, background) → exit 0
2. `swift test --scratch-path .build-p8t1 --filter AIRoutingPolicyTests` (RED-A — tests first, sources unchanged) → exit 1 (compile-fail: API absent — expected red)
3. `swift test --scratch-path .build-p8t1 --filter AIRoutingPolicyTests` (RED-B — stub phase) → exit 1 (14 executed, 34 assertion failures)
4. `swift test --scratch-path .build-p8t1 --filter AIRoutingPolicyTests` (GREEN) → exit 0 (14/14)
5. `swift test --scratch-path .build-p8t1` (G3 FULL) → exit 0 (**770/770**: 296 CaptureKit + 474 R0lling)
6. `python3 verification/verify_all_subsystems.py` → exit 0
7. `python3 verification/verify_theme_apple_meta_compliance.py` → exit 0
8. `python3 verification/verify_assistant_chat_context.py` → exit 0
9. `python3 verification/verify_transcript_keyword_tagging.py` → exit 0
10. `python3 verification/verify_ui_source_contracts.py` → exit 0
11. `swiftc -strict-concurrency=complete $(find Sources/RollingCaptureKit -name '*.swift') docs/merge-evidence/P8-T1/p8t1_routing_probe.swift -o /tmp/p8t1-routing-probe` → exit 0
12. `swiftc -strict-concurrency=complete -I .build-p8t1/debug <R0lling AI sources + AIRouter.swift> docs/merge-evidence/P8-T1/p8t1_router_probe.swift -L .build-p8t1/debug -lRollingCaptureKit -o /tmp/p8t1-router-probe` → exit 0
13. `/tmp/p8t1-routing-probe matrix` → exit 0 (8/8 + sweep ALL PASS)
14. `/tmp/p8t1-router-probe` → exit 0 (14/14 ALL PASS)
15. G4: launched mock Hermes (:18798) + bridge (:18800, `VISION_BRIDGE_TOKEN=p8t1-dummy-token-not-real`, `--hermes-url http://127.0.0.1:18798 --tts-mode ios`) → /health 200 in 0.5s
16. G4a: curl battery (200/401/200/401/400) → see g4-independent.log
17. `/tmp/p8t1-routing-probe signal 18800` → exit 0 (UP → bridgeVoice/bridgeVision); `signal 18899` → exit 0 (DOWN → typed error)
18. `/tmp/p8t1-routing-probe turnflow 18800 p8t1-dummy-token-not-real` → exit 0 (PASS: connected+thinking+reply)
19. G4 cleanup: `kill 66002 66003`; `lsof -i :18798 -i :18800` → 0 lines; live :18790 (PID 935) still listening, never contacted

All swift/swiftc commands ran with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer` (DEV-1).

## Notes / Deviations
- **No MERGE_DEVIATIONS.md entry required** (file not owned by P8-T1 — R12): the activeProvider behavior change is plan-conform (plan §8 P8-T1 contract: routing κατά policy), flagged above for the orchestrator to record if desired.
- **Handoff items:** (1) P8-T4 — promote router codes 7204/7205 into `AIErrorTaxonomy.swift` (owns AI/**). (2) P7-T1/P6-T2 — decide the `activeProvider` toggle's UI fate under the unified policy (persisted, no longer hard-selects). (3) Session-layer consumers may adopt `AIRouter.routingDecision(for:bridgeReachable:)` as the single voice/vision entry point (wiring not owned by P8-T1).
- **G3 tree state:** includes parallel P7-T1 in-flight changes (shared branch); suite green as a whole — no conflict with owned paths.