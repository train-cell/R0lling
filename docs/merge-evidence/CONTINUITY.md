# MERGE CONTINUITY NOTE (orchestrator session state — compaction/OOM-safe)

Written 2026-12-09 by the orchestrator session. The §13 ledger in
`docs/MERGE_PLAN_R0LLING_VISION_BRIDGE.md` + `docs/merge-evidence/**` are the source of truth;
this note is the session-level snapshot so a compaction or an oMLX memory abort can never lose state.

## Position
- **HEAD:** see `git log -1` (≈ commit after P11-T3, `b75ad58`; 50 local commits, branch `merge/vision-bridge`, NO PUSH per R1)
- **Phases closed:** P0, P1 (T3 BLOCKED DEV-3), P2, P3 (T4 BLOCKED DEV-3), P4, P5, P6, P7, P8, P9, P10 — parity sweeps committed P1–P10 (gaps 15, all attributed/policy-justified)
- **Suite:** 870/870 (RCKT 304 + R0lling 566) · guards 5/5 · hosted CI PENDING per R1
- **Wave 12 (P11) in flight:** T3 committed (`b75ad58`); **T2 + T4 resumed after oMLX OOM aborts** (partial artifacts preserved: P11-T2 has g4 log + g5 review + probes; P11-T4 has 6 probes/logs); **T5 queued** (supply chain & secrets); T6 report after T2–T5
- **Remaining waves:** 13 (P12 pentest T1–T5 + T6 closure) → 14 (P13-T1 audit, T2 packaging, T3 handoff, T4 leak gate — leak gate ONLY with explicit user authorization for a push; no push inside this goal)

## User decisions on record
- Assistant placement: **(a+) TAB promoted to 5th primary tab** (implemented + tested) — MERGE_UI_DECISIONS §6
- bgmode `audio`/`processing`: **keep-as-is + conditional policy** (OPEN-BY-POLICY) — MERGE_UI_DECISIONS §6.2
- Public repo D2 + leak gate before any push — docs/PUBLIC-REPO-DECISION.md
- Concurrency cap: **1 sub-agent at a time** (user instruction 2026-12-09: "ένα sub-agent κάθε φορά") — orchestrator + 1 agent. Earlier oMLX OOMs at 2–3 concurrent are moot under this policy; if an abort ever recurs at 1, user restarts oMLX or raises memory_guard_tier.
- **User product decisions (2026-12-09 grill):** (1) F-P10T5-02 → **localize capture UI to Greek** (new task); (2) F-P10T5-06 → **port RayBanInstructionsView now** (new task); (3) quick UI remediation (F-P10T5-01/03/04/05 + F-P11T3-1) → **small remediation task right after the P11-T6 report**, before Wave 13.
- Orphan hygiene: cancelled-run disposable proxy PID 5884 (:18801) reaped by orchestrator 2026-12-09; live bridge PID 935 (:18790) verified untouched.

## Open findings / remediation backlog (fixes NOT applied — R13/orchestrator triage)
- F-P10T5-01 Medium SettingsView purple link 3.92:1 (fix accentLavender 7.21:1)
- F-P10T5-02 Medium mixed-language UX (capture UI English-only vs Greek app) — PRODUCT DECISION pending
- F-P10T5-03 Medium fixed-size legacy text never scales
- F-P10T5-04 Low unguarded animations (Components.swift:552/752 repeatForever)
- F-P10T5-05 Low EntryEditorSheet TextEditor unnamed
- F-P10T5-06 Medium RayBanInstructionsView still missing (port or formally accept)
- F-P11T3-1 Low bubble markdown-linkify phishing affordance (fix Text(verbatim:) or strip link syntax)
- F-P7T4-1 JSONFileStorageService cache-vs-disk date resolution (owner not in any task)
- manifest v1 no per-file hashes (same-size corruption undetectable by design — accepted scope limit)
- TimeCapsuleEngine has no committed unit tests (probe = evidence; P10-T2)
- /transcribe language=auto echo on Cohere branch (bridge DO-NOT-EDIT; documented)
- XCUITest target recommended post-merge for real-tap E2E (P10-T6)

