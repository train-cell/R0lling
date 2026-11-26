# Evidence — P11-T1

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, security_reviewer, security_scan, deep_code_analysis, doubt-driven-development]
- **Owned Paths Touched:**
  - `docs/MERGE_THREAT_MODEL.md` (NEW, 389 lines / ~64 KB)
  - `docs/merge-evidence/P11-T1/**` (this folder: README.md, g4-independent.log)

  Nothing else touched. Pre-existing parallel-agent changes in the worktree (P4-T1/P5-T1/P9-T1: `.gitignore`, `SovereignOSServices.swift`, `SpeechTranscriptionService.swift`, `AudioSessionManager.swift`, `bridge/`, other evidence dirs) were NOT touched (R12/R5); `git status --short` shows my footprint as exactly the two untracked owned paths above.
- **Commit Hash (local):** N/A — orchestrator commits (R1). Suggested: `git add docs/MERGE_THREAT_MODEL.md docs/merge-evidence/P11-T1`

## Contract (G1)

Master plan §8 P11-T1: assets (journal/media, encryption keys, Hermes key, bridge token, glasses video/audio, HealthKit data, pairing token, device identity, backups, logs = 10); boundaries (glasses↔iPhone Bluetooth, iPhone↔bridge LAN WS/HTTP, bridge↔Hermes loopback, bridge↔oMLX, app↔Obsidian/Files, app↔AI providers, backups, logs = 8); method STRIDE per boundary + abuse cases + data-flow diagram; accept: every asset has an owner, every boundary has threats and testable scenarios.

## Gates

- **G1 Contract:** pass — contract above from master plan §8 P11-T1 + task prompt; evidence folder opened IN_PROGRESS before authoring; deliverable structure matches the contracted 6-part layout (§1 scope/assumptions, §2 asset register, §3 data-flow diagram, §4 eight boundaries × STRIDE + abuse cases + testable scenarios, §5 findings carried forward, §6 P12 handoff index; §7 verification notes added).
- **G2 TDD:** n/a — documentation-only task, no code behavior change.
- **G3 Regression (sanity):** pass — counts verified by grep: **10 assets** (register rows 1–10, each with owner module per plan §7 + inventory row refs), **8 boundaries** (B1–B8, each with a STRIDE table + abuse cases + ≥1 testable scenario; **35 scenarios** total: 32 [VM], 3 [HW]-flagged per DEV-3, TM-B2-S8 dual-tagged), **9 findings** (F-KN-1..9, incl. the 4 mandated), **35 P12 index rows** covering P12-T1..T5; placeholder scan 0 hits; Greek-character scan 0 hits (English compliance, one hit found and fixed mid-task); no leftover authoring sentinels.
- **G4 Independent Check:** pass (`g4-independent.log`) — **12/12 claims** cross-verified against real source (minimum required: 5), all commands exit 0: S1 14 bridge routes (`server.py:470-483`); S2 `hmac.compare_digest` (:555) + limiter 12/60s (:158); S3 Keychain service `com.johnak.visionbridge` (`CaptureConfig.swift:5`); S4 Info.plist ATS = `NSAllowsLocalNetworking` only + scheme `com.personal.r0lling` only, `visionbridge` scheme absent (P5-T3 pending); S5 `ShamirKeyShardEngine` 2-of-3, no persistence (:69-72); S6 pairing URI token-in-query (oracle `status.html:341`); S7 `token_hex(32)`/0600/0700 (`server.py:284-293`); S8 no `/chat` route + `chatREST` sends no Authorization header (F-KN-5); S9 PII redact ×13 call sites + `maxContextEntries=5`; S10 `CaptureLifecycle.redactedLogString` scheme://host; S11 Hermes cleartext allowlist RFC1918/link-local/CGNAT; S12 oracle `vision-bridge.log` 404,812 bytes (F-KN-8). Method: grep/sed/ls only — no unit-test reliance.
- **G5 Adversarial:** n/a — NOTE: this task IS security work (threat modeling), but adversarial EXECUTION belongs to P11-T2..T5 (red team) and P12-T1..T5 (pentest). This doc models; those tasks attack. All 35 scenarios are designed for mechanical execution per R14 (disposable instance, port 18799, dummy token; never :18790) and per DEV-3 ([HW] scenarios recorded BLOCKED with reason, never false-passed). Per R13, no findings were fixed by this agent.

