# Evidence — P9-T1 · Python bridge integration

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b) — Wave 4 parallel worker
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, doc_updater, ci-cd-and-automation, repo_scan
- **Owned Paths Touched:** `bridge/**` (8 copied files + `.venv/` gitignored), `docs/RESEARCH-AND-PLAN.md` (new copy + R7 redactions), `docs/visionclaude-feasibility.md` (new copy + R7 redactions), `UPSTREAM-LICENSE-VISIONCLAUDE.txt` (new copy, byte-identical), `.gitignore` (appended bridge section only), `docs/merge-evidence/P9-T1/**`
- **Commit Hash (local):** N/A — orchestrator commits (R1: no state-changing git by sub-agent)

## Gates
- **G1 Contract:** pass — goal/owned paths/contract per plan §8 P9-T1; source inventory verified read-only (R10); acceptance = pytest 10/10 + black-box script.
- **G2 TDD:** n/a — pure copy task, ZERO behavior change (all 8 bridge files byte-identical to source except the one documented redaction in `enable-tailscale-serve.sh` line 80, a comment string). The existing 10 tests ARE the regression suite and pass as-is.
- **G3 Regression:** pass (`g3-regression.log`) — pytest **10/10** (exit 0, name-level `-v` confirmation captured); python guards **5/5 exit 0**. Swift suite NOT re-run with justification: zero changes to Sources/**, Tests/**, Apps/**, Package.swift (inputs byte-identical to P2-T3's proven 463/463 state).
- **G4 Independent Check:** pass (`g4-independent.log`) — black-box against disposable instance on 127.0.0.1:18799 + mock Hermes :18798 (R14-compliant): curl auth on/off (200/401 matrix), WS handshake probe (401/401/upgrade+connected), simulator.py e2e with image through the real turn pipeline, run.sh launch proof, token-isolation proof (`/token` served the env dummy; real token file never read). Both instances killed; ports verified free; live :18790 (PID 935) never contacted.
- **G5 Adversarial:** n/a — red-team is P11-T2/P12-T1. Token-handling design notes for them in §Notes below.

## Commands Run
1. `cp -p` 8 bridge files (explicit list — `.venv/`, `__pycache__/`, `.pytest_cache/`, `vision_bridge.egg-info/`, `vision-bridge.log` structurally excluded) → exit 0
2. `diff -q` source vs copy × 8 (server.py, audio_worker.py, test_bridge.py, simulator.py, run.sh, pyproject.toml, status.html, enable-tailscale-serve.sh) → all IDENTICAL (exit 0 each; tailscale script re-diffed after redaction, §Notes)
3. `cp -p` docs × 2 + license; `diff -q` license → IDENTICAL (exit 0)
4. `sed -i ''` R7 redactions on the two doc copies + tailscale script copy → exit 0
5. Residual personal-data scan (username/name/home-path regexes over all copied files, synthetic test fixtures excluded; literal pattern omitted here to avoid re-leaking the redacted username) → no matches (grep exit 1 = clean)
6. `diff` docs vs read-only source → differences are EXACTLY the documented redaction lines (RESEARCH-AND-PLAN.md: L10,12,80,106,120,124,139,163-164,166-167,178,182; feasibility: L3) — no other drift
7. `git check-ignore -v` bridge/.venv/bin/python, bridge/__pycache__/*.pyc, bridge/test.log, bridge/vision_bridge.egg-info/x, .env → all matched (exit 0)
8. `/opt/homebrew/bin/python3.12 -m venv bridge/.venv` (Python 3.12.15; system python3 = 3.9 too old per task) → exit 0
9. `pip install "aiohttp>=3.14.5" "pillow>=11.0.0" "pyyaml>=6.0.2" "pytest>=8.3.0" "pytest-asyncio>=0.24.0"` → exit 0
10. `pip install "soundfile>=0.12.1" "mlx-audio>=0.6.10"` → exit 0 (mlx-audio 0.6.10, mlx 0.32.5, mlx-metal 0.32.5, soundfile 0.14.0 — same mlx version as the source venv)
11. `pip install -e ".[dev]"` → **exit 1** (setuptools flat-layout auto-discovery: "Multiple top-level modules discovered in a flat-layout: ['server', 'audio_worker', 'simulator', 'test_bridge']" — pre-existing upstream packaging gap: pyproject.toml has no `[build-system]`/`py_modules`; deterministic with modern setuptools). NOT needed for any acceptance criterion — see §Notes.
12. Import check `import server, audio_worker, simulator` + `soundfile` 0.14.0 + `mlx.core` 0.32.5 + aiohttp 3.14.5 / pillow 13.0.0 / pytest 9.2.0 → exit 0
13. `cd bridge && PYTHONDONTWRITEBYTECODE=1 .venv/bin/python -m pytest -q test_bridge.py` → exit 0 — **10 passed**
14. `pytest -v test_bridge.py` (name-level evidence) → exit 0 — 10 PASSED, 0 failed
15. `python3 verification/verify_all_subsystems.py` → exit 0 (Pillar 5 8/8 OK)
16. `python3 verification/verify_theme_apple_meta_compliance.py` → exit 0
17. `python3 verification/verify_assistant_chat_context.py` → exit 0
18. `python3 verification/verify_transcript_keyword_tagging.py` → exit 0
19. `python3 verification/verify_ui_source_contracts.py` → exit 0 (106 Swift files)
20. Mock Hermes start (`mock_hermes.py`, :18798) + `curl /health` → 200 `{"status": "ok"}`
21. Bridge start via `bash bridge/run.sh --host 127.0.0.1 --port 18799 --hermes-url http://127.0.0.1:18798 --tts-mode ios` with dummy `VISION_BRIDGE_TOKEN`/`API_SERVER_KEY` env → ready (loopback bind only)
22. curl battery: `GET /health` no-auth → 200; `GET /activity` no-auth → 401; `GET /activity` Bearer dummy → 200; `POST /upload` no-auth → 401; `GET /token` loopback → 200 (dummy token — env precedence proven)
23. `ws_probe.py --port 18799 --token <dummy>` → exit 0 (PASS: 401 / 401 / upgrade+connected)
24. `simulator.py --port 18799 --token <dummy> --text "Ti blepeis?"` (with image) → exit 0 (health + handshake + thinking + reply from mock; `/activity` recorded `has_image: true`)
25. `make_test_frame` standalone → 20588 bytes, JPEG magic True, decodes JPEG 800×600
26. `kill` both test PIDs; `lsof :18798/:18799` → empty (killed); `lsof :18790` → PID 935 unchanged (local inspection only, never contacted)
27. `bash bridge/run.sh --help` → exit 0 (argparse help; no port bound)
28. LAN-IP redaction of captured server log (`sed -E 's/192\.168\.[0-9]+\.[0-9]+/[REDACTED-LAN-IP]/g'`) + residual IP scan of all evidence → clean

## Notes / Deviations

### R7 redaction table (file:line, before → after; personal values shown as [REDACTED])
Applied to the COPIES only; read-only source untouched (R10).

| File | Line | Before → After |
|---|---|---|
| docs/RESEARCH-AND-PLAN.md | 10 | `Τι ζητάει ο [REDACTED-NAME]` → `Τι ζητάει ο χρήστης` |
| docs/RESEARCH-AND-PLAN.md | 12 | `Ο [REDACTED-NAME] έχει` → `Ο χρήστης έχει` |
| docs/RESEARCH-AND-PLAN.md | 80 | `του [REDACTED-NAME]` → `του χρήστη`; `/Users/[REDACTED-USER]/AI-Lab/models/audio/cohere-transcribe-2.0` → `~/AI-Lab/models/audio/cohere-transcribe-2.0`; `/Users/[REDACTED-USER]/AI-Lab/bin/transcribe_audio.py` → `~/AI-Lab/bin/transcribe_audio.py` |
| docs/RESEARCH-AND-PLAN.md | 106 | `den einai o stoxos tou [REDACTED-NAME].` → `...tou user.` |
| docs/RESEARCH-AND-PLAN.md | 120 | `O [REDACTED-NAME] to exei idi kanei` → `O user to exei idi kanei` |
| docs/RESEARCH-AND-PLAN.md | 124 | `o [REDACTED-NAME] milao Greeklish/mixed` → `o user milao Greeklish/mixed` |
| docs/RESEARCH-AND-PLAN.md | 139 | `oti o [REDACTED-NAME] exei DAT SDK` → `oti o user exei DAT SDK` |
| docs/RESEARCH-AND-PLAN.md | 163 | `/Users/[REDACTED-USER]/AI-Lab/bin/transcribe_audio.py` → `~/AI-Lab/bin/transcribe_audio.py` |
| docs/RESEARCH-AND-PLAN.md | 164 | `/Users/[REDACTED-USER]/AI-Lab/models/audio/cohere-transcribe-2.0` → `~/AI-Lab/models/audio/cohere-transcribe-2.0` |
| docs/RESEARCH-AND-PLAN.md | 166 | `/Users/[REDACTED-USER]/Downloads/Xcode.app/Contents/Developer` → `~/Downloads/Xcode.app/Contents/Developer` |
| docs/RESEARCH-AND-PLAN.md | 167 | `/Users/[REDACTED-USER]/.hermes/tools/python-3.14.9+20261021-darwin-arm64/bin/python3` → `~/.hermes/tools/python-3.14.9+20261021-darwin-arm64/bin/python3` |
| docs/RESEARCH-AND-PLAN.md | 178 | `(kanonas tou [REDACTED-NAME]: ...)` → `(kanonas tou user: ...)` |
| docs/RESEARCH-AND-PLAN.md | 182 | `session me ton [REDACTED-NAME].` → `session me ton user.` |
| docs/visionclaude-feasibility.md | 3 | `/Users/[REDACTED-USER]/.hermes/cache/scratch/visionclaude-study` → `~/.hermes/cache/scratch/visionclaude-study`; `arxeiou tou [REDACTED-NAME]` → `arxeiou tou user` |
| bridge/enable-tailscale-serve.sh | 80 | `com.[REDACTED-USERNAME].vision-bridge.plist` → `com.<username>.vision-bridge.plist` (comment string only; no logic change) |

**Clean — byte-identical, no redaction needed:** server.py, audio_worker.py, test_bridge.py, simulator.py, run.sh, pyproject.toml, status.html, UPSTREAM-LICENSE-VISIONCLAUDE.txt.
Scan findings judged NON-personal (kept): `server.py:313` `10.255.255.255` = standard UDP local-IP-detection technique; `test_bridge.py` fixtures (`john@example.com`, `mac.ts.net`, `10.0.0.1`, `test-secret-token-...`) = synthetic test data on reserved domains; hermes default `http://127.0.0.1:8642` = loopback; `~/AI-Lab`, `/opt/homebrew/bin/ffmpeg` = portable defaults (no username).
**Live token:** never read at any point (R14). Black-box used an obviously-fake env token; `/token` returning it proved the real token file was bypassed.
**Pre-existing (out of P9-T1 scope, R12):** earlier-phase repo docs (e.g. `docs/MERGE_PLAN_R0LLING_VISION_BRIDGE.md`) already contain `/Users/[REDACTED-USER]` paths — flag for the G7/P13-T4 leak gate, not touched here.

### mlx-audio / soundfile install status
SUCCESS on Python 3.12.15 (homebrew): mlx-audio 0.6.10 + mlx 0.32.5 + soundfile 0.14.0 (libsndfile present; `import soundfile`, `import mlx.core` verified). No fallback needed. Note: the TTS/STT runtime is still P4-T2 scope — black-box ran with `--tts-mode ios` for determinism (no MLX worker spawn).

### Editable install (`pip install -e ".[dev]"`) — failed, documented, not needed
Setuptools flat-layout auto-discovery fails on the upstream pyproject.toml (no `[build-system]`, no `py_modules`; 4 top-level modules). Pre-existing upstream packaging gap, deterministic with modern setuptools. Workaround: all runtime + dev dependencies installed directly per pyproject constraints (commands 9–10). The editable registration is NOT required by any acceptance criterion: pytest runs from `bridge/` (sys.path resolves `server`/`audio_worker`), and `run.sh` execs the venv python + `server.py` by path. Recommended upstream fix if ever needed (separate task, e.g. P9-T2): add `[build-system]` + `[tool.setuptools] py-modules = ["server", "audio_worker", "simulator"]` to `bridge/pyproject.toml`.

### run.sh adaptation notes
NONE needed — byte-identical copy. `run.sh` execs `"$SCRIPT_DIR/.venv/bin/python" "$SCRIPT_DIR/server.py" "$@"`; with `bridge/.venv` present, resolution works end-to-end (proven two ways: `--help` smoke exit 0; full test-instance launch). CAVEAT for operators: server defaults to port **18790** (the live bridge) — always pass explicit `--port`/`VISION_BRIDGE_PORT` for test instances (R14).

### Probe tooling choice
`mock_hermes.py` + `ws_probe.py` live under `docs/merge-evidence/P9-T1/` (task evidence tooling) rather than `bridge/`, keeping the bridge file contract exactly as specified (8 files).

### G5 notes for red team (P11-T2 / P12-T1) — token-handling design
- Token source precedence: `VISION_BRIDGE_TOKEN` env → `~/.config/vision-bridge/token` (0600, auto-created 256-bit hex) — server.py:276-294. Disposable instances MUST set the env var (never read/create the real file).
- Auth: constant-time `hmac.compare_digest` Bearer check; query-token auth OFF unless `--allow-query-token`; rate limiter 12 failures/60s per IP with Tailscale-user isolation (server.py:155-188, 542-570).
- `/token`: loopback-only + proxy-header rejection (X-Forwarded-For/Forwarded/X-Real-IP/Tailscale-*/Via) + Host/Origin/Sec-Fetch-Site DNS-rebinding hardening + `no-store` (server.py:632-647).
- WS: Origin check (CSWSH → 403) BEFORE auth (401); mandatory `{"type":"status","status":"connected"}` first frame.
- Ephemeral TTS files: 64-hex random names + 120s TTL + auth required (server.py:837-845, 1343-1356).
- R14: attacks ONLY on disposable instances (non-18790 port, dummy token). Never contact :18790.

### Other
- Language: all docs/evidence/comments authored here are in English per user instruction; existing Greek source comments and the copied Greek docs' content preserved (only R7 redactions applied).
- Parallel-work hygiene: pre-existing untracked files (`Apps/R0llingApp/build-sim/`, `node_modules/`, `package.json`, `pnpm-lock.yaml`) and the parallel agent's `docs/merge-evidence/P11-T1/` were NOT touched (R5/R12).
- No commits/pushes performed (R1); working tree left for the orchestrator to commit.