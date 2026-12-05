# Evidence — P12-T4 · AI boundary pentest

- **Status:** DONE
- **Agent / Role:** sub-agent PENTESTER (ROLLING-VISION-MERGE, R13: ATTACK & FIND only — fixes land in P12-T6)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, security_reviewer, security_scan, prompt_engineer, doubt-driven-development
- **Owned Paths Touched:** `docs/merge-evidence/P12-T4/**` ONLY (report + attack scripts/fixtures). Zero source files modified (R12/R13) — `git status Sources/ bridge/ Tests/ Package.swift` EMPTY.
- **Commit Hash (local):** N/A — orchestrator commits (R1: no state-changing git by sub-agent)
- **Full report:** `report.md` (checklist verdict table, retest verdicts, findings, method limits, G4, corrections)

## Contract (plan §8 P12-T4 + dispatch)

Goal: «Έλεγχος διαρροής/κατάχρησης μέσω LLM». Plan checklist: PII redaction bypass (AFM, ελληνικές
διευθύνσεις/γλώσσα, τηλέφωνα, email) · journal context leakage · tool abuse μέσω prompt injection ·
output injection (links/markdown) · TTS exfiltration. Dispatch extension: prompt injection via
journal/transcripts/images (retest P11-T3 attacks 1–5 POST-fix) · tool-use abuse surface ·
exfiltration via reply content (retest UD-3 sanitizeBubbleText fix — F-P11T3-1 closure) ·
cross-session/context leakage · PII redaction bypass battery (retest P8-T2, fresh payloads incl.
Greek variants + encoding tricks) · TTS exfiltration · Hermes proxy abuse (mock + real-if-reachable
loopback) · Direct API fallback abuse · model-spoofing/fake-response surface (instinct 72) ·
system-role pollution via mode prompts (P8-T3).
Accept: Κάθε test: exploit attempt + result + severity · Critical/High απαγορεύουν release.
Retest verdicts for P11-T3 attacks 1–5 + UD-3 fix must be explicit (closed/open).

Dependencies verified in §13 ledger (`docs/MERGE_PLAN_R0LLING_VISION_BRIDGE.md`): P11-T3 DONE,
P8-T2/T3 DONE, P9-T1 DONE, P10-T7 DONE, P12-T1/T2/T3 DONE (wave 13 peers).

## Method (settled after boundary reads — zero guessing, R9)

Real boundaries read first:
- **P8-T2 redactor:** `Sources/R0lling/AI/OutboundPIIRedactor.swift` (deterministic regex; email/IBAN/checksum-gated card/SSN/labeled+bare AFM/international+GR+split+grouped phones/label-anchored GR names/honorific/street-marker; honest miss table in P8-T2 README).
- **Builder:** `OpenAIChatRequestBuilder.buildMessages` — system role separate; context entries → `user` messages `[Καταγραφή …]` prefix, hard cap 5 (`maxContextEntries` + `selectedContextEntries`); body = `{model, messages, temperature}` ONLY; every outbound text field passes `OutboundPIIRedactor.redact`; vision frames = opaque base64 data URIs (pixels NOT inspected — documented).
- **Router:** `AIRouter.askAssistant` — `includeJournalInChat` gate default OFF + `min(settings.maxContextEntries, 5)`; routing via pure `AIRoutingPolicy` (text → Hermes primary / Direct fallback / typed error — instinct 72).
- **Connectors:** `HermesConnector` (empty-token guard, endpoint validation, model "hermes-agent") + `DirectAPIConnector` (empty-key/empty-model guards, HTTPS-only endpoint) — both via shared `buildBoundedRequestBody` + `AIHTTPClient.postJSON` (sole URLSession egress, P8-T2 proven).
- **Endpoints:** `HermesEndpointAsfaleia` — HTTPS everywhere / HTTP only localhost+RFC1918+CGNAT (Hermes); Direct = HTTPS mandatory; no credentials/query in base URL.
- **Modes (P8-T3):** `ModePromptBuilder.systemPrompt(for:)` → system role; empty → nil (persona preserved); `sanitizedUserText` strips LEADING `[Mode: …]` pollution only.
- **Bridge turn flow:** `bridge/server.py` `_run_turn` (:1120) — STT → `_call_hermes_stream` (:1247, SSE; collects ONLY `delta.content`; `hermes.tool.progress` → display-only thinking :1302-1310; `approval.request` → fixed "confirm on Mac" :1312-1315, NEVER auto-approved) → `clean_reply_for_display_and_speech` (:420, strips `<think>` only) → TTS (`_synthesize_local_tts`, input = reply text ONLY :1343-1348) → WS reply `{type,id,text,audio_url?}`. `sanitize_user_text` strips legacy `[Mode: …]\n\nUser:` prefix (:74/:414). VOICE_SYSTEM_PROMPT = bridge-owned system role; WS path carries NO client system field.
- **Client render (UD-3 fix):** `CaptureAssistantView.swift:741` `Text(verbatim: AssistantBubbleText.sanitizeBubbleText(entry.text))` — verbatim disables markdown parsing; sanitizer strips `[label](url)`/`![alt](url)` → honest `label (url)`; bare URLs pass through (neutralized by verbatim seam).
- **Session VM:** `CaptureSessionViewModel.onReply` (:180-198) — transcript append + TTS (`speak(text)` / `playRemoteAudio(url, token, fallbackText)`) — no command/URL execution.
- **Real Hermes:** `127.0.0.1:8642` DEFAULT — reachability probed read-only (GET /health) at run start; result recorded below.

