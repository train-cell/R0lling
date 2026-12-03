# Evidence — P11-T4 · Privacy & data-flow red team

- **Status:** DONE
- **Agent / Role:** sub-agent (RED-TEAM reviewer, R13: findings only, no fixes)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, security_reviewer, security_scan, deep_code_analysis, doubt-driven-development]
- **Owned Paths Touched:** docs/merge-evidence/P11-T4/** ONLY (R12). Zero source files modified (R13).
- **Commit Hash (local):** N/A (R1 — no commits by sub-agents)

## Contract (plan §8 P11-T4)
9 checks: logs (token/transcripts), app-switcher screenshots, pasteboard, plaintext backups,
Obsidian export, AI payloads, crash reports, temp files, file protection classes.
Method: static read + fresh probes in this dir (compiled against pre-built libs per P7-T4/P10-T2
pattern; disposable bridge/mock-Hermes on :1880x with dummy tokens, killed after). Verdict per
check: clean / finding+severity / documented-by-design-risk. Existing mitigations/tests cited first.

## Gates
- **G1 Contract:** pass (README IN_PROGRESS from interrupted run, kept; finalized here)
- **G2 TDD:** n/a (red-team review task — no production code changes)
- **G3 Regression:** n/a for red team (no source delta); suite state 870/870 green at dispatch
- **G4 Independent:** pass — 3 checks re-run fresh with different probes (`g4-independent.log`):
  AI payloads (fresh fixtures/ports/verifier), logs/transcripts (fresh ports/token/marker +
  success path), temp files (instance-isolated set-diff; run-1 confounded FAIL preserved + diagnosed)
- **G5 Adversarial:** n/a (this task IS the adversarial review)

## 9-Check Verdict Table

| # | Check | Verdict | Evidence |
|---|---|---|---|
| 1 | Logs (token/transcripts) | **FINDING F-P11T4-1 (Low)** transcripts in bridge stderr; token CLEAN | `p11t4-probe-a-output.log` [10-12], `p11t4-probe-a2-output.log` [8-9], `p11t4-g4-log-output.log` [9-12] (3× repro); app-side os_log discipline: `CaptureLifecycle.swift:71-74` (redactedLogString scheme://host only), errors `.private`, `VisionBridgePairing.swift:195-215` (host/port public — not credentials) |
| 2 | App-switcher screenshots | **documented-by-design-risk (Low)** — iOS platform limitation | Static: no suppression API exists on iOS (unlike Android FLAG_SECURE); snapshot = last rendered frame. Partial mitigation: `StrategicVaultHubView.swift:132-137` locks+clears vault on non-active phase; `R0llingApp.swift:87-92` scenePhase → honest pause/resume. Journal/assistant screens remain rendered. VM probe of the actual switcher snapshot NOT feasible headless (no simctl API; taps blocked — DEV-10/P5-T3 precedent) — honest substitution, nothing faked |
| 3 | Pasteboard | **clean** (verified by static audit) | Exactly 3 write sites, ALL user-initiated: `CaptureSessionViewModel.swift:288` (copyCodeToClipboard — detected code), `CreativeStudioHubView.swift:153` (Αντιγραφή Μορφοποίησης button), `TodayShareComposerView.swift:490` (share-card PNG). **Zero read sites** (no paste detection). Pairing token never touches pasteboard (Keychain-only: README §3, `CaptureSettingsStore.swift:73-85`) |
| 4 | Plaintext backups | **documented-by-design-risk (Low)** + F-P7T4-1 cited | Main journal `journal_v1.json` (ApplicationSupport): plaintext JSON, CUFA protection (`JSONFileStorageService.swift:38-55`), NO backup exclusion → in device backups. Vault `EncryptedDiaryStore`: AES-GCM + Keychain `WhenUnlockedThisDeviceOnly` (`VaultCryptography.swift:33`) + `isExcludedFromBackup=true` (`EncryptedDiaryStore.swift:584`). Media (Documents/R0lling/Media): CUFA, no app-layer encryption, backed up. Backup bundles: tempDir+CUFA (`BackupRestoreEngine.swift:63-74`) + removed after export both paths (`AppState.swift:1110-1120` finishBackupExport). F-P7T4-1 (P7-T4): manifest v1 has byteSize but no per-file hashes → same-size corruption undetectable (documented scope limit) |
| 5 | Obsidian export | **documented-by-design** (feature purpose; opt-in) | `AppState.swift:1044-1058` exportEntryToObsidianIfConfigured — automatic per-entry ONLY when user configured a vault (opt-in by configuration). Plaintext markdown daily notes + attachment copies to user-selected security-scoped dir (`ObsidianVaultBridge.swift:319+`); conflict sidecars + hash tracking prevent silent overwrite (`:349-380`). No telemetry; vault is user's own directory. Data-flow note: content leaves sandbox by design |
| 6 | AI payloads | **verified-mitigated** (app path) + **documented-by-design-risk (Low/Info)** bridge path | App→Hermes: G4-1 fresh wire capture 9/9 PII classes ABSENT byte-level + [REDACTED] present + by-design residual intact (`p11t4-g4-verify-output.log`); P8-T2 640-byte capture + 17 tests pin the chain (`OutboundPIIRedactor` on every builder text field). AFM gate algorithm independently re-verified this run (published AADE algorithm = powers-of-two weights, (sum%11)%10; example 090000045 ✓ — web search). **Run1 "LEAK 123456780" RESOLVED = fixture bug** (checksum-INVALID AFM used as valid; wrong weights in probe comment) — not a product defect; bare-AFM redaction is checksum-gated by design (P8-T2 honest table). Bridge→Hermes: raw unredacted text (no redactor in bridge/) — loopback-local only; F-P11T4-3 |
| 7 | Crash reports | **clean / verified-mitigated** | No third-party crash SDK (no Sentry/Crashlytics/Bugsnag/PLCrash in Package.swift/Apps). P6-T1: `~/Library/Logs/DiagnosticReports` scan → pre-gate crash found+root-caused (Wearables.shared fatal), report preserved R7-scanned clean (0 hits), post-gate none. P10-T3: 0 crashes. App os_log: errors `.private`, pairing/DAT URIs redacted to scheme://host (`CaptureLifecycle.swift:71-74`). Platform note: iOS system .ips may contain memory fragments — standard OS behavior, user-controlled (Analytics settings) |
| 8 | Temp files | **clean-with-findings**: posture PASS (fresh proof); F-P11T4-2 (Low, evidence flaw); F-1 cited | Bridge: mkdtemp+chmod 0700 (`server.py:449-450`), rmtree on graceful shutdown (`:518`) — G4-3 set-diff PROVEN (run-1 confounded FAIL preserved+diagnosed: `p11t4-g4-temp-output-run1-confounded.log`); STT tmp audio unlink in finally (`:1142-1150` static). F-1 (P11-T2 Medium): expired-/files GC orphans TTS WAVs — already found, not double-counted. SIGKILL/crash → whole dir orphaned (OS-inherent; macOS daily periodic reclaims user-temp >3d). 4 host orphans observed from earlier killed instances + live-bridge dir (by-design while running). App-side temporaryDirectory uses sandboxed+non-backed-up (static citation; no VM runtime probe — headless constraint) |
| 9 | File protection classes | **verified-mitigated** + documented design note (Low/Info) | `R0llingFileProtection.swift`: `completeUntilFirstUserAuthentication` (CUFA) applied to media (`MediaStorageService.swift:153,238-239,286`), backup bundles (`BackupRestoreEngine.swift:66,74,117,143,352-369`), journal JSON (`JSONFileStorageService.swift:55,93`); atomic writes use `.completeFileProtectionUntilFirstUserAuthentication` on iOS. No NSFileProtectionComplete anywhere; no data-protection entitlement (only HealthKit — CUFA needs none). Keychain: ThisDeviceOnly classes (`KeychainSecretStore.swift:36`, `VaultCryptography.swift:33`, `CaptureSettingsStore.swift:85`). CUFA-not-Complete tradeoff (background capture needs file access while locked) documented in code docstring: "OS-managed encryption at rest, not app-level encryption or biometric access control" |

## Findings (severity + repro + suggested fix — NOT applied, R13)

### F-P11T4-1 · Low — bridge stderr logs user transcript text (incl. PII)
- **What:** `server.py:1159` "Turn start" logs `text=%r` with `user_text[:80]` — every turn's
  leading text (may contain emails/phones/names) lands in bridge stderr.
- **Repro:** 3× independent: probe A (`p11t4-probe-a-output.log` [10]: marker+synthetic email in
  log line), A2, G4-2 (`p11t4-g4-log-output.log` [9]: fresh ports/token/marker, line quoted).
- **Context:** production launch = `bash run.sh` foreground → stderr to terminal (local only,
  user's own machine/utterances). Token itself NEVER logged (0 hits ×3 runs; startup prints
  "Token: [configured]"). Escalates to Medium iff stderr is redirected to a collected/shipped log.
- **Suggested fix (NOT applied):** truncate or hash text in the Turn-start line, or gate full-text
  logging behind an explicit `--debug-text` flag; keep id/source/img_kb metadata.

### F-P11T4-2 · Low (evidence-quality) — run1 probe A cleanup verification was a false negative
- **What:** interrupted-run `p11t4_log_probe.py` step [9] globbed `/tmp` + `/private/tmp` only,
  but bridge temp dirs live in `$TMPDIR` (`/var/folders/...`) → its "NONE (rmtree cleanup
  verified)" claim checked the wrong location. Run1's temp-cleanup proof is invalid as saved.
- **Repro:** G4-3 run-1 host-wide scan found 5 dirs incl. probe A's old `3p2o1crq`
  (`p11t4-g4-temp-output-run1-confounded.log`); stat mtimes prove they predate G4 runs.
- **Resolution:** G4-3 fixed probe (before/after set-diff on $TMPDIR) PROVES graceful-shutdown
  rmtree works (exit 0, `p11t4-g4-temp-output.log`). Product behavior correct; only the old
  evidence was flawed. Noted for P11-T6 aggregator: do not cite probe A step [9] as cleanup proof.
- **Suggested fix (NOT applied):** none needed for product; evidence corrected in this task.

### F-P11T4-3 · Low/Info (documented-by-design-risk) — bridge→Hermes sends unredacted text
- **What:** `bridge/server.py _call_hermes_stream` sends raw `user_text` (no OutboundPIIRedactor
  equivalent in bridge/). Loopback-local by default (user's own Hermes/oMLX on same Mac) → PII
  stays on-device. README: "Hermes is a configurable gateway, not an enforced air-gap" — if a user
  points Hermes at a REMOTE gateway, unredacted text egresses without app-side redaction.
- **Repro:** static (`rg redact bridge/*.py` → zero hits; payload dict at `_call_hermes_stream`).
  P8-T2 explicitly flagged "WS-frame redaction … for the Transport owner, not silently claimed".
- **Suggested fix (NOT applied):** document in MERGE_THREAT_MODEL that remote-Hermes config
  bypasses app-side redaction; optionally add bridge-side redaction or a loud warning when
  hermes_url is non-loopback.

### F-P11T4-4 · Low (documented-by-design-risk) — app-switcher snapshot shows last rendered UI
- **What:** iOS provides no API to suppress/blur the app-switcher snapshot; journal list and
  assistant conversation remain visible in it after backgrounding.
- **Evidence:** static audit (no masking code; scenePhase handlers only pause/resume streams);
  platform limitation documented. Partial mitigation: vault screen locks on background
  (`StrategicVaultHubView.swift:132-137`). VM probe of the real snapshot infeasible headless
  (DEV-10 precedent) — labeled, not faked.
- **Suggested fix (NOT applied):** optional privacy overlay on `.background` phase for sensitive
  screens, or explicit user-documentation; snapshot storage is local-only (SpringBoard).

### F-P11T4-5 · Low (documented-by-design-risk) — main journal + media plaintext in device backups
- **What:** `journal_v1.json` (plaintext JSON) and media files carry OS CUFA protection only and
  are included in iCloud/Finder backups by default. Vault feature is the encrypted+excluded path.
- **Evidence:** static (check 4 row). R0llingFileProtection docstring documents the OS-managed-only
  design; Apple encrypts backups at rest (server-side) and Finder backups optionally user-passphrase.
- **Suggested fix (NOT applied):** optional per-user "exclude journal/media from backup" toggle, or
  extend the vault's app-layer encryption to the main journal; weigh against restore UX (R8).

### Handed-off context (no new finding)
- **F-P11T3-2** (/activity retains turn transcripts user_text[:200]+reply_text[:300]): in-memory
  ring, process-lifetime, auth-gated — 401 unauth confirmed ×3 runs (probe A [5], A2 [6], G4-2 [7]).
  → documented-by-design-risk (Low/Info): ephemeral + localhost + Bearer-gated.
- **F-P7T4-1** (backup manifest hash scope limit): cited in check 4; P7-T4 documented.
- **F-1** (P11-T2 Medium, orphaned ephemeral TTS WAVs via expired-/files GC): cited in check 8;
  distinct from this task's SIGKILL-orphan observation (OS-inherent).

## Verified-mitigated list
1. Bridge token never in logs/stderr (3 fresh runs, 0 hits incl. wrong-token) — checks 1/6
2. App-side os_log: private-by-default + redactedLogString for pairing/DAT URIs — check 1/7
3. Pasteboard: zero automatic writes, zero reads; token Keychain-only — check 3
4. Vault: AES-GCM + ThisDeviceOnly Keychain + backup-excluded — check 4/9
5. AI outbound chain: redactor on every builder field, context OFF-by-default + cap-5
   (P8-T2 17 tests + 640-byte wire proof) + G4-1 fresh 9/9 byte-level — check 6
6. AFM gate matches published AADE algorithm (independently re-verified this run) — check 6
7. No third-party crash SDK; P6-T1/P10-T3 crash scans clean; os_log discipline — check 7
8. Bridge temp dir 0700 + graceful rmtree (G4-3 set-diff proof) + STT tmp unlink — check 8
9. CUFA file protection on journal/media/backup-bundles + ThisDeviceOnly Keychain classes — check 9
10. Backup bundle lifecycle: temp+CUFA, removed after export (success AND cancel) — check 4

## Commands Run (exit codes)
1. `xcrun swiftc -parse-as-library … p11t4_g4_payload_probe.swift -o p11t4_g4_payload_probe`
   (DEVELOPER_DIR per DEV-1; libs from .build-p10t2/out/Products/Debug, mtime-verified newer than
   OutboundPIIRedactor.swift last change) → **exit 0** (`p11t4-g4-compile.log`)
2. `./p11t4_g4_payload_probe` (logging proxy 127.0.0.1:18807, dummy token) → **exit 0**
3. `python3 p11t4_g4_verify_capture.py p11t4-g4-captured-payload.json` → **exit 0** (PASS 9/9+residual)
4. `python3 p11t4_g4_log_probe.py` (bridge :18808 + mock Hermes :18809) → **exit 0**
5. `python3 p11t4_g4_temp_probe.py` run-1 (host-wide scan) → **exit 2** (confounded — preserved);
   run-2 (set-diff fix, iteration 1/3) → **exit 0** (PASS)
6. `lsof -i :18807/:18808/:18809/:18810` post-runs → no listeners; `pgrep -f "server.py --port 188"`
   → none remain; live :18790 (PID 935) untouched throughout
7. `sed -i '' 's/192\.168\.1\.158/[REDACTED-IP]/g'` on 3 P11-T4 stderr logs (R7) → **exit 0**
   (0 remaining hits verified); prior-task evidence files with LAN IPs flagged for orchestrator R17
8. Static audits: `rg` pasteboard/backup/protection/logger/crash/Obsidian surfaces (cited inline)

## Notes / Deviations
- DEV-1 applies: swiftc with DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer
- DEV-3 applies: VM-only — no physical device touched; app-switcher snapshot probe documented as
  infeasible headless (never false-passed); all runtime probes are host-local disposable instances
- R14: disposable ports :18807-:18810 only, dummy tokens; live bridge :18790 (PID 935) NEVER contacted
- R7: dummy tokens redacted in outputs; host LAN IP redacted in all P11-T4 stderr logs this task.
  NOTE for orchestrator: prior-task evidence (P2-T1, P4-T4, P5-T2/T3) also contains host LAN IPs —
  R17 leak gate should catch at any future push.
- R13: findings only — zero source/evidence-outside-owned-path modifications; suggested fixes NOT applied
- Run1 (interrupted) artifacts audited: probes A/A2 outputs valid and reused; probe B run1 capture
  preserved (`p11t4-capture-run1-invalidafm.json`) with fixture-bug resolution documented in check 6;
  probe A step [9] evidence flaw documented as F-P11T4-2.
- G4 correction iterations: 1 of max 3 (temp probe confounding → set-diff fix). No blockers (R11 n/a).