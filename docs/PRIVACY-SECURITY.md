# Rolling — Privacy & Security

What leaves the device, what stays local, how secrets are stored, and the known limits.
Companion docs: [SETUP.md](SETUP.md), [ATTRIBUTION.md](ATTRIBUTION.md),
[PUBLIC-REPO-DECISION.md](PUBLIC-REPO-DECISION.md), [SETUP_AI_HERMES.md](SETUP_AI_HERMES.md).
Deeper merge-phase analysis: [MERGE_THREAT_MODEL.md](MERGE_THREAT_MODEL.md).

## 1. Data model at a glance

Rolling is **local-first**. The journal, media, health reads and encrypted stores live on
the device. Network egress happens only on explicit user action (AI requests, exports) or
through the optional capture path to a bridge **you** run on your own machine.

## 2. What stays local

| Data | Storage | Notes |
|---|---|---|
| Journal entries, media references | Local JSON + sandboxed media files | Apple file protection until first unlock after restart; OS-managed, not app-level encryption |
| Imported/restored media bytes | App sandbox | Source basename kept for display; bytes use generated sandbox names |
| HealthKit / Fitness / Sleep data | Read from Apple Health on-device | Optional quantities only; no fabrication; readings are displayed, not uploaded by the app itself |
| Private diary, future letterbox, decision journal | AES-GCM encrypted local stores | Device-bound Keychain key; store APIs require a post-`LocalAuthentication` capability, revoked on lock; excluded from OS backups (no recovery on device loss); the Keychain item is not itself biometry-bound or Secure Enclave-backed |
| Vault helper key material | Device-bound Keychain key (AES-GCM) | Not Secure Enclave AES; does not encrypt the journal or backups |
| Shamir key shards (2-of-3) | Authenticated shares, Core API | No share-delivery UI yet; no independent security audit; secure zeroization unavailable |
| Tasks, focus history, scratchpad, stopwatch state | UserDefaults / local journal | Scratchpad writes journal entries |
| AI credentials (Hermes/Direct keys) | Keychain (`KeychainSecretStore`) | Never in UserDefaults; Base URLs with userinfo/query are rejected on save |
| Bridge channel token (pairing) | Keychain, service `com.personal.r0lling.capture` | Written only through the secrets seam; never logged, never part of any error/reason string |
| Bridge server token (Mac side) | `VISION_BRIDGE_TOKEN` env or `~/.config/vision-bridge/token` (0600, auto-created 256-bit) | Hermes key: `API_SERVER_KEY` or `~/.hermes/.env` |

## 3. What leaves the device

### 3.1 AI provider requests (user-triggered)

- Routing: **Hermes gateway (primary)** or **Direct cloud API** (HTTPS-only for Direct),
  per your AI settings ([SETUP_AI_HERMES.md](SETUP_AI_HERMES.md)). Hermes is a configurable
  gateway, **not** an enforced air gap — a local Hermes host is a network service.
- Journal context and Agent memory are **OFF by default**; when enabled, at most the five
  most recent entries are sent. Optional note location is sent only with its separate opt-in.
- **PII redaction** runs on every outbound text field (prompts, system text, memory,
  journal content, locations, vision prompt text): common email patterns, mod-97-checksum
  valid IBANs, Luhn-valid payment cards, US SSNs, contextual Greek AFM (official check
  digit), and phone numbers. This is best-effort pattern scrubbing: image pixels are not
  inspected, names and free-form addresses are not inferred, and complete PII removal is
  not guaranteed.
- Imported images are decoded and converted to JPEG **without original metadata** before
  transmission. Caps: 10 MiB JSON body (Direct and Hermes), 7 MiB aggregate JPEG for vision
  input. No cumulative outbound-traffic counter or firewall enforcement exists.
- User-facing errors carry HTTP status only — no raw bodies or tokens (SEC-005).

### 3.2 Capture path (assistant + glasses/camera capture)

When you use the assistant with a paired bridge:

- **App → bridge:** WebSocket/HTTP on your LAN (or tailnet) with a Bearer token. Default
  configuration is **plaintext** (`ws://`/`http://`) unless the host is a `.ts.net` name,
  port 443, or you enable the TLS toggle — see limitation L1 below.
- **Bridge → Hermes:** loopback by default (`http://127.0.0.1:8642`); the bridge proxies
  the turn pipeline (STT → Hermes SSE streaming → TTS) with a hard total timeout.
- **WS frame boundary (documented, not silently claimed):** user-typed text and snap
  requests travel app → bridge **without** the app-side outbound redactor (that redactor
  guards the app's AI request builder). Voice audio goes app → bridge for server-side STT;
  transcripts return to the app for display. Capture transcripts that reach outbound AI
  text (via journal entries or quoted prompts) **are** redacted at the app builder —
  pinned by tests and a wire-level probe (merge task P8-T2). WS-frame redaction is flagged
  for the Transport layer owner.
- Frames/photos from glasses or the iPhone camera are sent to the bridge only as part of
  an explicit capture/ask action; there is no continuous cloud stream.

### 3.3 Exports and backups (user-granted destinations)

- **Obsidian export:** Markdown + attachment copies to a user-picked, security-scoped
  folder; conflict sidecars on collision. Plaintext at the application level; the selected
  Files provider's protection policy applies to the destination.
- **Backup/restore:** `.r0backup` bundles (manifest JSON + media copies, optional Agent
  memory) created in `temporaryDirectory` with Data Protection and written to a
  user-picked destination. **Plaintext by design** (no app-level encryption/passphrase) —
  tracked as finding F-KN-9; a cloud-synced destination inherits that provider's policy.

## 4. Permissions table

Every permission-relevant key in `Apps/R0llingApp/Info.plist`, with purpose. Usage strings
are shown by their English summary; the on-device strings are in Greek (default localization
`el`).

### 4.1 Usage descriptions (`NS*UsageDescription`)

| Key | Purpose (as declared) |
|---|---|
| `NSCameraUsageDescription` | Camera capture. The declared string states camera capture is not available in this build; the merged capture layer (`RollingCaptureKit/Camera`) provides the iPhone camera source for assistant snaps |
| `NSMicrophoneUsageDescription` | Voice notes and assistant voice input; the original audio is kept locally only if you enable that setting. No audio is recorded for clips |
| `NSSpeechRecognitionUsageDescription` | Speech-to-text for automatic journal capture (Apple speech recognition path) |
| `NSPhotoLibraryUsageDescription` | Attach photos and videos from the library to the journal |
| `NSPhotoLibraryAddUsageDescription` | Declared as "saving to the Photos library is not available in this build" |
| `NSBluetoothAlwaysUsageDescription` | Meta DAT glasses discovery/connection. The declared string notes live connection is still under implementation; the merged repo carries the live DAT adapter path (source-verified, device validation pending under the VM-only testing policy) |
| `NSBluetoothPeripheralUsageDescription` | Same purpose as above (peripheral role, iOS 13- style companion key) |
| `NSLocalNetworkUsageDescription` | Connect to the local Hermes assistant and, when Meta DAT is configured, to the glasses over the local network |
| `NSFaceIDUsageDescription` | Unlock the private (encrypted) preview with biometric authentication |
| `NSHealthShareUsageDescription` | Display optional Apple Health readings: HRV, resting heart rate, sleep respiratory rate, blood oxygen, body temperature, sleep stages, workouts |
| `NSHealthUpdateUsageDescription` | Declared as "writing data to Apple Health is not available in this build" (read-only) |

### 4.2 Background modes (`UIBackgroundModes`)

| Mode | Declared? | Notes |
|---|---|---|
| `bluetooth-central` | Yes | DAT/glasses BLE |
| `bluetooth-peripheral` | Yes | DAT/glasses BLE peripheral role |
| `external-accessory` | Yes | With `UISupportedExternalAccessoryProtocols` = `com.meta.ar.wearable` |
| `audio` | **No — OPEN-BY-POLICY** | User decision 2026-12-09 ([MERGE_UI_DECISIONS.md](MERGE_UI_DECISIONS.md) §6 Decision 2): added only when a background voice/session flow becomes a defined feature. App policy is honest-pause on background/lock (no background-audio continuation exists) |
| `processing` | **No — OPEN-BY-POLICY** | Same decision; no `BGTask`/`BGProcessingTask` consumer exists in either codebase |

The two `plist_bgmode` parity gaps against the upstream Vision Bridge plist stay open
**by policy** with this written justification; they do not block phase closes.

### 4.3 URL schemes and app queries

| Key | Value | Purpose |
|---|---|---|
| `CFBundleURLSchemes` | `com.personal.r0lling` | App-link / DAT registration callback scheme (`metaWearablesAction`) |
| `CFBundleURLSchemes` | `visionbridge` | One-tap bridge pairing (`visionbridge://pair?host=…&port=…&token=…`); host allowlist + Keychain-only token storage enforced in `RollingCaptureKit/Transport` |
| `LSApplicationQueriesSchemes` | `fb-viewapp` | Whitelist for the MWDAT SDK's Meta AI app deep-link queries (non-permissional; allows the query only) |

### 4.4 Other declared configuration

| Key | Value | Purpose |
|---|---|---|
| `NSBonjourServices` | `_bonjour._tcp` | Local network service discovery declaration |
| `NSAppTransportSecurity` → `NSAllowsLocalNetworking` | `true` | Allows cleartext local-network traffic (bridge/LAN); public internet still requires ATS-compliant TLS |
| `MWDAT` block | `AppLinkURLScheme`, `MetaAppID`, `ClientToken`, `TeamID`, `Analytics.OptOut=true` | DAT SDK configuration; `MetaAppID=0`/empty token are Developer Mode scaffolding — production values come from your Meta Developer Center project (see [SETUP.md](SETUP.md) §3). Analytics + crash reporting opted out |
| `UTExportedTypeDeclarations` | `com.personal.r0lling.backup-bundle` (`.r0backup`) | Backup bundle document type for the Files picker |

## 5. Token & secret storage summary

| Secret | Where it lives | Never |
|---|---|---|
| Bridge channel token (iPhone) | Keychain service `com.personal.r0lling.capture` | In UserDefaults, settings JSON, logs, error strings, pairing URLs after validation |
| AI provider keys (iPhone) | Keychain (`KeychainSecretStore`) | In UserDefaults or Base URLs (userinfo/query rejected on save) |
| Bridge Bearer token (Mac) | `VISION_BRIDGE_TOKEN` env or `~/.config/vision-bridge/token` (0600); optional TTL/rotation via `--token-ttl` (P12-T6) | In the repo, logs or evidence files (access-log `?token=` values are redacted — P12-T6 F-6) |
| Backup manifest integrity key (P12-T6) | Keychain service `com.personal.r0lling.backup` (ThisDeviceOnly, 256-bit) | In the bundle, logs or backups (device-bound by design; loss → old v2 bundles fail closed) |
| Hermes API key (Mac) | `API_SERVER_KEY` env or `~/.hermes/.env` | In the repo |
| Meta DAT client token | Your Meta Developer Center project → local `Info.plist` (uncommitted) | In any committed file |

Bridge-side hardening (source-verified): constant-time Bearer comparison, rate limiting
(12 failures/60 s per IP; a client presenting the CORRECT token is never locked out —
P12-T6 F-3), `/token` loopback-only with reverse-proxy-header rejection and DNS-rebinding
protection, WebSocket Origin check before auth (loopback Origins port-pinned to the serving
port — P12-T6 F-11), ephemeral TTS files with random names + 120 s TTL behind auth
(expired requests unlink immediately — P12-T6 F-1), unauthenticated `/health` reduced to
`{status:"ok"}` (P12-T6 F-2), hard 25MP image pixel cap reject-before-decode (P12-T6
NF-2/H-1), per-IP WebSocket connection cap + message rate limit (P12-T6 F-4), and optional
channel-token TTL with automatic rotation (`--token-ttl`; P12-T6 F-P12T3-4).

## 6. Known limitations & recommendations

| ID | Limitation | Recommendation |
|---|---|---|
| L1 (F-KN-6 / A3 / **F-14**) | **LAN deployment is plaintext by default — USER ACCEPTED-RISK (2026-12-09 grill decision).** The bridge binds `0.0.0.0:18790` and the iOS client uses `ws://`/`http://` unless the host is `.ts.net`, port 443, or an explicit TLS toggle. Bearer token + transcripts + frames traverse the LAN in cleartext in the default configuration. P12-T3 quantified: Bearer observable in the upgrade header, C2S frames unmaskable via the in-frame key, S2C natively cleartext, and active MITM tampering demonstrated end-to-end | **Accepted for the trusted home LAN** (written acceptance: CONTINUITY.md user decisions). Hardened path: bind `--host 127.0.0.1` + pair over loopback/tailnet, or `bridge/enable-tailscale-serve.sh` (tailnet-only HTTPS; never `funnel`). Never port-forward without TLS. Treat any Wi-Fi you don't control as eavesdroppable. `--token-ttl` (P12-T6) bounds the replay window of a one-time token leak but does not encrypt the path |
| L2 | **Cold TTS/STT preload.** Models load lazily; the first request pays load time | Use `--preload-tts` / `--preload-stt` for warm startup ([SETUP.md](SETUP.md) §4) |
| L3 | PII redaction is best-effort pattern scrubbing (no pixel inspection, no name/address inference) | Treat redaction as defense-in-depth, not a guarantee; review opt-in context settings |
| L4 | Backup bundles are plaintext by design (F-KN-9). P12-T6 adds integrity (schema-v2 per-file SHA-256 + device-bound HMAC sidecar; restore fails closed on tamper) but NOT confidentiality — bundle contents remain readable at the destination | Choose backup destinations deliberately; encrypted stores remain the protected path for sensitive content. v1 (pre-P12-T6) bundles carry no integrity data — restore warns and verifies size only |
| L5 | Encrypted-store Keychain items are device-bound but not biometry-bound or Secure Enclave-backed; excluded stores have **no recovery on device loss** | Keep Shamir shards or offline copies of anything irreplaceable before relying on encrypted stores |
| L6 | Hermes is a configurable gateway, not an enforced air gap; no cumulative outbound-traffic counter exists. The bridge forwards user text to the configured `hermes_url` WITHOUT app-side redaction (loopback-local by default; a remote gateway config bypasses the provider-side redaction chain — F-P11T4-3) | Point AI settings at endpoints you control; inspect the allowlist rules in [SETUP_AI_HERMES.md](SETUP_AI_HERMES.md) |
| L7 (P12-T6 F-P12T5-1) | **Backup integrity key is device-bound.** Losing the Keychain item (e.g. device migration) makes pre-existing schema-v2 bundles unverifiable → restore fails closed (by design). v1 bundles keep read-compat | After a migration, re-export fresh bundles from the new device; old v2 bundles cannot be restored (fail-closed, not fail-open) |

## 7. Open-source publication & leak gate

This repository is **intended to be public** (user decision D2, 2026-12-08 — the Vision
Bridge "local-only" constraint is explicitly lifted). Before **any** push/publication, the
leak gate (G7 / merge task P13-T4) is **required**: secret scan, personal-data scan (IPs,
hostnames, paths, tokens, vault contents, screenshots), full git-history scan, and explicit
user approval. Until then everything stays local (rules R1/D5). Full record:
[PUBLIC-REPO-DECISION.md](PUBLIC-REPO-DECISION.md).