## Commands Run

1. `git -C ~/antigarvity/R0lling log --oneline -3 && git status --short` (state verification @ 9e3fb9e) → exit 0
2. Research reads (read-only): master plan §7/§8; `MERGE_FEATURE_INVENTORY.md`; `MERGE_DEVIATIONS.md`; `merge-evidence/P2-T3/README.md` (F1–F4); oracle `bridge/server.py` (all 1417 lines, 3 chunks); oracle `ios/ClaudeVision/Info.plist`; oracle `status.html` (grep); merged `CaptureConfig.swift`, `VisionBridgeClient.swift`, `CaptureLifecycle.swift`, `VaultCryptography.swift`, `KeychainSecretStore.swift`, `OutboundPIIRedactor.swift`, `HermesConnector.swift`, `DirectAPIConnector.swift`, `HermesEndpointAsfaleia.swift`, `AIRouter.swift` (grep), `OpenAIChatRequestBuilder.swift` (grep), `EncryptedDiaryStore.swift` (grep + :575-604), `ShamirKeyShardEngine.swift` (grep), `BackupRestoreEngine.swift` (:52-151), `ObsidianVaultBridge.swift` (grep), `R0llingFileProtection.swift`, `ImageMetadataSanitizer.swift` (grep), `Info.plist`, `PrivacyInfo.xcprivacy`, `R0llingApp.entitlements`; greps: `HardwareVaultStore` (0 matches — does not exist, noted in doc), Keychain key names, HealthKit→AI flow (none found) → all exit 0
3. G4 spot-check batch 1 (S1–S4: routes, auth compare/limiter, Keychain service, Info.plist ATS/schemes) → exit 0
4. G4 spot-check batch 2 (S5–S12: Shamir engine, pairing URI, token file modes, /chat absence + chatREST no-auth, redaction call sites, log redaction, endpoint allowlist, oracle log size) → exit 0
5. `cat /tmp/g4-part1.txt /tmp/g4-part2.txt > docs/merge-evidence/P11-T1/g4-independent.log` + summary append → exit 0 (120 lines)
6. G3 sanity scan #1 (counts + placeholders + Greek chars) → exit 0; found 1 Greek char (Greek-letter AFM label citation in B6 GAP cell) + 1 self-referential placeholder-scan hit → both fixed via edit
7. G3 sanity scan #2 (post-fix): greek 0, placeholders 0, assets 10, boundaries 8, scenarios 35, findings 9, doc 389 lines → exit 0
8. Post-resume contract audit (10 assets by name, 8 STRIDE tables, 8 abuse blocks, 35 scenarios [VM]/[HW] split, diagram lines, 4 mandated findings, P12-T1..T5 refs) + G3 re-scan + G4 log integrity (12 checks) → exit 0
9. `git status --short` (scope proof: owned paths only; parallel-agent changes untouched) → exit 0

## Notes / Deviations

- **No deviations** requiring `docs/MERGE_DEVIATIONS.md` (documentation-only task within owned paths; no code, no plan change). DEV-1 (`DEVELOPER_DIR`) not needed — no swift/xcodebuild commands in this task.
- **R7 compliance:** no secret VALUES in the doc or logs. Token *handling* described, never reproduced. The Keychain service name `com.johnak.visionbridge` is a functional identifier already in the repo (citable per task contract). The oracle token file (`~/.config/vision-bridge/token`) and `~/.hermes/.env` were never opened.
- **R10 compliance:** `~/vision-bridge` read-only (grep/sed/ls/wc only). Doc cites the oracle as source of truth per task instruction; P9-T1 is copying `bridge/` in parallel — doc §header instructs re-verification of cited lines if the copy diverges.
- **Oracle-only observations flagged for owning tasks** (not fixed here, R13): F-KN-5 unauth `/chat` legacy fallback (P5-T1), F-KN-6 plaintext LAN default (P12-T3/P9-T3), F-KN-7 `--allow-query-token` flag (P12-T1), F-KN-8 transcript logging by design (P11-T4/P12-T5/P9-T1 gitignore), F-KN-9 plaintext backup bundles (P12-T5/P13).
- **Ledger:** `docs/MERGE_FEATURE_INVENTORY.md` / §13 status ledger NOT touched (not owned paths — orchestrator updates).