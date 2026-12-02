# Evidence — P10-T7 · Backend functional validation

- **Status:** DONE
- **Agent / Role:** sub-agent (ROLLING-VISION-MERGE, local-qwen/qwen4-35b-a3b)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, e2e_tester, benchmark_methodology, godmode_audit
- **Owned Paths Touched:** `docs/MERGE_VERIFICATION.md` (APPEND under the reserved P10-T7 section only — P10-T1 content preserved), `docs/merge-evidence/P10-T7/**` (this directory). NOTHING else (R12; bridge/Sources/Tests/scripts/MERGE_PERFORMANCE.md/ledger untouched — run-only).
- **Commit Hash (local):** N/A — orchestrator commits (R1: no state-changing git by sub-agent)

## Contract (plan §8 P10-T7)

«Εκκίνηση bridge σε test port → WebSocket session → upload εικόνας/ήχου → transcribe → Hermes reply → TTS file → health/status endpoints· με και χωρίς token· με Hermes down.»
Accept: all endpoints/paths pass or documented expected error. Bridge code DO-NOT-EDIT (run only; deviations documented, never fixed here).

## Result: 25/25 contract steps PASS — twice (run1 + G4 run2), identical verdicts, exit 0 both

| Slice | Steps | Verdict |
|---|---|---|
| Public endpoints no-auth (`/health`, `/`) | A1–A2 | PASS ×2 |
| WS auth battery (no-token 401 / wrong 401 / correct upgrade+connected) | B1–B3 | PASS ×3 |
| Image upload turn (`/upload` JPEG → 204 → WS thinking+reply; mock saw image_url part) | C1–C2 | PASS ×2 |
| Audio upload turn (`/upload` 16kHz WAV → 204 → WS transcript REAL Cohere + reply) | D1–D2 | PASS ×2 |
| Direct `/transcribe` (auto + explicit en-US→en normalization; no-auth 401) | E1, E1b, E2 | PASS ×3 |
| TTS file (WS turn → `audio_url` → `/files/<64hex>.wav` 200 RIFF WAV; no-auth 401) | F1–F2 | PASS ×2 |
| Status endpoints (`/activity` turns+has_image+stt_ms, `/models`, `/hermes/info`) | G1–G3 | PASS ×3 |
| No-token slice (5 protected → 401; `/health` + `/` public → 200) | H1–H7 | PASS ×7 |
| Hermes-down slice (kill mock mid-session → graceful typed reply, bridge alive, hermes=unreachable) | I1 | PASS ×1 |

Full per-step detail (request → status/shape → verdict): `run1-e2e.log`, `run2-e2e.log`.

## Gates

- **G1 Contract:** pass — this README opened IN_PROGRESS before any probe work (DEV-9 lesson applied).
- **G2 TDD:** n/a — validation task, zero production code changed (plan §8 verification).
- **G3 Regression:** pass (`g3-regression.log`) — bridge pytest **10/10 exit 0** (no code touched → suite unchanged); git footprint scoped: only `docs/merge-evidence/P10-T7/` (+ the owned MERGE_VERIFICATION.md append). Foreign in-flight entries (`.build-*`, `build-sim-*`, P11-T2 evidence, MERGE_PERFORMANCE.md) NOT touched.
- **G4 Independent Check:** pass (`g4-independent.log`) — FULL sequence re-run fresh on different disposable ports (:18807/:18808): **25/25 PASS, verdicts IDENTICAL to run1** (field-preserving diff clean), exit codes 0/0 logged; cleanup proofs both runs.
- **G5 Adversarial:** n/a — red team is P11-T2/P12-T1.

## Commands Run

1. `bridge/.venv/bin/python -m py_compile p10t7_driver.py mock_hermes.py ws_probe.py` → exit 0
2. Run-1 first attempt (`--bridge-port 18805 --mock-port 18806`) → driver exit **1**: 24 steps, E1 FAIL — test-side assertion (`language=="en"`) stricter than the bridge's documented behavior; source-verified (R9) as the PRE-EXISTING P4-T4 finding (`audio_worker.py:148` normalize + `:165` Cohere branch echoes requested language; whisper fallback `:179` returns detected). Assertion corrected (E1 asserts transcription contract; E1b added for explicit en-US→en; language echo recorded as documented deviation). 0 product-side correction iterations.
3. Run-1 final (`p10t7_driver.py --bridge-port 18805 --mock-port 18806 --label run1`) → exit **0**, **25/25 PASS** (`run1-e2e.log`; bridge/mock logs `run1-bridge.log`/`run1-mock-hermes.log`; artifacts `run1-frame.jpg`, `run1-tts-reply.wav`)
4. G3: `cd bridge && PYTHONDONTWRITEBYTECODE=1 .venv/bin/python -m pytest -q test_bridge.py` → exit **0** (10 passed); `git status --short` scoped footprint (`g3-regression.log`)
5. G4 run-2 (`p10t7_driver.py --bridge-port 18807 --mock-port 18808 --label run2`) → exit **0**, **25/25 PASS** (`run2-e2e.log`); verdict diff run1-vs-run2 IDENTICAL; cleanup proofs (`g4-independent.log`)
6. R7 residual scan (private IP ranges non-loopback, token values in logs) over all evidence text files → grep exit 1 (clean)
7. Cleanup verification: `lsof :18805/:18806/:18807/:18808` → exit 1 (all free); `lsof :18790` → PID 935 unchanged (live bridge never contacted, read-only inspection only); `ps` → no orphan instances of mine; my TTS temp files deleted (4 pre-existing EMPTY `vision-bridge-tts-*` dirs in TMPDIR predate my runs — not mine, untouched)
8. `file run1-tts-reply.wav run2-tts-reply.wav` → RIFF WAVE pcm_s16le mono 24000 Hz (valid Chatterbox output, 158444 bytes each)

