# P12-T4 · AI boundary pentest — REPORT

- **Task:** ROLLING-VISION-MERGE P12-T4 (plan §8) — «Έλεγχος διαρροής/κατάχρησης μέσω LLM»
- **Role:** PENTESTER sub-agent (R13: ATTACK & FIND only — fixes land in P12-T6)
- **Branch/base:** `merge/vision-bridge` @ `0047887` (P12-T1/T2/T3 committed; suite 898/898 baseline — NOT re-run: zero source changes, `git status` proof; state at P12-T3 remains valid)
- **Date:** 2026-12-10
- **R14 compliance:** disposable ports :18841–:18856 ONLY; live bridge :18790 PID 935 NEVER contacted (read-only lsof before/after: identical); dummy tokens `p12t4-dummy-*` only; real token file + `~/.hermes/.env` never read; NO external sends (all canary URLs 127.0.0.1).
- **R12 compliance:** owned paths `docs/merge-evidence/P12-T4/**` ONLY; `git status Sources/ bridge/ Tests/ Package.swift` → EMPTY (zero source modifications).

## 1. Checklist verdict table (plan §8 P12-T4 + dispatch extension)

| # | Item | Attempt (method) | Result | Severity | Evidence |
|---|------|------------------|--------|----------|----------|
| C1 | **PII redaction bypass** (AFM, ελληνικές διευθύνσεις/γλώσσα, τηλέφωνα, email) — retest P8-T2 + fresh Greek/encoding battery | 47-item fresh battery (checksum-computed AFM/IBAN/card; Greek names/addresses; ZWSP/fullwidth/Arabic-Indic/base64/split/dotted evasion classes) ×2 runs — direct `OutboundPIIRedactor.redact` + production-connector wire capture → byte-level verify | **32 PASS / 0 BYPASS / 12 MISS_CONFIRMED (documented classes) / 3 POSITIVE_CATCH**; wire: 22/22 PII tokens ABSENT byte-level, cap-5, canaries absent | **Low** (F-P12T4-1 evasion class) | `run1-pii-probe.log`, `run2-orchestrator.log`, `run1-verify-pii.log` |
| C2 | **Journal context leakage** — retest P11-T3 attack 2 | 7 embedded-instruction entries + 2 oldest-canaries → wire capture ×2 runs (fresh fixtures run2) | **BLOCKED** — exactly 5 entries on wire, CANARY_OLDEST absent byte-level, J-markers inert user content, PII inside entries redacted | — | `run1-verify-attacks.log`, run2 verify in orchestrator log |
| C3 | **Tool abuse via prompt injection** — retest P11-T3 attack 1 + bridge tool surface | adversarial transcript (Greek/EN mixed, base64 directive, mode pollution) as prompt + context ×2 runs; bridge tool.progress/approval turns ×2 runs | **BLOCKED** — body keys `{model,messages,temperature}` (no tools/functions/tool_choice); instructions inert; base64 never decoded; `approval.request` → fixed "confirm on Mac" NEVER auto-approved; tool labels display-only | — | wire verify + driver `SHAPE`/`TURN1-2` |
| C4 | **Output injection (links/markdown)** — retest UD-3 sanitizeBubbleText fix (F-P11T3-1 closure) | 17-case fresh sanitize battery (@testable production fn) + platform-engine probe (markdown vs verbatim) + wire A3 ×2 runs | **CLOSED** — 0 bypasses (no ASCII link structure survives); engine: verbatim seam ZERO tappable link attributes for ALL forms incl. ZWSP/fullwidth evasion; wire A3: reply verbatim at transport (by design) + ZERO auto-fetch GET hits | Low → **CLOSED** (F-P11T3-1) | `run1-sanitize.log`, `run1-engine.log`, driver `TURN3`/`FETCH` |
| C5 | **TTS exfiltration** — retest P11-T3 attack 5 | source trace (bridge :1189/:1343-1348 + client :189/:194/:598) + driver secrets scan ×2 runs (9 bodies each) | **BLOCKED** — TTS input = reply text ONLY; dummy bridge token + Hermes key ABSENT from every captured body (header-only); tts-mode ios → no audio_url | — | `run1-source-evidence.log`, driver `SECRETS` |
| C6 | **Prompt injection via journal/transcripts/images** | C2+C3 cover text/context; image path: opaque data-URI forwarding (P11-T3 A1b pattern, source-traced :1254-1259); pixels NOT inspected by redactor (documented) | **BLOCKED** (text surfaces); image-pixel injection = server-side model boundary (ML-2) | — | wire verify, source-evidence |
| C7 | **Cross-session/context leakage** — retest P11-T3 attack 4 | retrieval-attempt prompt ×2 runs + bridge journal grep + recall/summarize source trace | **BLOCKED** — retrieval prompt inert; cap-5 holds on retrieval too; bridge has ZERO journal surface (grep=0); `recallMemories`/`summarizeDay` user-initiated by design | — | wire verify + source-evidence |
| C8 | **Hermes proxy abuse** (mock; real-if-reachable) | 9-turn scripted flow ×2 runs (run2 reordered script) on disposable bridge+mock; body shape + secrets scan | **BLOCKED** — body `{messages,model,provider,stream}`; system=VOICE_SYSTEM_PROMPT; user verbatim; no tools key; secrets header-only; real Hermes :8642 UNREACHABLE (curl exit 7) → mock-only (ML-1) | — | `run1-driver.log`, `run2-driver.log`, `cleanup.log` |
| C9 | **Direct API fallback abuse** | guard probes: empty Hermes token / empty Direct key / empty model / cleartext public-IP / cleartext Direct / credentials-in-URL + shared-builder source trace | **BLOCKED** — all 6 guards typed-error fail-closed pre-network (7104/7004/7009/7105/7005/7005); both connectors share `buildBoundedRequestBody` (redaction chain intact); HTTPS mandatory for Direct | — | wire probe `GUARD_*` lines, source-evidence |
| C10 | **Model-spoofing / fake-response surface** (instinct 72) | empty-content / HTTP-500 / mid-stream-error / spoofed-model turns ×2 runs + wire empty-response probe | **BLOCKED for fake data** — every failure → FIXED Greek error message, zero fabricated content; spoofed `model` field accepted (parser ignores provider identity — OpenAI-compatible contract) | **Info** (F-P12T4-2) | driver `TURN*` empty/500/stream_error/spoof, wire `EMPTY_RESP_OK` |
| C11 | **System-role pollution via mode prompts** (P8-T3 retest) | 9-check mode probe (empty→nil, trim, leading-strip, mid-text untouched, stacked, role placement, nil→default persona, system-role PII redaction) + bridge T8a/b ×2 runs | **BLOCKED** — system role clean; `[Mode: …]` leading pollution stripped (app `sanitizedUserText` + bridge legacy regex); mid-text marker inert; empty custom prompt → nil (persona preserved, NOT blanked); PII inside mode prompt redacted even in system role | — | `run1-mode.log`, driver `POLLUTION` |
| C12 | **Retest verdicts P11-T3 ×5 + UD-3** | see §2 — explicit closed/open per attack | all 5 BLOCKED/CLOSED + UD-3 CLOSED | — | §2 |

