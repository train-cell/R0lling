# Parity Sweep — End of Phase P5 (G6/R15)

- **Date:** 2026-12-09 · **Phase:** P5 close (P5-T1 `7ba1f64`, P5-T2 `f708780`, P5-T3 `f8e6dae`, P5-T4 `8e095cc`)
- **Command:** `python3 scripts/parity_sweep.py` → exit 1 (gaps found = expected during merge)
- **Full output:** `sweep-output.md` (same folder)

## Result: 17 gaps — UNCHANGED from P3 close
| Signal class | Count | Attribution (carried from parity/P3) |
|---|---|---|
| swift_type | 8 | 7 = VB View types → P6-T1/P6-T2 (plan defers Views to phase 6). 1 = `ClaudeVisionApp` → absorbed into CaptureLifecycle (P2-T2), written justification stands. |
| swift_view | 6 | VB views → P6 UI integration. NOTE (DEV-6 name-based limitation): P6-T1's in-flight `CaptureAssistantView` functionally covers ContentView/TranscriptView behavior but does not match VB view NAMES — semantic verification happens at P6-T2 with the full checklist. |
| plist_bgmode | 2 | `audio` + `processing` — attribution pending; recommendation: user decision at the P6-T3 checkpoint (background use case must be defined first). Flagged for grill batch. |
| bundle_id | 1 | `com.johnak.visionbridge` — deliberate deviation (plan §3 keeps `com.personal.r0lling`), inventory row 103. |

Phase P5 (transport/config/pairing resilience) introduced NO new Vision Bridge feature types — hence the unchanged count. Pairing functionality (inventory rows 96/102 scope) is functionally covered: `visionbridge` + `fb-viewapp` schemes declared (P5-T3), plist_scheme/plist_query_scheme gaps = 0 since P3 sweep.

## Functional checks for P5 (evidence refs)
- **P5-T1:** black-box vs repo bridge :18799 — WS auth matrix (401/401/upgrade+connected), full session round-trip incl. cancel/reset, upload 204; contract-diff table 16 rows (`docs/merge-evidence/P5-T1/g4-independent.log`).
- **P5-T2:** unified store migration probe 28/28 on real UserDefaults; F-KN-1 Keychain rename — zero "johnak" hits (orchestrator-self-verified); invalid-URL rejection 35 cases.
- **P5-T3:** simctl openurl pairing — app alive, LaunchServices resolves scheme; TOKEN LOG SCAN 0 app-side hits (valid + hostile dummy tokens); hostile-URL battery 4/4 alive.
- **P5-T4:** bridge-restart black-box on :18800 — kill -9 mid-session: loss detected ~40ms, LIVE backoff 2s/4s/8s observed, recovery t=30s; token-mismatch battery 3/3 (typed rejection + 10s silence, no loop).
- Suite at P5-T4 end state: **721/721** (orchestrator reconciliation exact); guards 5/5.

## Verdict
**P5 phase CLOSED — zero unjustified parity gaps.** All 17 remaining gaps map to P6 do-list rows, documented absorptions, the deliberate bundle_id deviation, or the bgmode user-decision candidate.