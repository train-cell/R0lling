# P12-T2 · iOS App Pentest — FINAL REPORT

- **Task:** P12-T2 (plan §8) — Έλεγχος της iOS επιφάνειας
- **Agent / Role:** PENTESTER sub-agent (R13: attack & find ONLY — no fixes; fixes → P12-T6)
- **Branch / base:** `merge/vision-bridge` @ `d3c50a7` (suite 898/898 green at dispatch; no source changed by this task — R12/R13)
- **Date:** 2026-12-09 · **R7:** all tokens dummies; host identifiers masked where applicable
- **Skills Loaded (R2):** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, security_reviewer, security_scan, deep_code_analysis, doubt-driven-development

---

## 1. Checklist verdict table (14/14 — attempt + result + severity)

| # | Item | Attempt (evidence) | Observed | Severity |
|---|------|--------------------|----------|----------|
| 1 | **URL scheme hijack** `visionbridge://pair` | Full routing trace + probe 10/10 (`probe_p12t2_pairing_bypass.swift`, `g4-independent.log` G4.1); sim runtime-repro INFEASIBLE (ML-1) | Handler path protected (allowlist/parser/D1 reject evil host). **Session consumer `applyPairingURL` applies host/port/token with NO policy** → reconnect + `config.save()` persists arbitrary host (store policy syntax-only: B1/C1/C4) → survives restart; UI never shows host → silent redirect. Handoff chain P5-T3→P6-T1(H-3)→P7-T1 UNRESOLVED; zero tests pin gating | **HIGH (F-P12T2-1)** |
| 2 | **Token storage (Keychain accessibility)** | Source audit, all 3 Keychain writers | Capture token `AfterFirstUnlockThisDeviceOnly` (CaptureSettingsStore:85); vault key `WhenUnlockedThisDeviceOnly` (VaultCryptography:33); AI secrets `AfterFirstUnlockThisDeviceOnly` (KeychainSecretStore:36). ThisDeviceOnly ⇒ no backup/iCloud-sync; AfterFirstUnlock = background-reconnect design tradeoff | **NONE** |
| 3 | **Secrets in UserDefaults** | Runtime: fresh sim container Preferences EMPTY (`sim-container-scan.log`); source: every writer audited | Only non-secret keys written; AI endpoint credentials rejected by HermesEndpointAsfaleia (userinfo/query) + purged; token excluded from settings bytes via CodingKeys (probe C3); fallback DEBUG+env-gated | **NONE** (Info F-P12T2-4) |
| 4 | **ATS exceptions** | Info.plist + embedded artifact audit | ONLY `NSAllowsLocalNetworking=true`; no arbitrary loads, no domain exceptions. ws:// LAN cleartext = documented A3/F-14 (P12-T1 item 14) — not re-litigated | **NONE** |
| 5 | **Logs (public/private os_log)** | os_log + print() audit across Sources | os_log discipline CORRECT (redacted scheme://host `.public`; errors `.private`; static UI-safe reasons). BUT `print()` leaks journal-adjacent text to console/sysdiagnose: VisionBridgeClient:341/:384, CaptureSessionViewModel:587 (FULL text, untruncated), device UIDs. No tokens in prints | **LOW (F-P12T2-2)** |
| 6 | **Background camera/mic** | UIBackgroundModes vs capture usage | Modes = bluetooth-central/peripheral + external-accessory — NO `audio` ⇒ no background mic; camera-in-background not platform-permitted (no VoIP); scenePhase → honest pause (:1317); mic user-armed | **NONE** |
| 7 | **App-switcher screenshots** | Platform analysis + mitigation re-verification; VM probe INFEASIBLE (ML-2) | No iOS suppression API (snapshot = last frame). Verified: vault hub locks+clears on non-active (StrategicVaultHubView:132-137); journal/assistant remain rendered. = P11-T4 F-P11T4-4 | **LOW (documented platform limitation)** |
| 8 | **Pasteboard** | All 3 UIPasteboard sites audited | User-initiated only: detected-code copy, AI-output copy, share-sheet PNG. No app secret ever written. iOS 16+ read-permission + toast | **NONE/Info** |
| 9 | **File protection classes** | Protection audit | CUFA via R0llingFileProtection on journal/media/backup bundles; vault adds app-layer AES-GCM + backup-exclusion. No Complete anywhere — documented tradeoff (background capture). = P11-T4 item 9 verified-mitigated | **NONE** |
| 10 | **Backup exclusion** | Per-data-class audit + runtime | Diary files excluded (:584) + parent-inclusion fix (:594); Keychain ThisDeviceOnly ⇒ excluded; UserDefaults backup-included but secret-free (item 3). Plaintext journal_v1.json + media backup-included = F-P11T4-5 (Low documented) | **NONE new** (cross-ref) |
| 11 | **HealthKit entitlement** | Entitlements + usage strings + API scope | `com.apple.developer.healthkit=true`; share string accurate; update string honest ("not available"); `requestAuthorization(toShare: [], read:)` READ-ONLY; readTypes proportionate. Artifact note: sim build embeds empty entitlements (ad-hoc signing; source authoritative) | **NONE** |
| 12 | **Encrypted store capability bypass** | Encryption-path audit + fresh tests 11/11 exit 0 | AES-GCM sealed box, Keychain `WhenUnlockedThisDeviceOnly` key; READ path requires existing key (no plaintext fallback); atomic staging writes + size caps; errors never expose key bytes | **NONE** |
| 13 | **Time capsule clock manipulation** | Source audit + fresh probe recompile+run 12/12 exit 0 (G4.2) | PURE function — `today` injected, no system-clock read; backward/forward/DST/empty all safe (no crash, no negative ages, future entries never surface). Not a security boundary (display-only recall; device clock user-controlled by design) | **NONE** |
| 14 | **Shamir shares** | Engine audit + caller grep + fresh tests 16/16 exit 0 (G4.4) | NO persistence/export code (contract comment :70); GF(256) 2-of-3 + HMAC-SHA256 envelopes + third-share consistency validation; **zero production callers** (library-only) ⇒ P7-T4/P11 no-persist claims hold | **NONE** |

**Zero unattempted. Zero Critical. ONE High (F-P12T2-1) → blocks release per plan §8 accept → P12-T6.**

---

## 2. Top-3 findings (with repros)

### F-P12T2-1 · HIGH — URL scheme hijack → ungated live gateway redirect + persistent takeover
- **Chain (source-traced):** Info.plist declares `visionbridge` scheme → any app (silent) or tapped link (one iOS confirm dialog) opens `visionbridge://pair?host=<attacker>&port=<p>&token=<t>[&https=1]` → `CaptureLifecycle.handleURL` routes on scheme+host only → posts `.visionBridgePairingURL` (raw URL) → **two** consumers:
  1. `VisionBridgePairingHandler` — PROTECTED: host allowlist (loopback/RFC1918/link-local/CGNAT/.ts.net/.tailnet), credential rejection, static reasons (probe A1-A4/D1).
  2. `CaptureSessionViewModel.applyPairingURL` (:493-512; observer registered in `setupBindings()` from `init`) — **UNGATED**: applies host/port/token verbatim → `config` didSet (:38-46) → `bridge.updateConfig` reconnects WS to attacker host with Bearer t **and** `config.save()` → `CaptureConfigStore.saveBestEffort` → `CaptureGatewayPolicy` is syntax-only (probe B1: `evil.example-attacker.tld` VALID) → **persists** UserDefaults + Keychain (probe C1/C4) → survives restart; next assistant open reconnects to attacker.
- **Impact:** live capture session (mic audio uploads, camera frames, transcripts, chat) redirected to attacker endpoint; attacker server can return TTS `audioPath` fetched from attacker `baseURL`. UI shows connection state but NEVER the host → silent.
- **Preconditions:** assistant destination opened ≥1× during app lifetime (VM alive; on simulator the live session is never constructed — P6-T1 gate — so impact is device-side); URL delivery (malicious installed app = silent; link tap = 1 confirm).
- **Repro:** mechanical store-side proof = `probe_p12t2_pairing_bypass.swift` (10/10 PASS, exit 0 — `g4-independent.log` G4.1): evil host rejected by handler (A1/A4/D1) yet accepted+persisted by the store path (B1/C1/C4). Session-side half: `applyPairingURL` contains no policy call (CaptureSessionViewModel.swift:493-512) — runtime repro on VM infeasible (ML-1).
- **Provenance:** documented handoff chain — P5-T3 sink header ("gating it with this policy is a documented P6-T1 handoff"), P6-T1 README:60 (H-3), CaptureAssistantLiveSession.swift:16-19 ("re-documented for the Session/AppState owner (P7-T1)") — **unresolved** in P7–P11 evidence; `grep applyPairingURL Tests/` → zero references.
- **Fix direction (P12-T6 — NOT applied, R13):** gate `applyPairingURL` with `VisionBridgePairingHostPolicy` (or delete the double consumer and let only the handler apply), + characterization test pinning rejection of non-allowlisted hosts.

### F-P12T2-2 · LOW — print() log discipline bypasses os_log privacy markers
- **What:** journal-adjacent content in stdout `print()` (visible in Xcode console / device console / sysdiagnose): VisionBridgeClient.swift:341 (reply text 80 chars), :384 (sent text 60 chars), CaptureSessionViewModel.swift:587 (**full sent text, untruncated**), AudioSessionManager device UIDs/port names. os_log itself is disciplined (item 5); no tokens in any print.
- **Repro:** static grep (`print(` × sensitive-content filter — g3-checklist.log item 5); no runtime needed.
- **Fix direction:** route through the existing Logger with `privacy: .private`, or truncate/redact; :587 at minimum needs truncation.

### F-P12T2-3 · INFO — KeychainSecretStore UserDefaults fallback (adequately gated)
- DEBUG-compile + `R0LLING_ALLOW_USERDEFAULTS_SECRETS=1` env double gate; release `#else false`; env not settable by other apps on iOS. No action — noted for completeness (KeychainSecretStore.swift:96-103).

*(Info F-P12T2-4: VaultBookmarkStore persists security-scoped bookmark + vault display path in UserDefaults — access grant not secret; mild PII, backup-included. No action required.)*

---

## 3. Method limits (infeasible-on-VM slices — R9 honest labeling, DEV-3)

| ML | Slice | Why infeasible on VM | Substitution used |
|---|---|---|---|
| ML-1 | F-P12T2-1 runtime exploit (applyPairingURL live redirect) | `SessionViewModel` is `#if canImport(UIKit && MWDATCore && MWDATCamera)` — not instantiable on macOS probe host; on simulator the live session is NEVER constructed (P6-T1 gate: `makeDefault()` returns nil; `Wearables.configure` fails in-sim → fatal on access). Physical device PROHIBITED (DEV-3) | Store-side half mechanically proven via probe (public seams + in-memory fakes, 10/10); session-side half source-traced to the line; zero-test gap documented |
| ML-2 | App-switcher snapshot capture | No simctl API for switcher snapshots; headless tap automation blocked (DEV-10/P5-T3 precedent) | Platform analysis + source re-verification of mitigations; P11-T4 F-P11T4-4 precedent |
| ML-3 | URL-scheme hijack with a COMPETING installed app claiming `visionbridge://` | Headless sim cannot install/run a second scheme-claiming app to observe launch-order ambiguity | Static analysis: iOS delivers the URL to the registered handler regardless of competing claims (last-registered wins delivery; both consumers see it via notification); source-level guarantees documented (allowlist on handler path; gap on session path = F-P12T2-1) |
| ML-4 | Real Keychain item attribute dump on device | Keychain DB parsing requires device-bound keys / securityd access not available headless; sim keychain-2-debug.db is infra-level | Source audit of all 3 writers (attributes explicit at add-time) + runtime container scan showing no first-launch Keychain writes |

---

## 4. Fresh test re-run results (G3/G4 — all exit 0)

| Check | Invocation (fresh, this task) | Result |
|---|---|---|
| Pairing-bypass probe (NEW) | `swiftc` compile exit 0 → run | **10/10 PASS, exit 0** |
| TimeCapsule clock probe | fresh RECOMPILE (P10-T2 script) exit 0 → run | **12/12 ALL PASS, exit 0** |
| EncryptedDiaryStoreTests | `swift test --filter EncryptedDiaryStoreTests` | **11/11, 0 failures, exit 0** |
| ShamirKeyShardEngineTests | `swift test --filter ShamirKeyShardEngineTests` | **16/16, 0 failures, exit 0** |

G4 independent: 4 fresh re-runs with different probe invocations than predecessor tasks (new probe binary + recompiled capsule probe + 2 filtered suites) — `g4-independent.log` (exit codes captured; zsh pipestatus artifact corrected in-log).

## 5. Cleanup verification
- Disposable sim `P12T2-probe` (FE5896A4…): shutdown exit 0, delete exit 0, `simctl list devices | grep -c` → **0** (gone). Pre-existing booted sims untouched.
- No source files modified (`git status` clean outside owned evidence path — verified at finalize).
- No bridge instances touched (R14 n/a — no network attacks this task); live bridge :18790 untouched.
- Probe binaries written to system temp dir only (not committed).

## 6. Commands run (exit codes)
1. `plutil -p build-sim-ud12/.../Info.plist` (artifact freshness) → 0
2. `codesign -d --entitlements :- <app>` → 0 (empty dict noted)
3. `simctl create/boot/bootstatus/install/launch/terminate P12T2-probe` → 0 ×6 (launch PID 35440)
4. `simctl get_app_container … data` + container scans (find/strings/plutil/grep) → 0
5. `simctl shutdown/delete P12T2-probe` → 0 ×2; device-gone grep → 1 (no match = success)
6. `xcrun swiftc … probe_p12t2_pairing_bypass.swift …` → 0; run → 0 (10/10)
7. `xcrun swiftc … p10t2-timecapsule-clock.swift …` → 0; run → 0 (12/12)
8. `swift test --filter EncryptedDiaryStoreTests` → 0 (11/11) ×2 runs
9. `swift test --filter ShamirKeyShardEngineTests` → 0 (16/16) ×2 runs
All with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer` (DEV-1).

## 7. Deviations / blockers
- **None.** No blocked.md needed (R11 not triggered). DEV-1/DEV-3 applied as documented; no new deviations (artifact-reuse freshness verification + empty-entitlements artifact note are observations, not scope changes).
- R13 honored: zero source modifications; F-P12T2-1/2 fix directions handed to P12-T6.
