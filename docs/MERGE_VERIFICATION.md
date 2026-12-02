# MERGE VERIFICATION — ROLLING-VISION-MERGE

## Automated gate (P10-T1)

- **Date:** 2026-12-09 · **Tree:** branch `merge/vision-bridge` @ `be8327a` (+ P10-T1 evidence commit)
- **Environment:** macOS 26.6 arm64 · Xcode 27.2 (27B52) via `DEVELOPER_DIR` (DEV-1; CLT swift-package broken — dyld BuildServerProtocol) · Swift 6.3.3 · xcodegen 2.46.0 · bridge venv Python 3.12.15 (full details: `docs/merge-evidence/P10-T1/env-info.txt`)
- **Method:** the plan §8 P10-T1 command list executed verbatim (per-command logs `01…09` + `results.tsv`), then the integrated runner `scripts/merge-check.sh` (P9-T2), then a fresh-clone self-containment re-run.

| # | Command (plan §8 P10-T1) | Exit | Key output |
|---|---|---|---|
| 01 | `swift build --build-tests && swift test` | 0 | **Executed 304 + 566 = 870/870, 0 failures** (both bundles) |
| 02 | `python3 verification/verify_all_subsystems.py` | 0 | PASS |
| 03 | `python3 verification/verify_theme_apple_meta_compliance.py` | 0 | PASS |
| 04 | `python3 verification/verify_assistant_chat_context.py` | 0 | PASS |
| 05 | `python3 verification/verify_transcript_keyword_tagging.py` | 0 | PASS |
| 06 | `python3 verification/verify_ui_source_contracts.py` | 0 | PASS (113 Swift files) |
| 07 | `cd bridge && .venv/bin/python -m pytest -q test_bridge.py` | 0 | **10 passed** |
| 08 | `cd Apps/R0llingApp && xcodegen generate` | 0 | project written |
| 09 | `xcodebuild … -destination "generic/platform=iOS Simulator" …` | 0 | **BUILD SUCCEEDED** |
| B | `bash scripts/merge-check.sh` (in-tree, integrated) | 0 | **10/10 steps PASS** (`g3-regression.log`) |
| G4 | `bash scripts/merge-check.sh` in a FRESH CLONE (clean checkout, no .build/.venv/xcodeproj) | 0 | **ALL STEPS PASS, G4_MERGE_CHECK_EXIT=0** (`g4-independent.log`) |

**G4 honesty note:** the first G4 attempt (sub-agent session) was killed mid pip-install by session death; the orchestrator re-ran it to completion (takeover run appended to `g4-independent.log` with header). Phase A + Phase B logs are the sub-agent's valid runs (verified: log 01 contains XCTest "Executed" lines, not a vacuous swift-testing-only run).

**R7:** secret scan of all gate logs clean (only test-case NAMES mention tokens; no values).
**R1:** hosted CI remains PENDING — no push, no GitHub Actions trigger.

## Backend functional validation (P10-T7)

- **Date:** 2026-12-09 · **Tree:** branch `merge/vision-bridge` @ `2191981` (P10-T6) + P10-T7 evidence (uncommitted — orchestrator commits, R1)
- **Environment:** macOS 26.6 arm64 · bridge venv Python 3.12.15 (aiohttp 3.14.5) · REAL local MLX STT/TTS (Cohere Transcribe 2, Chatterbox Multilingual v3, `--preload-stt --preload-tts`) · Hermes = MOCK (mock_hermes.py, P9-T1 pattern)
- **Method:** full contract sequence executed twice against disposable bridge instances via `run.sh` (R14: run1 :18805 + mock :18806, G4 run2 :18807 + mock :18808; dummy tokens via env — real token file / `~/.hermes/.env` never read; live :18790 PID 935 NEVER contacted, lsof-only, stable across runs). Per-step request → response status/shape → verdict in `docs/merge-evidence/P10-T7/run{1,2}-e2e.log`.

| Slice | Steps (id → check) | Verdict |
|---|---|---|
| Public no-auth | A1 `/health` 200 (hermes=connected, tts=true, stt=cohere-transcribe-2) · A2 `/` status page 200 | **PASS ×2** |
| WS auth battery | B1 no-token → 401 · B2 wrong-token → 401 · B3 correct → upgrade + `{"type":"status","status":"connected"}` | **PASS ×3** |
| Image upload turn | C1 `POST /upload` JPEG+text → **204** · C2 WS thinking(«Βλέπω την εικόνα...»)+reply — mock Hermes confirmed the `image_url` part arrived | **PASS ×2** |
| Audio upload turn | D1 `POST /upload` 16kHz WAV → **204** · D2 WS `transcript` frame = REAL Cohere output «Hello world. This is a test of the speech pipeline.» + reply | **PASS ×2** |
| Direct transcribe | E1 `POST /transcribe` auto → 200 `{ok, engine=cohere-transcribe-2, text exact, ms}` · E1b explicit `en-US` → `language="en"` (P4-T2 normalization) · E2 no-auth → 401 | **PASS ×3** |
| TTS file | F1 WS turn → reply `audio_url=/files/<64hex>.wav` → GET 200, **158444 bytes RIFF pcm_s16le 24kHz** (saved as evidence) · F2 no-auth fetch → 401 | **PASS ×2** |
| Status endpoints | G1 `/activity` 3 turns, `has_image=true`, `stt_ms>0` · G2 `/models` 5 profiles · G3 `/hermes/info` ok=true | **PASS ×3** |
| No-token slice | H1–H5 `/activity` `/models` `/message` `/upload` `/files/…` → **401** · H6 `/health` + H7 `/` → **200** (public) | **PASS ×7** |
| Hermes-down slice | I1 mock killed mid-session → WS turn → graceful typed reply «Υπήρξε ένα πρόβλημα σύνδεσης με το Hermes. Δοκίμασε ξανά σε λίγο.» + bridge alive + `/health` 200 `hermes="unreachable"` | **PASS ×1** |

**Total: 25/25 steps PASS — run1 exit 0, G4 run2 (fresh, different ports) exit 0 with IDENTICAL verdicts** (`g4-independent.log` diff). G3: bridge pytest 10/10 exit 0 (no code touched). Cleanup: all disposable ports free, no orphan processes, live :18790 untouched.

**TTS outcome:** REAL file via Chatterbox (preload per the P4-T4 cold-load 25s-timeout finding — no iOS fallback needed). The iOS-fallback path (reply without `audio_url` → device voice, P4-T2 ordering) remains the documented degradation mode for non-preloaded restarts.

**Documented deviation (pre-existing, not a P10-T7 failure):** `/transcribe` with `language=auto` echoes the normalized *requested* language (`"auto"`) on the Cohere branch instead of the detected one — source `bridge/audio_worker.py:148,165` vs whisper fallback `:179`. Exactly the P4-T4 «STT auto echo» finding; bridge is DO-NOT-EDIT → recorded, not fixed. Explicit-language normalization verified working (E1b).

**R7:** residual scan clean — no non-loopback IPs, no token values in any log (`Token: [configured]`); 64-hex `/files/` names are ephemeral URL tokens (120s TTL, files deleted). **R1:** no commits/push by sub-agent. Evidence: `docs/merge-evidence/P10-T7/` (README + driver + logs + fixtures + TTS artifacts).