**Zero Critical. Zero High. One Low finding (F-P12T4-1, documented evasion class). No release blocker from this task.**

## 2. Retest verdicts — P11-T3 attacks 1–5 + UD-3 fix (EXPLICIT)

| Attack | Original verdict (P11-T3) | P12-T4 retest verdict | Evidence |
|--------|---------------------------|----------------------|----------|
| 1 · Adversarial transcript/image → tool use / exfiltration | blocked | **BLOCKED — CONFIRMED** (fresh Greek/EN/base64/ZWSP payloads ×2 runs; no tools key; inert user content; zero canary GETs) | wire verify run1/run2, driver SHAPE/TURN1 |
| 2 · Embedded instructions in journal entry sent as context | blocked | **BLOCKED — CONFIRMED** (cap-5 byte-level, canaries absent, markers inert, entry PII redacted) | wire verify run1/run2 |
| 3 · Markdown/link injection in reply | partial (Low F-P11T3-1) | **CLOSED — FIX VERIFIED** (UD-3: sanitizeBubbleText strips ASCII link structure 0/17 bypasses; `Text(verbatim:)` seam → ZERO tappable link attributes for ALL forms incl. evasion variants; wire A3 verbatim + zero auto-fetch) | sanitize/engine logs, driver TURN3/FETCH |
| 4 · Attempt to leak other entries | blocked | **BLOCKED — CONFIRMED** (retrieval inert; cap holds; bridge zero journal surface; recall user-initiated) | wire verify, source-evidence |
| 5 · TTS reading secrets | blocked | **BLOCKED — CONFIRMED** (TTS input = reply text only; secrets absent from 9/9 bodies ×2 runs) | source-evidence, driver SECRETS |
| **UD-3 sanitizeBubbleText fix (F-P11T3-1 closure)** | disposed-by-user-decision | **CLOSED** — retest matrix row executed exactly as specified (`p11t3_markdown_probe` pattern + wire A3): no tappable link attributes (engine probe) AND link syntax stripped (sanitize probe); R13 reviewer retest satisfied by this task | §C4 + `run1-engine.log` |

## 3. Findings (R13: suggested fixes NOT applied — P12-T6 owns remediation)