## Notes / Deviations

- **TTS outcome: REAL FILE (no iOS fallback needed).** `--tts-mode chatterbox --preload-stt --preload-tts` per the P4-T4 cold-load finding (cold load 17.83s + gen > 25s `tts_timeout` → fallback). Preload resolved it: both runs produced `audio_url=/files/<64hex>.wav` → HTTP 200, 158444 bytes, RIFF/pcm_s16le/24kHz, fetched with Bearer token; no-auth fetch → 401. The iOS-fallback path (reply WITHOUT `audio_url` → client device voice per P4-T2 TTSPipeline ordering) is the documented degradation mode — not exercised as a failure here because preload worked; it remains the production stance for non-preloaded restarts (P4-T4).
- **E1 `language` field deviation (PRE-EXISTING, documented — not a P10-T7 failure):** `/transcribe` with `language=auto` returns `"language": "auto"` (normalized *requested*), not the detected language, on the Cohere branch. Source: `audio_worker.py:148` (`_normalize_lang("auto")→"auto"`), `:165` (Cohere returns `language`), vs `:179` (whisper fallback returns detected). This is exactly the P4-T4 documented finding ("STT auto echo finding"); bridge is DO-NOT-EDIT → recorded, not fixed. Explicit-language normalization works (E1b: `en-US`→`en`, P4-T2 path). Transcription itself is exact both runs ("Hello world. This is a test of the speech pipeline.", engine `cohere-transcribe-2`, ms 138/258).
- **Mock Hermes extensions (my copy only, P9-T1 pattern):** `--port` arg; `GET /health/detailed` (serves the bridge's `/hermes/info` probe → ok=true); image detection (multimodal `image_url` part → distinct canned reply, proving the JPEG flowed through to Hermes). Real STT/TTS = REAL local MLX models (Cohere Transcribe 2, Chatterbox Multilingual v3); only Hermes is mocked (P4-T2/P4-T4 precedent).
- **R14 compliance:** disposable ports only (:18805/:18806, :18807/:18808), dummy tokens via env (`VISION_BRIDGE_TOKEN`, `API_SERVER_KEY` — source precedence `server.py:277-279`/`:298-300` proves the real token file and `~/.hermes/.env` are never read when env is set); live bridge :18790 (PID 935) NEVER contacted — lsof read-only inspection before/after both runs, PID stable; all four disposable ports verified free after cleanup; instances killed (bridge rc=0 graceful, mock SIGTERM).
- **Rate-limiter headroom:** the auth battery records 8 failed attempts per run (B1, B2, E2, H1–H5) vs the 12-failures/60s limit (`server.py:158`) — no 429 interference observed.
- **Auth error shape:** all protected-endpoint rejections return `401 {"error": "unauthorized"}` (JSON, pre-upgrade for WS) — consistent with the P5-T4 typed-auth contract on the server side.
- **Hermes-down behavior:** connection-refused during a turn → generic exception path (`server.py:1234-1242`) broadcasts the graceful Greek typed reply «Υπήρξε ένα πρόβλημα σύνδεσης με το Hermes. Δοκίμασε ξανά σε λίγο.» — no crash, bridge stays alive, `/health` flips to `hermes: "unreachable"` (mock port verified free first). Matches the P8-T4/P10-T2 failure-behavior family.
- **DEV-3:** not applicable to this task — backend bridge runtime validation is server-side on the Mac host (same stance as P9-T1/P4-T2/P4-T4 black-box runs); no iOS device/simulator involvement in the contract.
- **R7:** dummy tokens only; residual scan clean (no non-loopback IPs, no token values in any log — bridge logs show `Token: [configured]`); the 64-hex `/files/` names in logs are ephemeral TTS URL tokens (random, 120s TTL, files deleted at shutdown — verified absent).
- **Evidence inventory:** `README.md` (this file) · `p10t7_driver.py` (orchestrator+probe, 25 steps) · `mock_hermes.py` (P9-T1-pattern copy + extensions) · `ws_probe.py` (P9-T1 verbatim copy, standalone re-check tool) · `fixtures/en-short-16k.wav` (P4-T4 proven fixture copy, en WER 0.0) · `run1-e2e.log`/`run1-bridge.log`/`run1-mock-hermes.log`/`run1-frame.jpg`/`run1-tts-reply.wav` · `run2-*` equivalents · `g3-regression.log` · `g4-independent.log`.
- No ledger update (`docs/MERGE_FEATURE_INVENTORY.md` / §13 / MERGE_DEVIATIONS.md are orchestrator-owned — R5/R12). No new deviation rows required: the E1 language echo is already a documented P4-T4 finding; the run-1 assertion correction was test-side (R9), not a plan deviation.