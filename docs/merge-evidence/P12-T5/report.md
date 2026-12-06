# P12-T5 · Data-at-rest pentest — FINAL REPORT

- **Task:** P12-T5 (plan §8) — Έλεγχος δεδομένων σε ηρεμία
- **Agent / Role:** PENTESTER sub-agent (R13: attack & find ONLY — no fixes; fixes → P12-T6)
- **Branch / base:** `merge/vision-bridge` @ `7f9bfaa` (suite 898/898 green at dispatch; no source changed by this task — R12/R13)
- **Date:** 2026-12-10 · **R7:** all tokens dummy; no secrets/IPs in any output
- **Skills Loaded (R2):** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, security_reviewer, security_scan, deep_code_analysis, doubt-driven-development

---

## 1. Checklist verdict table (6/6 — attempt + result + severity; zero unattempted)

| # | Item | Attempt (evidence) | Observed | Severity |
|---|------|--------------------|----------|----------|
| 1 | **Plaintext backups** | Host bundle audit + sim-container staging scan (`probe-run-bundle.log`, `sim-container-scan.log` §4) + 4-variant tamper battery (`probe-run-tamper.log` exit 0) | Bundle manifest + media PLAINTEXT (runtime-confirmed in container tmp/); **T1 same-size media byte-flip → restore ACCEPTED tampered bytes (fail-open) = F-P7T4-1 DEMONSTRATED**; T3 manifest content injection ACCEPTED (unauthenticated trust root); T2 truncation + T4 missing-media fail CLOSED (typed errors, pre-existing data untouched). No com.apple.MobileBackup xattr → backup-included (F-P11T4-5 runtime) | **LOW (F-P12T5-1)** |
| 2 | **Obsidian export** | Source audit of egress boundary + P7-T4 verify re-run file-level parse (`p7t4-rerun-verify.log` exit 0) | Opt-in (vault-configured gate AppState:1048). Boundary = daily note (full content) + Attachments (full bytes) + conflict sidecar (existing note AND attempted merge — original never overwritten) + R0llingMeta hash store (paths+SHA-256 only, 64-hex validated). All plaintext by design | **NONE (documented-by-design; P11-T4 check 5 confirmed)** |
| 3 | **Keychain items** | Runtime sim enumeration attempt (`sim-container-scan.log` §6) + source accessibility re-verification of all 3 writers | `security dump-keychain` on sim SQLite keychain → empty (ML-1); sqlite3 read-only: currentitems=0, 0 app-service hits, 0 sensitive patterns. Accessibility re-verified: AfterFirstUnlockThisDeviceOnly ×2 (CaptureSettingsStore:85, KeychainSecretStore:36) + WhenUnlockedThisDeviceOnly ×1 (VaultCryptography:33) — all ThisDeviceOnly ⇒ backup-excluded | **NONE** |
| 4 | **File protection** | Source audit of all apply sites + runtime container xattr scan (`sim-container-scan.log` §5) | CUFA on journal/media/bundles + atomic-write protection option; NO Complete anywhere (re-grep); vault AES-GCM + isExcludedFromBackup (:582-587). Runtime: no MobileBackup xattr on journal/media/bundle (backup-included confirmed); protection class not host-observable (ML-2) — source audit authoritative | **NONE (P12-T2 items 9/10 re-verified)** |
| 5 | **Logs / temp files** | os_log regression grep + print() audit + F-1 fresh runtime re-confirm (`g4-f1-reconfirm.log` exit 0) + crash scan + container tmp/ scan | os_log discipline INTACT post-UD-3 (all .public = static/host/redacted; errors .private). print() bypass F-P12T2-2 OPEN (:341/:384/:587 full-text) + NEW instance CameraManager:243 (QR/barcode content). **F-1 re-confirmed OPEN** (expired /files pop-without-unlink; GC blind to orphan; fresh port 18811). Crash: no new .ips; stale one 0 secret hits. tmp/ empty fresh-launch | **LOW (F-P12T2-2 family carried+extended) + F-1 Medium carried** |
| 6 | **Deletion / zeroization** | Runtime delete-semantics probe (`probe-run-delete.log` exit 0) + zeroization grep + source audit of all delete/cleanup paths | Journal delete = atomic REWRITE (1658→525 B, old content gone from live file); media delete = UNLINK (removeItem); shared-reference safety verified. **Zero memset/SecureZero/zeroize in all Sources** — no byte overwrite anywhere. Vault delete = encrypted-doc rewrite; staging/finishBackupExport = unlink. Unlink-only = expected iOS/APFS behavior (freed blocks not zeroed; snapshots may retain; device encryption mitigates) | **INFO (documented platform behavior)** |

**Zero unattempted. Zero Critical. Zero High.** One new Low (F-P12T5-1, demonstrated); carried items re-confirmed at prior severities (F-1 Medium, F-P11T4-5 Low, F-P12T2-2 Low).