## Environment / operational notes
- DEV-1: DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer for all swift/xcodebuild
- DEV-3: VM-only testing; hardware probes BLOCKED-documented (P1-T3, P3-T4, device slices)
- R14: disposable bridge ports (:1880x) + dummy tokens; NEVER :18790 (user's live bridge, PID 935)
- oMLX memory: aborts occurred at 3-concurrent (120.4 GB) and again at 2-concurrent+orchestrator
  (117.5 GB) while dead sessions' KV cache was held; after eviction oMLX fell to ~37 GB.
  If OOM recurs: user restarts oMLX or raises memory_guard_tier; orchestrator drops to 1-concurrent.
- Compaction: harness-side (user-triggered /compact or auto); this note + ledger make it safe.
## Working mode (user instruction 2026-12-09, rev. 2)
- Orchestrator + 1 sub-agent BOTH continuously active: while the agent runs, the orchestrator does
  NON-INTERFERING work (plan cross-checks, read-only prep, ledger/continuity bookkeeping). Never
  touch the running agent's owned paths or ports.
- Plan completeness verified 2026-12-09: ledger tracks ALL 59 plan tasks (44 DONE + 2 BLOCKED +
  13 TODO) plus 3 user-decision tasks UD-1..UD-3 added as ledger rows. Nothing forgotten.

## Prep notes for user-decision tasks (read-only recon, orchestrator)
- **UD-1 localization:** 17 unique user-facing English strings in Sources/R0lling/UI/Capture/*.swift
  ("Add custom mode", "Assistant status", "Bridge connected/disconnected", "Dismiss error",
  "Glasses telemetry", "Glasses thermal warning", "Journal assistant tools", "Live transcription",
  "Mode name/notes", "Mute microphone", …) + a11y label properties on CaptureAssistantViewModel
  (P6-T4/P8-T3). No string catalog exists app-wide; repo convention = Greek literals in older UI →
  task decides catalog vs literals.
- **UD-2 port RayBanInstructionsView:** oracle at vision-bridge/ios/ClaudeVision/Views/SettingsView.swift:937+
  (struct RayBanInstructionsView: NavigationStack + ScrollView; header "Meta Ray-Ban Setup" /
  "Developer Mode Configuration"; Prerequisites bullets + Meta AI app link button). Port into merged
  app (SettingsView glasses section or UI/Capture), R0llingTheme, Greek strings per UD-1.
- **UD-3 quick remediation:** F-P10T5-01 (SettingsView purple link 3.92:1 → accentLavender 7.21:1),
  F-P10T5-03 (fixed-size legacy text → semantic styles), F-P10T5-04 (unguarded animations
  Components.swift:552/752 repeatForever → accessibilityReduceMotion), F-P10T5-05 (EntryEditorSheet
  TextEditor unnamed → a11y label), F-P11T3-1 (bubble markdown-linkify → Text(verbatim:) or strip
  link syntax in clean_reply_for_display_and_speech).

## Position update (2026-12-09, post P11-T4)
- P11: T2 ✓ (`72c6e60`) · T3 ✓ (`b75ad58`) · T4 ✓ (`ce102da`) · **T5 🔄 solo** (supply chain & secrets)
- Next: P11-T6 report (consolidates T2–T5 + UD dispositions) → UD-1/UD-2/UD-3 tasks (user-approved,
  sequenced after T6) → Wave 13 P12 pentest T1–T5 + T6 closure → Wave 14 P13-T1..T4 (leak gate last,
  push ONLY with explicit user authorization).
- LAN-IP exposure in prior evidence (P2-T1/P4-T4/P5-T2/T3) → P11-T5 verdict feeds P13-T4 (R17).

## Position update (2026-12-09, post P11-T5)
- P11: T2 ✓ · T3 ✓ · T4 ✓ · T5 ✓ → **P11-T6 🔄 solo** (consolidation report: docs/MERGE_RED_TEAM_REPORT.md)
- After T6: UD-1 (localize Greek) / UD-2 (port RayBanInstructionsView) / UD-3 (quick remediation) → Wave 13 P12-T1..T5 + T6 closure → Wave 14 P13-T1..T4.
- LAN-IP: redact + history-rewrite REQUIRED before any public push (P13-T4 checklist).

## Position update (2026-12-09, post UD-1+UD-2)
- P11 closed; UD-1 ✓ + UD-2 ✓ (combined commit) · UD-3 ✓ earlier → **all user-decision tasks DONE**
- **Wave 13 next: P12-T1 🔄 (bridge HTTP/WS pentest) → T2..T5 → T6 closure** → Wave 14 P13-T1..T4
- Suite 898/898 · guards 5/5 · DEV-14 approved (test-pin literals for localization)

## User decisions (P12 grill, 2026-12-09)
- **F-14 (plaintext ws+bearer on LAN):** KEEP + DOCUMENT (trusted home LAN; Tailscale serve = hardened path). Accepted-risk, no code change. P12-T6 documents; P9-T3/P13 docs mention.
- **NF-2/H-1 (upload pixel amplification):** FIX in P12-T6 (hard pixel cap reject-before-decode + client downscale).
- **F-1 (orphaned TTS WAVs):** FIX in P12-T6 (unlink-before-pop or dir-sweep GC).
- P12-T6 remediation scope now: F-1 fix, NF-2 pixel cap, P11-T2 Low batch (F-2/3/4/6/11 etc. per red-team owner mapping), F-14 documentation-only.

## P12-T6 remediation backlog (consolidated from P11/P12 pentests + user decisions)
HIGH (release blocker):
- F-P12T2-1: gate `CaptureSessionViewModel.applyPairingURL` (:493-512) with `VisionBridgePairingHostPolicy` OR remove the double consumer + characterization test (P12-T2).
MEDIUM:
- F-P12T3-4: token rotation/expiry (bridge + client; amplifies F-14/F-KN-4) (P12-T3).
- F-1: unlink-before-pop or dir-sweep GC for expired /files entries (bridge server.py; P12-T1 CONFIRMED live ×3).
- NF-2/H-1: hard pixel cap reject-before-decode on bridge upload + client-side downscale (P12-T1; user decision: FIX).
LOW batch:
- F-P12T2-2 print() leak (untruncated journal-adjacent text).
- P11-T2: F-2 unauth /health info · F-3 limiter lockout/IP-eviction · F-4 WS caps · F-6 ?token= access-log · F-11 origin any-port localhost · F-15 REST-branch error swallow.
- P12-T3: F-P12T3-1 TLS/pinning posture · F-P12T3-2 tailscale posture (token→stdout, unauth /health on tailnet) · F-P12T3-3 backoff jitter.
DOCUMENTATION-ONLY (user accepted-risk):
- F-14 plaintext ws+bearer on LAN: keep + document (PRIVACY-SECURITY.md + README); measured exposure in P12-T3 report.
PRESERVE (positive controls, do not regress): no offline cache · no retry storm on bad token (P12-T3 F-P12T3-5/6).
RETEST: original reviewers retest each fix (R13); P12-T6 closure doc = docs/MERGE_PENTEST_REPORT.md.

## P13-T4 leak-gate prep inventory (orchestrator read-only scan, 2026-12-09)
- LAN-IP pattern (192.168.x.x): **25 files** — MIXED: real host LAN IPs in bridge startup-banner logs (P12-T1 run-*-bridge.log ×3, P11-T3 run1/run2-bridge.log, P4-T4 g4 log, P5-T3 g2 log, P2-T1 README+g4 log) vs SYNTHETIC boundary fixtures (10.0.0.x / 192.168.x.x/.99 / 172.x in probes/tests — P11-T5 ruled NOT personal, KEEP).
- ~ absolute paths: **155 files** (evidence logs + some docs).
- P13-T4 must: distinguish real-host vs synthetic per file; redact real-host IPs + user paths in WORKING TREE; document git-history rewrite (filter-repo/BFG) as the pre-push step (no push inside this goal per R1); re-run secret scan post-redaction; produce docs/MERGE_LEAK_GATE.md verdict.

## GOAL COMPLETE (2026-12-10)
- ALL phases P0–P13 CLOSED + UD-1/2/3 DONE. Plan tasks: 57 DONE + 2 BLOCKED-documented (P1-T3, P3-T4 — DEV-3 VM-only hardware probes, never faked).
- Final state: suite **908/908** · bridge pytest **24/24** · guards **5/5** · parity sweeps P1–P13 committed (final: 13 gaps, all attributed/policy-justified) · inventory **21/21 PORTED + 82 VERIFIED, 0 MISSING**.
- Version **1.1.0 (build 2)**; unsigned xcarchive+IPA local-only OUTSIDE repo; **NO push (R1)** — leak gate G7 CONDITIONAL PASS: push requires redaction commit + history rewrite (filter-repo) + explicit user authorization.
- Evidence: docs/merge-evidence/** (per-task + parity P1–P13) · §13 ledger · CONTINUITY (this file) · MERGE_FINAL_AUDIT · MERGE_HANDOFF · MERGE_LEAK_GATE · MERGE_PENTEST_REPORT · MERGE_RED_TEAM_REPORT.

## Post-audit §4 boundary remediation — BND-1 (2026-12-10, orchestrator-executed)
- Trigger: user-requested full-plan re-audit ("read the ENTIRE plan from line 1 … from every angle")
  found ONE real §4 violation: `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:4-5` imported
  MWDATCore + MWDATCamera directly (the only such file in Sources/R0lling).
- Approach (b) EXECUTED: bridge DELETED (+ its private MetaDATH264Encoder); `MetaGlassesAdapter`
  rewritten simulation-only (D4 — no `#if canImport(MWDAT*)` live branches, `isSimulationMode==true`,
  `toggleSimulationMode` a factory-owned no-op); SettingsView:105 gate repointed to
  `GlassesAdapterFactory.isLiveGlassesAvailable`; superseded bridge fail-closed test removed from
  MetaGlassesComplianceTests; NEW `BND1BoundaryGuardTests` (3 source-scan/behavior pins) locks the
  invariant. Live capability PRESERVED via `LiveMetaGlassesAdapter`/`RayBanManager` (unchanged).
- Two sub-agent attempts died on host Metal/GPU OOM during sim builds; orchestrator completed it
  personally (user: "Δεν χρησιμοποιείς sub-agent. Τα κάνεις όλα μόνος σου").
- Verification: suite **910/910** (RCKT 304 + R0lling 606 = 604 +3 BND1 −1 removed) · guards **5/5** ·
  portable cancellation probe PASS · **sim BUILD SUCCEEDED** (iOS Simulator, single attempt, .app
  universal binary — DEV-16 env blocker did NOT materialize) · boundary grep zero hits.
- PRE-EXISTING finding (NOT BND-1, deferred out of scope): `verification/run_portable_source_probes.sh`
  ai-privacy block fails to compile AIRouter.swift (imports RollingCaptureKit since P8; the standalone
  swiftc probe never provides that module). Never caught because CI is PENDING/never-pushed (R1) and
  the 5 verify_*.py guards don't run it. Recommended separate follow-up.
- Ledger: §13 row BND-1 = DONE (63 task rows: 61 DONE + 2 BLOCKED). Evidence: docs/merge-evidence/BND-1/.
