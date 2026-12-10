# Evidence — P9-T3 · Open-source documentation & privacy

- **Status:** DONE
- **Agent / Role:** sub-agent docs (local-qwen / qwen4-35b-a3b) — Wave 10 parallel worker
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, doc_updater, ci-cd-and-automation, repo_scan
- **Owned Paths Touched:** `README.md` (merged rewrite — only tracked file modified), NEW `docs/SETUP.md`, NEW `docs/PRIVACY-SECURITY.md`, NEW `docs/ATTRIBUTION.md`, NEW `docs/PUBLIC-REPO-DECISION.md`, `docs/merge-evidence/P9-T3/**`. `.gitignore`: **no additions needed** (all new files are ordinary docs; disposable venv lived outside the repo).
- **Commit Hash (local):** N/A — orchestrator commits (R1: no state-changing git by sub-agent)

## Gates
- **G1 Contract:** pass — goal/owned paths/contract per plan §8 P9-T3; Depends P9-T1 = DONE (§13 ledger). Evidence README opened IN_PROGRESS before authoring (G1-first per DEV-9). Acceptance: fresh-environment walkthrough without external help + secret scan clean — both met.
- **G2 TDD:** n/a — documentation task, zero behavior change (no Sources/Tests/Apps/bridge edits by this agent).
- **G3 Regression:** pass (`g4-independent.log` §G3) — docs-only delta proven via git status before/after: my delta = README.md (M) + 4 new docs + this evidence folder; zero edits outside owned paths. `swift build` exit 0 and iOS Simulator `xcodebuild` **BUILD SUCCEEDED** (exit 0) against the concurrent tree. Full XCTest suite NOT re-run — no code change by this agent (orchestrator baseline 832/832 is context, not a claim of this task). Secret scan + link check + placeholder scan clean.
- **G4 Independent Check:** pass (`g4-independent.log`) — fresh-environment walkthrough: xcodegen generate (exit 0), fresh bridge venv (Python 3.12.15) + direct dep install (exit 0) + pytest **10/10** (exit 0), editable-install gap reproduced (exit 1, documented workaround verified), run.sh --help (exit 0), disposable instance on 127.0.0.1:18807 with dummy token — auth matrix 200/401/200/401 + status page 200 + /token env-precedence proof, simulator --help (exit 0), instance killed + port verified free + live :18790 untouched (R14). Pairing URI format three-way consistency check (Info.plist ↔ parser ↔ status.html) PASS.
- **G5 Adversarial:** n/a — red team is P11/P12.

## Commands Run
Full list with outputs/exit codes: `g4-independent.log` (20 numbered steps). Highlights:
1. `xcodegen generate` → 0 · 2. `xcodebuild -version` (DEVELOPER_DIR=Xcode 27.2) → 0 ·
3. iOS Simulator build → 0 (BUILD SUCCEEDED) · 4. `swift build` → 0 ·
5-9. fresh venv + pip direct install → 0, pytest → 0 (10 passed), `pip -e ".[dev]"` → 1 (documented gap) ·
10-14. run.sh --help → 0; disposable :18807 instance + curl matrix (200/401/200/401/200) + cleanup (ports verified) ·
15. pairing consistency grep check → PASS · 16-19. git-delta proof, secret scan (clean), link check (all resolve), placeholder scan (clean).

## Deliverables
| File | Lines | Content |
|---|---|---|
| `README.md` (merged) | ~190 | What Rolling is (D1 identity), quick start, feature tables with R0lling/Vision Bridge attribution, privacy summary, open-source/attribution section, repo layout, build & test, preserved evidence/limitations + UI-direction + cross-platform content |
| `docs/SETUP.md` (new) | ~200 | Prerequisites, app build (xcodegen/xcodebuild), Meta Developer Center + DAT registration, bridge install/run (flags table, token resolution, status page, tests, cold-start note, safe disposable testing, Tailscale), pairing (URI + manual + Keychain), AI provider pointer, verification checklist |
| `docs/PRIVACY-SECURITY.md` (new) | ~170 | Local vs egress data tables, PII redaction boundary (incl. WS-frame handoff), FULL permissions table (11 NS*UsageDescription + 5 bgmodes incl. OPEN-BY-POLICY audio/processing + URL schemes + Bonjour/ATS/MWDAT/UTI), token storage summary, 6 known limitations with recommendations (F-KN-6 → Tailscale/loopback, cold TTS preload, …), leak-gate pointer |
| `docs/ATTRIBUTION.md` (new) | ~95 | Repo MIT; Vision Bridge MIT © 2026 MR Dula Solutions (UPSTREAM-LICENSE-VISIONCLAUDE.txt); Meta DAT SDK 1.1.0 under Meta Wearables Developer Terms + AUP (binary SPM dep, not vendored); runtime STT/TTS models (not vendored); vendored assets (AppIcon per D1) |
| `docs/PUBLIC-REPO-DECISION.md` (new) | ~50 | D2 explicit record: public repo `train-cell/R0lling` intended; Vision Bridge local-only lifted by user decision 2026-12-08; G7/P13-T4 leak gate REQUIRED before any push; current state all-local |

## Notes / Deviations
- **Concurrent-work observation (not a deviation):** `Sources/R0lling/AI/**` modifications + 2 new AI files appeared mid-session — the concurrent P8-T4 task's in-flight work. This agent did not touch, stage or revert them; the simulator build ran green against that tree at build time.
- **Upstream packaging gap (carried, not fixed here):** `bridge/pyproject.toml` editable install fails (flat-layout discovery). bridge/** is not owned by P9-T3; SETUP.md documents the verified direct-install workaround and flags the fix for P9-T2/orchestrator (same recommendation as P9-T1 evidence).
- **Stale README facts corrected in the merge:** DAT 1.0.1 → 1.1.0 pins; "Xcode 26.4+" → verified Xcode 27.2 wording; glasses/rolling-clips rows updated from "simulation only" to source-verified live-DAT status with device-validation pending (VM-only policy, DEV-3) — simulation fallbacks retained per D4.
- **Language:** new public docs in English (consistent with the existing README and the P9-T1 language precedent for docs authored in this merge).
- **R7:** all new docs use `~/`/relative paths only; no tokens, no host IPs beyond 127.0.0.1/localhost examples and the documented `0.0.0.0` wildcard-bind default; secret scan clean (g4-independent.log §17).
- No commits/pushes performed (R1); working tree left for the orchestrator to commit.