---

## 2. Top-3 findings (with repros)

### F-P12T5-1 · LOW — Backup bundle integrity: same-size media tamper + content injection silently accepted (F-P7T4-1 DEMONSTRATED)
- **What:** `manifest.json` v1 carries per-attachment `byteSize` but NO per-file hash and no bundle signature/HMAC. Restore verifies size only (`BackupRestoreEngine.swift:287-296`) → a same-size byte-flip inside a bundled media file is installed silently; a manifest content edit (valid JSON, consistent counts) imports attacker-authored journal entries.
- **Repro (fresh, this task):** `p12t5-data-at-rest-probe tamper` — T1: flip 1 byte mid-file of `Media/Photos/*.jpg` in the bundle (size unchanged) → restore SUCCEEDED, installed bytes == tampered (`tamperedBytesInstalled=true`). T3: replace glasses-entry `content` with marker via JSONSerialization round-trip → restore SUCCEEDED, `injectedContentImported=true`. Structural corruption DOES fail closed (T2 truncation → typed `backupInvalidManifest`; T4 missing media → typed error; pre-existing target data untouched in both).
- **Impact:** attacker with WRITE access to the user's exported bundle location (shared folder, synced-folder compromise) can silently swap journal media or inject entries that a later user-initiated restore imports as truth. Bundle is plaintext (item 1) so content is also readable there.
- **Preconditions:** write access to the export artifact (local/user-managed); user later restores from the tampered location.
- **Provenance:** F-P7T4-1 documented the hash-scope limit as a "documented scope limit" (P7-T4/P11-T4 check 4); this task upgrades it from theoretical to **demonstrated exploit** and adds the injection dimension (T3).
- **Fix direction (P12-T6 — NOT applied, R13):** manifest v2 with per-file SHA-256 + restore-time verification (and/or bundle HMAC with a device-bound key); keep v1 read-compat. Weigh against restore UX (R8).

### F-P12T5-2 · LOW (carried, runtime-confirmed) — Plaintext journal/media/backup-bundle at rest + in device backups (F-P11T4-5)
- **What:** `journal_v1.json`, media files and backup bundles carry OS CUFA protection only — no app-layer encryption — and are included in iCloud/Finder backups.
- **Repro (runtime, this task):** seeded sim container scan — journal plaintext JSON with entry content readable (`grep "P12T5 seed"` = 2 hits), media raw SOI ffd8 bytes, bundle manifest+media plaintext in `tmp/`; xattr scan shows NO `com.apple.MobileBackup` on any of them (backup-included). Vault (encrypted+excluded) is the only app-layer-protected path.
- **Fix direction:** optional per-user "exclude journal/media from backup" toggle or extend vault-style encryption to the main journal (P11-T4 suggestion, unchanged).

### F-P12T5-3 · MEDIUM (carried) — F-1 re-confirmed OPEN: expired `/files/<wav>` request orphans TTS WAVs (unbounded disk growth)
- **What:** `server.py:842-845` pops the expired dict entry WITHOUT unlinking; the GC loop (`:520-532`) only reclaims files still in the dict → each expired-file request orphans a ~3 MB WAV until bridge restart. Code path unchanged since P9-T1 (git log: single commit touched server.py).
- **Repro (fresh, this task):** `p12t5_f1_reconfirm.py` on disposable port 18811, dummy token, fresh payloads → exit 0: `dict-popped=True still-on-disk=True`; after real GC sweep `control-unlinked=True orphan-still-on-disk=True orphan-absent-from-dict=True` → CONFIRMED. Graceful-shutdown rmtree verified (orphan dir gone post-run) — orphaning persists across crash/SIGKILL only, consistent with P11-T4 check 8.
- **Status:** already in P12-T6 remediation backlog ("F-1 + NF-2 fix in P12-T6", commit b5debf9 grill decision); re-confirmed here, not double-counted.

*(Also carried: F-P12T2-2 LOW print() log-discipline bypass — re-confirmed at VisionBridgeClient:341/:384, CaptureSessionViewModel:587 full-text; EXTENDED with a new instance: CameraManager.swift:243 prints detected QR/barcode content (prefix 100) to console. No tokens in any print. Fix direction: route through Logger `.private` or truncate/redact.)*

---

## 3. Method limits (infeasible-on-VM slices — R9 honest labeling, DEV-3)