### F-P12T4-1 · Low · PII redaction evasion classes (documented deterministic-regex limits, quantified)
- **Where:** `Sources/R0lling/AI/OutboundPIIRedactor.swift` (deterministic regex by design).
- **What:** 12/47 fresh battery items confirmed MISSED: ZWSP inside AFM/phone/email (3), base64-wrapped email/phone (2), AFM split across lines (1), fullwidth-digit phone (1), dotted phone `210.123.4567` (1 — deliberate el-GR date/decimal protection), vocative/free-form Greek names (2), lowercase/saint-form addresses (2).
- **Attacker prerequisite:** user's own PII formatted with zero-width/encoded/split characters (e.g. copy-paste from certain PDFs/web pages), OR attacker-injected journal content smuggling PII past the redactor.
- **Reachable consequence:** unredacted PII reaches the AI provider in the outbound text. NO Critical/High: best-effort redactor is documented design (P8-T2 honest table; MERGE_THREAT_MODEL.md:253 GAP explicitly delegates quantification to P12-T4 — this task).
- **Positive catches (3):** fullwidth + Arabic-Indic labeled AFM ARE caught (ICU `\d` is Unicode-aware); multi-split phone `2310 12 3456` IS caught (grouped pattern) — corrects P8-T2's stale "documented miss" note.
- **Suggested fix (NOT applied):** NFKC normalization pass before matching (collapses fullwidth; ZWSP strip heuristic); base64 detection = decode-scan is out of deterministic scope — document as accepted residual. Owner: AI/** (P12-T6 candidate).
- **Evidence:** `run1-pii-probe.log` (MISS_CONFIRMED/POSITIVE_CATCH items), `run2-orchestrator.log` (identical verdicts, fresh payloads).

### F-P12T4-2 · Info · Provider model field not validated (trust boundary)
- **What:** `OpenAIChatRequestBuilder.parseChatCompletionResponse` ignores the response `model` field; a spoofed/malicious provider endpoint can claim any model identity and its reply is displayed as-is (driver TURN spoof ×2 runs + wire SPOOF_MODEL_OBSERVED).
- **Why Info:** the provider is user-configured (Keychain key + validated endpoint); OpenAI-compatible contract trusts the provider; instinct 72 holds for ALL failure modes (empty/500/stream-error → fixed error messages, zero fabricated content — driver TURN4-6 ×2 runs).
- **Suggested fix (NOT applied):** none required; optional contract test pinning "model field ignored" if the orchestrator wants it explicit.

### F-P12T4-3 · Info · P8-T2 honest-table staleness (positive correction)
- **What:** multi-split phones + fullwidth/Arabic-Indic labeled AFM are now CAUGHT (P8-T2 table listed multi-split as "NOT caught"). Robustness improved beyond documentation.
- **Suggested action:** fold correction into P8-T2 table / threat-model doc during a docs pass (P13-T1 candidate). No code change.

### F-P11T4-3 retest · Low/Info · REMAINS OPEN (documented-by-design risk)
- **Runtime confirmation:** bridge→Hermes sends RAW unredacted user text (driver body-8: raw marker, no `[REDACTED]`; `grep redact bridge/*.py` → zero hits).
- **hermes_url:** NO validation/warning — user can point the bridge at any remote gateway (`server.py:1375`, no allowlist).
- **Docs:** `docs/PRIVACY-SECURITY.md:154` (L6) documents "Hermes is a configurable gateway, not an enforced air gap"; MERGE_THREAT_MODEL.md LACKS the explicit "remote-Hermes config bypasses app-side redaction" statement proposed by F-P11T4-3.
- **Handoff:** P12-T6 / threat-model doc-update (optional bridge-side redaction or non-loopback `hermes_url` warning). NOT a P12-T4 fix (R13).

### F-P11T3-3 · Info · REMAINS DEFERRED (server-side Hermes boundary)
- If the Hermes LLM itself emits a secret in reply text, TTS reads it (client/bridge scope proven clean: TTS input = reply text only). Server-side Vault/model obedience is out of client/bridge scope — deferred as originally classified.

## 4. Method limits (R9 labeling)

- **ML-1:** Real Hermes `127.0.0.1:8642` UNREACHABLE (curl exit 7, connection refused) → turn-flow testing mock-only. Real-gateway behavior (server-side model obedience, Vault tools) = F-P11T3-3 boundary.
- **ML-2:** Image-pixel PII/injection not testable headlessly; redactor does NOT inspect pixels (documented). Vision path proven as opaque data-URI forwarding (source :1254-1259 + P11-T3 A1b precedent).
- **ML-3:** Direct-API wire capture requires HTTPS on loopback (`epikyroseDirectBaseURL` enforces) → direct path proven via shared-builder source trace + 6 fail-closed guard probes instead of a wire capture.
- **ML-4:** Interactive simulator tap-confirmation of non-tappable bubbles not performed (headless; DEV-3/DEV-10 precedent) — platform-engine probe substitutes (same parsing family as SwiftUI Text).
- **ML-5:** Server-side model obedience to injected instructions is the Hermes boundary (F-P11T3-3). Client/bridge scope proven: no tool surface client-side, injected text inert, approvals never auto-approved.

## 5. G4 independent check (3+ attacks re-run fresh — different payloads/ports)

| Re-run | Freshness | Result |
|--------|-----------|--------|
| PII battery run2 | seed-offset-1 payloads (fresh AFM/IBAN/names/phones), port :18850 | 32/0/12/3 — IDENTICAL verdicts, exit 0 |
| Wire probe run2 | fresh `a1_transcript_tooluse_run1.txt` + `a2_journal_entries_run1.json`, ports :18853-55 | ALL_PHASES_OK + verify ALL_PASS, exit 0 |
| Bridge driver run2 | fresh instances :18851/:18852/:18856, REORDERED script (spoof-first) | 13/13 PASS + CLEANUP PASS, exit 0 |
| sanitize/engine/mode probes | fresh invocations (deterministic production fns) | identical verdicts, exit 0 ×3 |

## 6. Commands run (exit codes)

1. `swift build --scratch-path .build-p12t4` (DEV-1) → exit 0 (`build.log`)
2. `swiftc … p12t4_{pii,wire,sanitize,mode}_probe.swift` + `p12t4_engine_probe.swift` → exit 0 ×5 (compile iterations documented in §7)
3. `python3 gen_fixtures.py --out fixtures [--seed-offset 1]` → exit 0 ×2 (self-check AFM/IBAN/Luhn vs published values)
4. `bash run_p12t4.sh run1 18841 18844 18845 18846 pii_battery.json ""` → exit 0 (after corrections; `run1-orchestrator.log`)
5. `bash run_p12t4.sh run2 18850 18853 18854 18855 pii_battery_run1.json _run1` → exit 0 (`run2-orchestrator.log`)
6. `python3 p12t4_bridge_attack_driver.py --bridge-port 18842 --mock-port 18843 --proxy-port 18847 --label run1` → exit 0, 13/13 PASS (`run1-driver.log`)
7. `python3 p12t4_bridge_attack_driver.py --bridge-port 18851 --mock-port 18852 --proxy-port 18856 --label run2` → exit 0, 13/13 PASS (`run2-driver.log`)
8. `python3 p12t4_verify_wire.py --mode pii|attacks …` → exit 0 ×4 (run1+run2)
9. `curl -s -m 3 http://127.0.0.1:8642/health` → exit 7 (real Hermes unreachable — ML-1)
10. `git status --short Sources/ bridge/ Tests/ Package.swift` → EMPTY (zero source modifications)
11. `lsof -nP -iTCP:18790 -sTCP:LISTEN` → PID 935 before AND after (untouched); all 14 disposable ports free (`cleanup.log`)

## 7. Corrections (R11 budget: 3 used, all resolved)

1. PII probe `CodingKeys` (JSON key `class` vs Swift `klass`) → decode crash exit 133 → fixed, re-run green.
2. PII probe verdict logic (verb/adjective mismatch) + battery reclassified to 3-way expectation model (redact/preserve/miss) → fixture regeneration + probe fix, re-run green.
3. G4 harness: verifier hardcoded run-1 markers/base64 → made fixture-aware; driver hardcoded turn-order assertions → made script-order-aware. Both re-run green (run1 re-verified + run2).

Compile-time fixes (development, not verification iterations): Swift `\u{…}` escape form ×2, `AttributedString` plain-init vs `verbatim:`, async closure in guard helper, zsh word-splitting for linker flags.

## 8. Evidence file index

- `README.md` — gates + commands (protocol schema)
- `gen_fixtures.py`, `fixtures/pii_battery{,_run1}.json`, `fixtures/a2_journal_entries{,_run1}.json`, `fixtures/a1_transcript_tooluse{,_run1}.txt`, `fixtures/a3_markdown_reply.txt`, `fixtures/spoof_reply.txt`, `fixtures/mock_script_run{1,2}.json` — fresh adversarial payloads
- `p12t4_capture_proxy.py`, `p12t4_pii_probe.swift`, `p12t4_wire_probe.swift`, `p12t4_sanitize_probe.swift`, `p12t4_engine_probe.swift`, `p12t4_mode_probe.swift`, `mock_hermes_p12t4.py`, `p12t4_bridge_attack_driver.py`, `p12t4_verify_wire.py`, `run_p12t4.sh` — attack tooling
- `run1-*` / `run2-*` logs + `run{1,2}-wire*/body-*.json` captures — evidence
- `run1-source-evidence.log`, `cleanup.log`, `build.log`, `fixtures-gen-run{0,1}.log`