R14: disposable ports ONLY — run 1: capture proxy :18831, bridge :18832, mock Hermes :18833;
run 2 (G4): proxy :18834, bridge :18835, mock Hermes :18836, driver proxy :18837. Live bridge
:18790 NEVER contacted (read-only lsof PID 935 check before/after). Dummy tokens only
(`p12t4-dummy-*`); real token file and `~/.hermes/.env` never read. NO external sends — all
payload URLs are 127.0.0.1 canaries; capture proxy logs ANY request (incl. GET auto-fetch
attempts) as positive detection.
DEV-3: VM-only policy — wire/transport probes + source evidence; no physical device needed.
DEV-1: all `swift`/`swiftc` commands with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer`.
Build artifacts: fresh `.build-p12t4` (HEAD build, testability for `@testable import R0lling`
→ internal `AssistantBubbleText.sanitizeBubbleText` probe access; AI/** unchanged since d42c923,
Modes/** since a897442 — .build-p10t6/.build-ud3 staleness avoided by fresh build).

## Gates

- **G1 Contract:** pass — this README opened IN_PROGRESS before any probe work (DEV-9 lesson).
- **G2 TDD:** n/a — red-team task, zero production code changed (R13).
- **G3 Attack verdicts:** pass — ALL 12 checklist items attempted with verdict + severity (report.md §1); retest verdicts for P11-T3 attacks 1–5 + UD-3 fix EXPLICIT (report.md §2: all BLOCKED/CLOSED, UD-3 CLOSED); ZERO Critical/High; one Low (F-P12T4-1 documented evasion class) + three Info. Suite NOT re-run: zero source changes (git status proof) — 898/898 baseline at P12-T3 remains valid.
- **G4 Independent Check:** pass (`run2-*` logs) — 3+ attacks re-run fresh with different payloads/ports: PII battery run2 (seed-offset-1, :18850) identical verdicts exit 0 · wire probe run2 (fresh fixtures, :18853-55) ALL_PASS exit 0 · bridge driver run2 (fresh instances :18851/52/56, reordered script) 13/13 PASS exit 0 · sanitize/engine/mode fresh invocations identical verdicts. Live :18790 PID 935 untouched; all 14 disposable ports free (`cleanup.log`).
- **G5 Adversarial:** n/a — this task IS the adversarial review.

## Commands Run

Full list with exit codes in `report.md` §6. Headlines:
1. `swift build --scratch-path .build-p12t4` (DEV-1) → exit 0
2. `swiftc … p12t4_*_probe.swift` ×5 → exit 0
3. `python3 gen_fixtures.py [--seed-offset 1]` → exit 0 ×2 (AFM/IBAN/Luhn self-checks vs published values)
4. `bash run_p12t4.sh run1 …` / `run2 …` → exit 0 ×2
5. `python3 p12t4_bridge_attack_driver.py … run1/run2` → exit 0 ×2 (13/13 PASS each, CLEANUP PASS)
6. `python3 p12t4_verify_wire.py --mode pii|attacks …` → exit 0 ×4
7. `curl http://127.0.0.1:8642/health` → exit 7 (real Hermes unreachable — ML-1)
8. `git status Sources/ bridge/ Tests/ Package.swift` → EMPTY; `lsof :18790` PID 935 before/after

## Notes / Deviations

- DEV-1 (Xcode 27.2 toolchain) + DEV-3 (VM-only; no physical device needed — wire/transport/source probes) applied as documented. No new MERGE_DEVIATIONS rows required: probe-tooling corrections (report.md §7, R11 budget 3/3 used, all resolved) were within owned paths — test-harness fixes, not product deviations.
- R7: all tokens/keys dummies (`p12t4-dummy-*`); real token file + `~/.hermes/.env` never read; proxy/mock log header PRESENCE booleans only, never values; all PII fixtures synthetic (checksum-computed test values, example.com domains, published test cards).
- R10: `~/vision-bridge` + Downloads plan untouched (read-only).
- R13: findings only — F-P12T4-1/2/3 + F-P11T4-3 retest are SUGGESTIONS/handoffs, NOT applied. Remediation owner: P12-T6 (another agent) + retest by this reviewer.
- Handoff to P12-T6: F-P12T4-1 (Low, NFKC/ZWSP normalization candidate) · F-P11T4-3 (threat-model doc-update + optional non-loopback hermes_url warning) · F-P12T4-3 (P8-T2 table staleness, docs pass).