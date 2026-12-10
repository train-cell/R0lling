# Evidence — P8-T2 · Context & PII

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, prompt_engineer, eval_harness, security_reviewer]
- **Owned Paths Touched:**
  - `Sources/R0lling/AI/OutboundPIIRedactor.swift` (MODIFIED, 105 → 160: +63/−8 — extended redaction coverage per contract)
  - `Sources/R0lling/AI/OpenAIChatRequestBuilder.swift` **UNCHANGED** — every outbound text field already passes `OutboundPIIRedactor.redact` at HEAD and the 5-entry cap is enforced (`maxContextEntries` + `selectedContextEntries`); contract pinned by the new tests instead of re-implemented (R12: surgical).
  - `Tests/R0llingTests/PIIRedactionBypassTests.swift` (NEW, 427 — 17 tests: context-off/cap pins + redaction battery + capture-transcript outbound proof)
  - `docs/merge-evidence/P8-T2/**` (this folder, G1-first: README.md, g2-tdd.log, g3-regression.log, g4-independent.log, p8t2_logging_proxy.py, p8t2_payload_probe.swift, p8t2_verify_capture.py, g4-captured-hermes-payload.json)
  - Nothing else touched — `git status`/`git diff --stat` scoped to owned paths proves it. Foreign in-flight files at run time (P8-T3 Modes/**, later P7-T2 `RollingClipsLiveFeedTests.swift`) left untouched (R5/R12).
- **Commit Hash (local):** N/A — orchestrator commits (R1). Suggested: `git add Sources/R0lling/AI/OutboundPIIRedactor.swift Tests/R0llingTests/PIIRedactionBypassTests.swift docs/merge-evidence/P8-T2`

## Contract (G1)

Master plan §8 P8-T2: «Ελεγχόμενο context και φραγή διαρροής δεδομένων».
Contract: **Journal context OFF by default, max 5 entries · PII redaction σε κάθε outbound text (και capture transcripts)**.
Depends: P8-T1 (DONE — `1e8ff0d`). DO NOT touch: AIRouter.swift/AIRoutingPolicy, Modes/** + UI/Capture/**, AppState.swift, ledger.

## Design (settled after R9 reads — zero guessing)

### Egress audit (what text reaches Hermes/Direct)

- **R0lling target:** the ONLY URLSession egress is `AIHTTPClient.postJSON`, called exclusively by `HermesConnector.generateReply` and `DirectAPIConnector.generateReply`; both build their body via `OpenAIChatRequestBuilder.buildBoundedRequestBody` → every app-originated outbound text field passes `OutboundPIIRedactor.redact` (systemPrompt, memoryHeader, memory, entry.formattedTime/content/locationName, prompt — text and vision parts). `DailyPodcastGenerator` is local TTS (no network). **No in-target bypass exists.**
- **Bridge WS path (READ-ONLY boundary, handoff item):** `CaptureSessionViewModel.handleUserSpeech/snapHighResAndAsk` → `VisionBridgeClient.sendMessage/uploadImage/chatREST` → bridge → Hermes carries user-typed/snap text WITHOUT the app builder (Transport layer, P8-T1 committed — not owned here). Voice audio goes app→bridge STT server-side; transcripts return to the app for display. Capture transcripts reach outbound AI text via the journal (`CaptureJournalPayload.text` → `JournalEntry.content`, EntrySource `.glasses/.voice/.ai`) and via prompts quoting them — both redacted at the builder (pinned by `testCaptureTranscriptsAreRedactedOnOutboundPath` + G4 wire proof). WS-frame redaction is flagged for the Transport owner, not silently claimed.

### Journal context OFF-by-default design decision

- **Enforcement already in the chain (verified, not guessed):** `AISettings.includeJournalInChat` defaults to `false` (`Core/Models.swift:210`); `AIRouter.askAssistant` gates context on it (`AIRouter.swift:195-197`, pinned by `verification/ai_privacy_flow_probe.swift` line 105); `AIRequestPayload.contextEntries` defaults to `[]`. Cap: `OpenAIChatRequestBuilder.maxContextEntries = 5` + `selectedContextEntries` hard-bounds any limit; router clamps `min(settings.maxContextEntries, 5)`.
- **Why no new builder-level flag:** the existing suite (`OpenAIChatRequestBuilderTests.swift` — NOT owned, R12) pins payload-driven emission (`testContextUsesNewestFiveEntriesInChronologicalOrder`, `testBoundedBodyRejectsLargeJournalContextBeforeBuildingMessages`, `testNoteLocationRequiresSeparateContextOptIn`); a builder default-OFF flag would break 3 pinned tests this task may not edit, failing G3. The guard `verify_assistant_chat_context.py` additionally pins the exact AIRouter source line. Default-OFF is therefore pinned **end-to-end** in the new test file at the boundaries this task owns: default payload → builder emits zero journal messages; router with default settings → captured payload carries no entries and the serialized body has no journal content; enabled → hard cap 5 in the serialized body.
- **Explicit enable path (documented):** user sets `includeJournalInChat=true` → router passes newest ≤5 entries → builder emits them redacted. `summarizeDay`/`recallMemories` carry journal content by design (explicit user-initiated journal operations — the entries ARE the subject, not passive context); they remain redacted.

### Redaction changes (GREEN phase — each driven by a RED assertion, R3/R9)

1. **Bare AFM (unlabeled 9-digit):** redacted only when it passes the official check digit (`sum = d1·256+…+d8·2; (sum mod 11) mod 10 = d9` — algorithm verified against published AADE sources; public example 090000045 checks out). Catches real AFMs; checksum-invalid 9-digit reference numbers survive.
2. **E.164 country-code fix:** `+`/`00` prefixes now require `[1-9]\d{0,2}` — country codes never start with 0. Fixes a real leak path where an invalid IBAN's digit run ("… 0000 0001 2345 …") was misread as a 00-prefixed call and partially redacted (RED-proven).
3. **Card run-start guard:** `(?<!\d[ -])` — a card match must start at the beginning of its digit run, so checksum-invalid IBAN/account bodies are never partially eaten.
4. **GR split-phone:** area-code+subscriber splits (`210 1234567`, `2310 123456`, `28210 45678`) with second-digit restriction keeping year-like runs (2026…) out.
5. **Dotted-separator exclusion from grouped phone:** in el-GR locale dots separate thousands/decimal dates — `12.03.2026` and `12.345.678` were being REDACTED as phones (RED-proven non-PII corruption); grouped phone now uses space/dash only.
6. **Sentence-final email:** lookahead no longer rejects a trailing `.` — «…@example.co.uk.» at end of sentence was missed (RED-proven).
7. **Best-effort Greek names/addresses (new, conservative):** label-anchored (`Όνομα:/Ονομα:/Επώνυμο:` + value, case-insensitive), honorific-anchored (`κύριος/κυρία/κύριο/κ.` + capitalized Greek name, case-SENSITIVE — capitalization is the proper-noun signal), street-marker-anchored (`Οδός/Λεωφόρος/Πλατεία/Οδ.` + name [+ number], case-sensitive). `replacingMatches` gained a `caseInsensitive` parameter (default true — existing behavior untouched).

### Honest redaction table (caught vs best-effort-missed — no overclaiming)

| Category | Fixture class | Result | Mechanism / note |
|---|---|---|---|
| Email | simple, UPPERCASE, `+tag`, multi-dot TLD, sentence-final `.` | **CAUGHT** | pattern + fix 6 |
| Email-lookalike no TLD | `delivery@example` | preserved | by design (not an email) |
| IBAN | GR spaced/dashed/unspaced, GB spaced (checksum-valid) | **CAUGHT** | checksum gate |
| IBAN invalid checksum | `…679`, `GB83 WEST …` | preserved byte-identical | no over-redaction; fixes 2/3 stop partial card-eating |
| Card | spaced, dashed, unspaced, Amex 15-digit (Luhn-valid) | **CAUGHT** | Luhn gate + fix 3 |
| Card invalid Luhn | `4111 1111 1111 1112` | preserved byte-identical | existing pin kept |
| AFM labeled | `ΑΦΜ: …`, `AFM …`, `tax ID: …` | **CAUGHT** | existing pattern |
| AFM bare, checksum-valid | `090000045`, `999999993` | **CAUGHT** (new) | fix 1 |
| AFM bare, checksum-invalid | `123456789` | preserved byte-identical | 1/10 of random 9-digit runs pass the check digit — documented residual over-redaction risk for unlabeled numbers |
| Phone GR bare | `6912345678`, `2101234567` | **CAUGHT** | existing |
| Phone GR grouped | `210 123 4567` | **CAUGHT** | existing (space/dash) |
| Phone GR split | `210 1234567`, `2310 123456` | **CAUGHT** (new) | fix 4; multi-separator splits (`2310 12 3456`) NOT caught — documented miss |
| Phone intl | `+1/+44/+30`, `0049`, unspaced `+306912345678` | **CAUGHT** | existing + fix 2 |
| Dotted phones `210.123.4567` | — | **NOT caught** | deliberate (fix 5): dots are el-GR thousands/decimal separators; catching them would corrupt `12.345.678`-style numbers |
| Greek name labeled | `Όνομα: Μαρία Παπαδοπούλου` | **CAUGHT** (new, best-effort) | label-anchored |
| Greek name honorific | `κύριος/κυρία + capitalized name` | **CAUGHT** (new, best-effort) | case-sensitive proper-noun heuristic; vocatives (`Κύριε Παπαδόπουλε`) NOT caught |
| Greek name free-form | `Η Μαρία Παπαδοπούλου ήρθε…` | **NOT caught** | deterministic regex cannot distinguish Greek proper nouns; `LocalEntityRecognizer` is a clip tagger, not PII NER — pinned as documented miss |
| Greek address street-marker | `Οδός Παπανδρέου 25`, `Λεωφόρος Βασιλίσσης Όλγας 48`, `Πλατεία Κολωνακίου` | **CAUGHT** (new, best-effort) | marker-anchored |
| Greek address unmarked/lowercase | `στην οδό Κολωνακίου 25` | **NOT caught** | pinned as documented miss |
| Non-PII corpus | Greek prose, ISO dates, dotted dates/numbers, decimals, times, short numbers | **preserved byte-identical** | fix 5 removed the dotted-date/number corruption (RED-proven) |
| Image pixels (vision frames) | base64 JPEG | **NOT inspected** | out of scope for a text redactor — documented limitation (pre-existing) |

## Gates
- **G1 Contract:** pass — this README opened IN_PROGRESS before any code edit (DEV-9 lesson applied).
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — RED: 17 tests written FIRST against unchanged sources → exit 1, **9 passed (contract pins already holding) / 8 failed with 17 assertion failures** (bare AFM ×2, sentence-final email ×1, invalid-IBAN partial redaction ×1, street addresses ×3, Greek names ×4, GR splits ×2, non-PII corruption ×2, capture-transcript leaks ×2). GREEN: redactor extended (tests NOT touched) → exit 0, **29/29** (17 new + 12 existing builder tests). R11 budget: 0 product-side correction iterations beyond the planned RED→GREEN (the one intermediate 16/17 was diagnosed from the exact failure — intl-phone `00` prefix — and fixed with the E.164 correction, fix 2).
- **G3 Regression:** pass (`g3-regression.log`) — FULL `swift test --scratch-path .build-p8t2`: **819/819, 0 failures, exit 0** — RollingCaptureKitTests **304/304** + R0llingTests **515/515**. Baseline arithmetic: 782 (P7-T1, briefing) + 20 (P8-T3 committed `a897442` DURING this run, self-verified 802/802) + 17 (P8-T2) = 819 ✓. Tree compiled at END state — isolated-copy pattern NOT needed (P8-T3 landed committed+green mid-run). **5/5 guards exit 0** (verify_all_subsystems, verify_theme_apple_meta_compliance, verify_assistant_chat_context, verify_transcript_keyword_tagging, verify_ui_source_contracts).
- **G4 Independent Check:** pass (`g4-independent.log`) — production `HermesConnector` (real builder + real AIHTTPClient/URLSession) → LOCAL loopback logging proxy **127.0.0.1:18803** (R14: never :18790/:18800; dummy token `p8t2-dummy-token-not-real`; **NO external sends ever**). Endpoint override is a supported config seam (connector init + `HermesEndpointAsfaleia` allowlists 127.0.0.1 cleartext) — the approved fallback substitution was NOT needed. Captured **640 exact wire bytes** (`g4-captured-hermes-payload.json`): all 9 synthetic PII tokens ABSENT byte-level, `[REDACTED]`/non-PII prose/`[Καταγραφή` context marker/model field PRESENT, valid JSON structure. Probe exit 0, verifier exit 0. Cleanup: proxy killed, :18803 free (lsof 0 lines), live :18790 confirmed listening but never contacted. Manual device flow **BLOCKED per DEV-3** (VM-only policy — documented, never faked).
- **G5 Adversarial:** n/a per task prompt.

## Commands Run
1. `swift build --scratch-path .build-p8t2` (baseline, pre-change) → exit 0
2. `swift test --scratch-path .build-p8t2 --filter PIIRedactionBypassTests` (RED — sources unchanged) → exit 1 (9 passed / 8 failed, 17 assertion failures)
3. `swift test --scratch-path .build-p8t2 --filter "PIIRedactionBypassTests|OpenAIChatRequestBuilderTests"` (GREEN) → exit 0 (29/29)
4. `swift test --scratch-path .build-p8t2` (G3 FULL) → exit 0 (**819/819**: 304 CaptureKit + 515 R0lling)
5. `python3 verification/verify_all_subsystems.py` → exit 0
6. `python3 verification/verify_theme_apple_meta_compliance.py` → exit 0
7. `python3 verification/verify_assistant_chat_context.py` → exit 0
8. `python3 verification/verify_transcript_keyword_tagging.py` → exit 0
9. `python3 verification/verify_ui_source_contracts.py` → exit 0
10. `swiftc -parse-as-library -I .build-p8t2/debug -L .build-p8t2/debug -lR0lling docs/merge-evidence/P8-T2/p8t2_payload_probe.swift -o /tmp/p8t2-payload-probe` → exit 0
11. G4: `python3 p8t2_logging_proxy.py g4-captured-hermes-payload.json` (background, :18803) → LISTENING
12. G4: `/tmp/p8t2-payload-probe` → exit 0 (PROBE_REPLY_OK — production connector parsed the proxy's valid response)
13. G4: `python3 p8t2_verify_capture.py g4-captured-hermes-payload.json` → exit 0 (PASS — no PII on the wire)
14. G4 cleanup: `kill <proxy PID>`; `lsof -i :18803` → 0 lines; `lsof -i :18790` → live bridge still listening, never contacted

All swift/swiftc commands ran with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer` (DEV-1).

## Notes / Deviations
- **No MERGE_DEVIATIONS.md entry required** (file not owned by P8-T2 — R12): no plan deviation occurred; the builder-level-flag design decision is contract-interpretation documented above (G1), and the G3 baseline delta is explained by P8-T3's mid-run commit (orchestrator-owned ledger).
- **Handoff items:** (1) Transport owner (P8-T1 lineage): decide whether bridge WS chat frames (`VisionBridgeClient.sendMessage/uploadImage/chatREST`) need app-side redaction — they bypass the builder by design; the bridge is the user's own home PC over HTTPS/allowlisted LAN, but the contract phrase «κάθε outbound text» may warrant a policy decision. (2) Orchestrator: P7-T2's untracked `RollingClipsLiveFeedTests.swift` appeared in the tree after this G3 run — unrelated to P8-T2, left untouched.
- **R7:** all fixtures synthetic (example.com domains, published test cards/IBANs, AADE public AFM example, 555-range phones, generic Greek names); proxy log records header presence only, never values; dummy token explicitly marked not-real.