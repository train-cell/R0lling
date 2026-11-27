# Parity Sweep — End of Phase P3 (G6/R15)

- **Date:** 2026-12-09 · **Phase:** P3 close (P3-T1 `ac848f6`, P3-T2 `085fd20`, P3-T3 `0e98245`, P3-T4 BLOCKED — DEV-3)
- **Command:** `python3 scripts/parity_sweep.py` → exit 1 (gaps found = expected during merge)
- **Full output:** `sweep-output.md` (same folder)
- **State reflected:** committed tree through `f8e6dae` — includes cross-phase progress from P9-T1 (bridge) and P5-T3 (pairing schemes), which landed between phase closes.

## Result: 33 gaps → 17 gaps (16 resolved since P2 close)
| Signal class | P2 close | Now | Attribution of remaining / resolution |
|---|---|---|---|
| swift_type | 8 | **8** | 7 = VB View types → **P6-T1/P6-T2** (plan move list defers Views to phase 6). 1 = `ClaudeVisionApp` → **absorbed** into CaptureLifecycle (P2-T2) — written justification stands; type must NOT be ported (@main entry). |
| swift_view | 6 | **6** | VB views → P6 UI integration |
| endpoint | 14 | **0** ✅ | RESOLVED by P9-T1 (`1259b2a`): bridge/server.py + 7 more files now in merged repo; all 14 routes detected |
| plist_scheme | 1 | **0** ✅ | RESOLVED by P5-T3 (`f8e6dae`): `visionbridge` scheme declared in Info.plist |
| plist_query_scheme | 1 | **0** ✅ | RESOLVED by P5-T3: `fb-viewapp` in LSApplicationQueriesSchemes |
| plist_bgmode | 2 | **2** | `audio` + `processing` background modes. **Attribution pending — written justification:** no plan task owns Info.plist background-mode additions; adding `audio` bgmode requires a real background use case (assistant voice sessions in background) or Apple-guideline risk. **Recommendation:** decide with the P6-T3 user checkpoint (assistant placement/behavior); add only when the background flow is defined. Flagged for user grill batch. |
| bundle_id | 1 | **1** | `com.johnak.visionbridge` — deliberate deviation (plan §3 keeps `com.personal.r0lling`), documented in inventory row 103 |

## Inventory update (do list)
`docs/MERGE_FEATURE_INVENTORY.md`: rows 97–101 (bridge server 14 routes, audio worker STT/TTS, simulator, test suite, runtime assets) → **MISSING → PORTED** (P9-T1 `1259b2a`: pytest 10/10, black-box :18799 auth+WS+simulator). Row 96 (ClaudeVisionApp/pairing): note updated — schemes now declared (P5-T3), Session gating handoff → P6-T1. Row 102 (Info.plist bundle): note updated — schemes done, bgmode audio/processing pending attribution above.

## Functional checks for P3
Adapter/switching/telemetry verified functionally: suite **663/663** (orchestrator-self-run at P5-T3 end state), guards 5/5, sim builds green (P3-T1/T3), sim launch checks (app alive, 0 crashes), 50× switch stress probe zombies=0, real Cohere STT black-box (P4-T2). Device-with-glasses probes: BLOCKED per DEV-3 (P1-T3, P3-T4 blocked.md files).

## Verdict
**P3 phase CLOSED — zero unjustified parity gaps.** The 2 bgmode gaps carry a written justification + recommendation (user-decision candidate at P6-T3 checkpoint); all other remaining gaps map to P6 do-list rows or documented absorptions/deviations.