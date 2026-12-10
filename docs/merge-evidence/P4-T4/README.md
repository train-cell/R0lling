# Evidence — P4-T4 · Latency & quality measurement

- **Status:** DONE
- **Agent / Role:** sub-agent (ROLLING-VISION-MERGE, local-qwen/qwen4-35b-a3b) — third attempt; the two previous attempts died to infrastructure OOM before producing artifacts (only this stub existed). Started fresh.
- **Skills Loaded:** benchmark_methodology (primary), verification_loop, verification-before-completion, search_first, systematic-debugging, incremental-implementation, andrej_karpathy_skills, git_workflow (R1 no-commit), session_handoff (final report), using-superpowers. tdd_guide: N/A (benchmark task — plan §8 says TDD N/A).
- **Owned Paths Touched:** `docs/MERGE_PERFORMANCE.md` (NEW), `docs/merge-evidence/P4-T4/**` (this README, bench_p4t4.py, mock_hermes.py, g3/g4 logs, results/**, fixtures, bridge logs IP-redacted). Nothing else — bridge/Sources/Tests/ledger untouched (R12; verified in g3-regression.log).
- **Commit Hash (local):** N/A — orchestrator commits (R1).

## Gates
- **G1 Contract:** pass — this README existed with status IN_PROGRESS before any measurement work (stub from the prior attempt; preserved and finalized).
- **G2 TDD:** n/a — benchmark task per plan §8 (no production code changed).
- **G3 Regression:** pass (`g3-regression.log`) — task-defined G3: doc complete, no placeholders, numbers traceable to raw results (independent spot-check of 4 medians: exact match), git footprint = owned paths only. No code touched → Swift suite state unchanged from orchestrator's 721/721 run; bridge/ byte-identical between base 8e095cc and HEAD 3ec9be2.
- **G4 Independent Check:** pass (`g4-independent.log`) — black-box benchmark IS the check: standalone driver vs disposable bridge :18801 + mock Hermes :18802, raw per-run timestamps in results/*.jsonl; reproducibility re-check logged (S1 +2.8%, S4 −3.1% — both WITHIN ~10%).
- **G5 Adversarial:** n/a.

## Commands Run (abridged — full detail in g4-independent.log)
1. `bridge/.venv/bin/python -c "import soundfile, aiohttp"` → exit 0 (venv OK)
2. `lsof -nP -iTCP:18801 -iTCP:18802 -iTCP:18800 -sTCP:LISTEN` → exit 1 (free)
3. `say -v '?' | grep -iE 'greek|ελληνικ'` → exit 1 (no el voice — P4-T2 precedent holds)
4. Fixture generation (`say` + ffmpeg 16k mono pcm_s16le; python wave tone) → exit 0; ffprobe verified `pcm_s16le,16000,1`
5. `py_compile bench_p4t4.py mock_hermes.py` → exit 0
6. Start mock Hermes (:18802, PID 46855) + bridge instance #1 (:18801, PID 46857, dummy token env) → /health ok
7. `bench_p4t4.py setup-el` (instance #1) → exit 0 — TTS COLD observation: load 17.83s + gen > 25s tts_timeout → iOS fallback (raw in bridge-p4t4.log)
8. `bench_p4t4.py s1` → exit 0 — STT cold 748ms (Cohere load 0.57s) + 10 warm en runs + 3 norm probes
9. `bench_p4t4.py s2` → exit 0 — 10 runs (MOCK Hermes; run #1 semi-cold reload 0.82s labeled)
10. `kill 46857` → :18801 free; orphan check: only LIVE VB worker PID 1148 (PPID 935) remains — untouched
11. Start bridge instance #2 with `--preload-stt --preload-tts` (PID 47027) → Cohere 0.35s + Chatterbox 0.82s preloaded
12. `bench_p4t4.py setup-el` (instance #2) → exit 0 — Greek fixture via Chatterbox TTS round-trip (1705ms → el-short-16k.wav)
13. `bench_p4t4.py s3` → exit 0 — 10 runs (TTS median 1553ms server)
14. `bench_p4t4.py s4` → exit 0 — 10 runs en E2E (median 1731.5ms)
15. `bench_p4t4.py s4-el` → exit 0 — 10 runs el E2E (median 1744.8ms)
16. `bench_p4t4.py s1-el` → exit 0 — 10 runs el STT (median 152.4ms client)
17. `bench_p4t4.py probe` → exit 0 — system-test-voice.wav = English (not a Greek fixture)
18. `bench_p4t4.py repro` → exit 0 — s1-repro + s4-repro, 10 runs each
19. `bench_p4t4.py s5` → exit 0 — en exact 10/10 WER 0.0; el WER 0.1429 stable
20. `bench_p4t4.py summary` → exit 0 — results/summary.md (run twice: second time after fixing a repro-comparison fixture-mixing bug in the summary filter; table values unchanged, comparison now en-vs-en)
21. `kill 47027 46855` → :18801/:18802 free (lsof exit 1); no orphan workers of mine
22. R7 redaction: `sed` LAN IP → [REDACTED-IP] in both bridge logs; evidence-dir scan for private IPs/tokens → 0 hits
23. G3 checks (git footprint, placeholder scan, traceability spot-check) → recorded in g3-regression.log

## Notes / Deviations
- **Mock vs real labels:** Hermes = MOCK (mock_hermes.py, P9-T1 copy: port 18798→18802, fixed short reply for comparable TTS load, `[el]` marker mode for Greek fixture generation). STT/TTS = REAL local MLX models (Cohere Transcribe 2, Chatterbox Multilingual v3). `hermes_ms=1ms` = orchestration overhead only; real LLM latency NOT measured (live-service load out of scope — P4-T2 precedent also used mock).
- **Cold/warm split:** instance #1 (no preload) produced the cold observations (STT cold 748ms; TTS cold = 25s timeout finding); instance #2 (preload) produced all warm stats — the VB-README-recommended production stance.
- **Baseline status:** NO numeric Vision Bridge baseline exists in repo docs or the read-only vision-bridge repo (only qualitative mentions). Per contract: stated explicitly in MERGE_PERFORMANCE.md; measured internals recorded as the NEW baseline for P10-T4 with the >10% regression rule. First measurement → no regression to judge.
- **Configuration finding (documented, not fixed — bridge/ is DO-NOT-EDIT):** cold TTS (load 17.83s + first gen) exceeds `tts_timeout=25s` → iOS fallback on the first voice turn after a non-preloaded restart. Preload resolves it (first warm TTS = 1527ms).
- **STT `auto` echo finding:** the Cohere branch of `handle_transcribe` returns the normalized *requested* language ("auto"), not the detected one (whisper-fallback branch returns detected). Documented as a finding; no code touched.
- **Greek fixture limitation:** no el `say` voice on host → Greek utterance fixture is Chatterbox-generated speech (round-trip through the bridge itself). el WER 0.1429 reflects TTS pronunciation + STT jointly ("μία" vs "μια", stable across 10/10 runs). Text-path normalization (el-GR→el, en-US→en) verified per P4-T2 precedent.
- **TTS non-streaming:** "TTS start" observable = reply-with-audio_url arrival (full WAV written before broadcast); +0.5ms ephemeral fetch. Recorded for P10-T4.
- **DEV-3:** VM-only host — all numbers server-side on the Mac; device-side pipeline not measured.
- No deviations from MERGE_DEVIATIONS.md entries required (DEV-1 swift toolchain not needed — no Swift work; DEV-3 honored; DEV-4 ledger untouched — orchestrator's job).