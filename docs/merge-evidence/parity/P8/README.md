# Parity Sweep — End of Phase P8 (G6/R15)

- **Date:** 2026-12-09 · **Phase:** P8 close (P8-T1 `1e8ff0d`, P8-T2 `39771e0`, P8-T3 `a897442`, P8-T4 `d42c923`)
- **Command:** `python3 scripts/parity_sweep.py` → exit 1 · **Full output:** `sweep-output.md`

## Result: 17 → 15 gaps (AddCustomModeView resolved by P8-T3 in both swift_type and swift_view)
| Signal class | P6 close | Now | Attribution of remaining |
|---|---|---|---|
| swift_type | 8 | **7** | 6 = VB View types → semantically covered by CaptureAssistantView (P6 note) or deferred (RayBanInstructionsView → P10-T5/T6). 1 = `ClaudeVisionApp` absorbed (P2-T2). |
| swift_view | 6 | **5** | Same View types (name-based signal; semantic coverage per parity/P6). |
| plist_bgmode | 2 | 2 | OPEN-BY-POLICY (user decision, MERGE_UI_DECISIONS §6.2). |
| bundle_id | 1 | 1 | deliberate deviation (plan §3). |

## Inventory update
Row 94 (SettingsView + AddCustomModeView + RayBanInstructionsView): note updated — **AddCustomModeView PORTED (P8-T3**, with edit support**)**, SettingsView consolidated (P6-T2, 12/12 controls), RayBanInstructionsView sheet DEFERRED → P10-T5/T6 (H-P6T2-5). Row stays MISSING until the deferred sheet lands (honest partial coverage). Totals unchanged: **20 PORTED / 1 MISSING**.

## Functional checks for P8
Suite **870/870** (orchestrator-self-verified incl. P7-T3); guards 5/5; black-box evidence: P8-T1 production WS turn-flow + policy matrix, P8-T2 640-byte wire capture (PII absent byte-level), P8-T3 system-role frame proof, P8-T4 failure injection 26/26 (typed errors, bounded retries, no fabrication). Manual device matrices BLOCKED per DEV-3 with documented substitutions.

## Verdict
**P8 phase CLOSED — zero unjustified parity gaps.**