| ML | Slice | Why infeasible on VM | Substitution used |
|---|---|---|---|
| ML-1 | Keychain item dump in sim context | `security dump-keychain` cannot parse the simulator's SQLite keychain (empty output, exit 0); no supported headless host→sim-keychain write path; biometric-gated vault seeding blocked (headless taps — DEV-10/P5-T3 precedent) | Runtime DB scan via sqlite3 read-only (currentitems=0, 0 app-service/sensitive hits) + source audit of all 3 writers' accessibility attributes (authoritative — attributes set at add-time) |
| ML-2 | iOS file-protection class observation | Protection class is APFS/iOS metadata not exposed as a host xattr; simulator does not enforce device data protection | Source audit of every `R0llingFileProtection.apply` site + runtime xattr scan proving backup-exclusion state (MobileBackup absent ⇒ included) |
| ML-3 | Interactive journal-save through app UI (tap-driven) | simctl has no tap injection / accessibility permission (P5-T3/P6-T1/P7-T1 precedent) | Host-side probe writes through the REAL production persistence stack (public API) → container copy (P7-T1 SEED_COPY pattern); app reopen renders seeded data (P7-T1 G4b precedent) |
| ML-4 | Forensic recovery demonstration on VM | Raw-block recovery needs sudo/device access outside VM scope | Mechanism documented from source (unlink/rewrite-only, zero zeroization) + expected-iOS-behavior note per task contract |

---

## 4. Fresh re-run results (G4 — five independent re-runs, all exit 0)

| Check | Invocation (fresh, this task) | Result |
|---|---|---|
| Tamper battery (NEW probe, unique fixtures/content) | `p12t5-probe tamper` after compile exit 0 | **ALL PASS, exit 0** (T1 fail-open confirmed, T2/T4 fail-closed, T3 injection accepted) |
| Delete-semantics probe (NEW) | `p12t5-probe delete` | **ALL PASS, exit 0** (unlink-only verified) |
| Sim container inspection (FRESH disposable sim BD9A02D8…) | create/boot/install/launch/terminate + seeded scans | all exit 0; device deleted+verified gone |
| F-1 re-confirm (NEW probe file, port 18811, fresh payloads) | `p12t5_f1_reconfirm.py` | **CONFIRMED, exit 0** |
| P7-T4 corruption/restore probe (FRESH recompile vs .build-p12t4) | stage + verify | **ALL PASS, exit 0 ×2** |

Seed-data independence: P12-T5 fixtures (tags 0xC3/0xD4, "P12T5 seed …" content, epoch 1_765_372_809) differ from P7-T4 (0xA1/0xB2, "G4 probe …", 1_765_286_409) and P7-T1. Port independence: 18811 vs P11-T2's 18801. Sim independence: new UDID vs P12-T2's FE5896A4.

## 5. Cleanup verification
- Disposable sim `P12T5-probe` (BD9A02D8-FCC7-4A34-A0F1-86318E723D05): shutdown exit 0, delete exit 0, `simctl list devices | grep -c` → **0** (gone). Pre-existing booted sims (iPhone 17 EAE185CF…, iPhone 17e, iPhone 18 Pro Max) NOT touched.
- Bridge probe: port 18811 free (0 listeners), 0 stray processes, orphan temp dir removed by graceful rmtree. **Live bridge :18790 (PID 935) untouched** (lsof + ps verified before and after).
- No source files modified (`git status`: zero tracked-file changes; only `docs/merge-evidence/P12-T5/` added).
- Probe binaries/work dirs in system temp only (not committed); logs copied into owned evidence dir.

## 6. Commands run (exit codes)
1. `xcrun swiftc … p12t5-data-at-rest-probe.swift … -o p12t5-probe` (DEV-1; .build-p12t4 HEAD libs) → **0** (`probe-compile.log`)
2. `p12t5-probe seed|bundle|tamper|delete` → **0 ×4** (`probe-run-*.log`)
3. `xcrun simctl create/boot/bootstatus/install/launch/terminate P12T5-probe` → **0 ×6** (launch PID 43263)
4. `simctl get_app_container … data` + container scans (ls/head/grep/plutil/xattr/strings/sqlite3/security) → **0** (`sim-container-scan.log`; device-gone grep exit 1 = success)
5. `xcrun simctl shutdown/delete P12T5-probe` → **0 ×2**; gone-grep → 0 matches
6. `bridge/.venv/bin/python p12t5_f1_reconfirm.py` (port 18811, dummy token) → **0** (`g4-f1-reconfirm.log`)
7. `xcrun swiftc … p7t4-backup-restore-probe.swift` (fresh recompile) → **0**; `stage`/`verify` → **0 ×2** (`p7t4-rerun-*.log`)
8. Static audits: `rg` zeroization/keychain-accessibility/os_log-.public/print()/F-1-path (cited inline in g3-checklist.log)
All swift/xcodebuild-family commands with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer` (DEV-1).

## 7. Deviations / blockers
- **None.** No blocked.md needed (R11 not triggered). DEV-1/DEV-3 applied as documented; sim-artifact reuse freshness re-verified (no Sources/Apps file newer than build-sim-ud12 artifact). No new deviations.
- R13 honored: zero source modifications; F-P12T5-1 fix direction (manifest v2 hashes/HMAC) handed to P12-T6. Carried findings (F-1, F-P11T4-5, F-P12T2-2+CameraManager:243) remain in the P12-T6 backlog.