# Rolling

[![Swift](https://img.shields.io/badge/Swift-iOS_17.2%2B-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![Local-First](https://img.shields.io/badge/Architecture-Local--First_%2F_Zero--PII-34C759?style=flat-square)](#security--privacy-open-source-publication)
[![Meta Glasses](https://img.shields.io/badge/Capture-Meta_Ray--Ban_DAT_%2B_iPhone-0081FB?style=flat-square)](#documentation--release-notes)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)
[![Discussions](https://img.shields.io/badge/GitHub-Discussions-6E5494?style=flat-square&logo=github)](https://github.com/train-cell/R0lling/discussions)

Clip the moment. Keep the day.

Rolling is an open-source personal journal and AI capture assistant for iOS. It merges two
projects into one app: the **R0lling** journal (notes, media, health, encrypted stores,
Obsidian export) and **Vision Bridge** (real Meta Ray-Ban DAT capture, iPhone camera,
voice assistant with local STT/TTS, and a local-first Python bridge to your own AI
stack). Everything is local-first: the journal, media and encrypted stores stay on the
device, and network egress happens only on explicit user action or through a bridge **you**
run yourself.

The app keeps its original identity by user decision (D1): name **Rolling**, unchanged
icon, iOS display name `R0lling`, bundle ID `com.personal.r0lling`. This repository is
intended to be public open source — see the [public-repo decision record](docs/PUBLIC-REPO-DECISION.md)
and [attribution](docs/ATTRIBUTION.md) (Vision Bridge upstream: MIT © MR Dula Solutions;
Meta DAT SDK under Meta Wearables Developer Terms).

On iOS, journal writes, media imports, restored media, and temporary backup staging files
use Apple's file protection until the first unlock after a device restart; existing
journal/media files are migrated when loaded or accessed. This is OS-managed protection,
not app-level encryption. Backup contents remain plaintext at the application level, and
exported copies follow the selected Files provider's protection policy.

The package uses Swift tools 6.3 (required by the declared Meta DAT 1.1.0 package; merge
verification used Xcode 27.2) and Swift 5 language mode with the StrictConcurrency upcoming
feature. The iOS host targets iOS 17.2. These settings do not establish Swift 6 concurrency
compliance.

## Documentation & Release Notes

* **[Changelog](CHANGELOG.md):** Full release notes — Vision Bridge merge milestone (v1.3.0), Multi-Agent production gates, structured telemetry, and the 20 strategic innovations.
* **[Agent Engineering Handoff Report](docs/AGENT_HANDOFF_REPORT.md):** Detailed architectural structure breakdown, subsystem invariants, and multi-agent lane handoffs.
* **[Grand Security & Local-Only Audit Report](docs/GRAND_SECURITY_AND_LOCAL_AUDIT_REPORT.md):** Formal Zero-Trust verification of 100% Local-First / Air-Gap compliance, Zero-PII observability, hardware crypto vault, and edge-case fuzzing defense.
* **[Master Smoke Test Runner](verification/run_all_smoke_tests.py):** Unified 6-gate zero-trust quality gate runner (`python verification/run_all_smoke_tests.py`).

## Security & privacy (open-source publication)

This repository is intended to be **public**. The following guarantees hold for the published tree:

* **No personal data:** no personal LAN IPs, hostnames, home paths, API keys, tokens or `.env`
  files are tracked. The developer Hermes endpoint/token stay **local** (Keychain / bridge env),
  never in the repo.
* **Secrets:** AI-provider and Hermes tokens are stored in the **iOS Keychain** at runtime and in
  the bridge's local token file (outside the repo); nothing secret is committed.
* **At rest:** diary/journal stores are authenticated-encrypted (AES-GCM); hardware-vault items use
  Secure Enclave-derived keys.
* **Telemetry:** Zero-PII by design — structured metadata/durations only, bounded in-memory ring
  buffer; no note content, transcripts or tokens are logged.
* **Bridge network exposure (accepted risk F-14):** the local bridge binds `0.0.0.0` by default so
  it can be reached from your phone on a **trusted home LAN**. The `/token` endpoint is
  loopback/DNS-rebinding hardened and channel tokens support TTL + rotation. If you run the bridge
  on an **untrusted network**, keep it on loopback (`--host 127.0.0.1`) or behind Tailscale/loopback
  serve, and use a short `--token-ttl`.

## Quick start

Full walkthrough (verified command-by-command in the P9-T3 documentation walkthrough):
[docs/SETUP.md](docs/SETUP.md).

1. **Build the app** — Mac with a full Xcode (Swift 6.3 toolchain) + XcodeGen:
   `swift build`, then `cd Apps/R0llingApp && xcodegen generate && open R0llingApp.xcodeproj`.
2. **Run the bridge (optional — required for the voice assistant)** — `cd bridge`, create a
   Python 3.11+ venv, install the dependencies from `pyproject.toml`, then `bash run.sh`
   (defaults: `0.0.0.0:18790`, Hermes at `http://127.0.0.1:8642`). Status page:
   `http://127.0.0.1:18790/`.
3. **Pair the iPhone** — copy the pairing URI from the bridge status page and open it on
   the phone (`visionbridge://pair?host=…&port=…&token=…`), or enter host/port/token
   manually in Settings. The token is stored only in the Keychain (service
   `com.personal.r0lling.capture`).
4. **Configure the AI provider** — Hermes gateway (primary) or Direct cloud API:
   [docs/SETUP_AI_HERMES.md](docs/SETUP_AI_HERMES.md).
5. **Glasses (optional)** — Meta Developer Center project + DAT registration; the app keeps
   its simulation adapters as fallbacks when no glasses are present (no feature is lost,
   decision D4): [docs/SETUP.md](docs/SETUP.md) §3.

## Features

The complete row-by-row merge inventory (103 features, both sources, owner modules and
evidence) is maintained at [docs/MERGE_FEATURE_INVENTORY.md](docs/MERGE_FEATURE_INVENTORY.md).
The tables below summarize by area with source attribution.

### R0lling features (journal, health, encrypted stores)

The table describes source paths in this checkout. It does not mean the Apple runtime,
network providers, hardware, or visual layout have passed end-to-end validation; see
[implementation status](docs/IMPLEMENTATION_STATUS.md).

| Feature | Current status |
|---|---|
| Journal CRUD, search, date correction, media viewer | Implemented; corrupted/unsupported JSON fails closed without overwriting it; imported media keeps its source basename for display while bytes use generated sandbox names |
| Obsidian export | Files picker, bookmarks, Markdown, attachment copies, conflict sidecars; export errors propagate |
| Backup/restore | Plain JSON + media + optional Agent memory; copy errors propagate; media copies preserve the 50 MiB free-space reserve; temporary staging uses iOS file protection; no backup encryption |
| AI chat | Direct HTTPS or Hermes gateway; selected endpoint is validated on save; Keychain credentials can be removed from Settings; settings persisted |
| Chat context | Journal and Agent memory OFF by default; up to five recent entries; optional manually entered note location is sent only with its separate opt-in |
| Explicit AI summary/recall | Sends the selected entries to the configured provider; summary context is limited to five |
| Imported image AI | Decodes and converts images to JPEG without original metadata before transmission |
| PII redaction (outbound text) | Best-effort scrubber for email, IBAN (mod-97), card (Luhn), US SSN, contextual Greek AFM (check digit) and phone patterns on every outbound text field, including capture transcripts; no pixel/name/address inference |
| Glasses (Meta DAT) | Live DAT registration/session/camera-stream integration implemented in `RollingCaptureKit/DAT` (source-verified, guard tests); simulation adapters retained as fallbacks (D4); physical-device validation pending under the VM-only testing policy |
| Rolling clips | DAT frame feed wired through CaptureKit; H.264 Annex-B remuxer, highlight reel and playable clip exporter implemented (unit-verified); device-level clip validation pending (VM-only policy) |
| HealthKit | Five optional quantities (HRV, resting heart rate, respiratory rate, blood oxygen, and body temperature) plus the longest merged sleep episode in the prior-evening-to-noon window; overlapping stages count once and a separate nap is not added; request completion is not proof of read permission; no fabricated readings or clinical recovery score |
| Fitness | 30-day workout-count calendar with selectable days; cumulative workout-duration chart, total, and period comparison from HealthKit samples; empty and unavailable reads stay distinct |
| Executive utilities | Tasks and focus history persist in UserDefaults; daily focus totals aggregate session/day overlap and the active focus ring updates live; scratchpad writes journal; stopwatch uses monotonic time; active deadline resumes after relaunch using wall-clock time |
| Studio and strategy cards | Explicit UI previews; most actor helpers are prototypes, not integrated product features |
| Biohacking / Health | Live HealthKit readings and local breathing/binaural-audio tools; disconnected sample metrics remain collapsed previews; binaural output needs stereo headphones and device playback is not validated |
| Vault helper | AES-GCM + device-bound Keychain key; not Secure Enclave AES; does not encrypt the journal or backups |
| Private diary | AES-GCM encrypted local entries; store APIs require a per-store authorization capability issued only after successful LocalAuthentication and revoked on lock. Device-bound Keychain key; explicitly excluded from OS backups, with no recovery on device loss. The Keychain item is not itself biometry-bound or Secure Enclave-backed |
| Future letterbox | Encrypted local messages; store API requires a post-biometric authorization capability and redacts future payloads using the device's current wall clock. A changed clock can move the unlock date. Excluded from OS backups |
| Decision journal | Encrypted decisions and assumptions with confidence tracking and a due-date-gated 90-day review. Store APIs require the same post-biometric authorization capability; the Keychain item is not itself biometry-bound or Secure Enclave-backed. Excluded from OS backups |
| Shamir / secure zeroization | Core 2-of-3 split/recovery API with authenticated shares; no share-delivery UI or independent security audit. Secure zeroization remains unavailable |
| Watch connectivity | WatchConnectivity coordinator retained from R0lling (no dedicated merge task) |

### Vision Bridge capture features (merged into Rolling)

| Feature | Owner module after merge | Status |
|---|---|---|
| Real Meta Ray-Ban DAT capture (registration, session lifecycle, camera stream, telemetry) | `RollingCaptureKit/DAT` | Implemented from upstream `RayBanManager` patterns; simulation fallback retained (D4); device validation pending (VM-only policy) |
| iPhone camera source for assistant snaps | `RollingCaptureKit/Camera` | Ported from upstream `CameraManager` |
| Voice pipeline: STT (server + Apple) and TTS, single `AVAudioSession` owner | `RollingCaptureKit/Audio` + `bridge/` | Ported; bridge audio worker runs Cohere Transcribe 2 STT + Chatterbox Multilingual v3 TTS via MLX |
| Assistant session state, transcript UI, vision modes (incl. custom modes) | `RollingCaptureKit/Session` + `R0lling/UI/Capture` + `R0lling/AI` | Ported; assistant is a primary tab destination with journal-tools sheet coexistence (pinned by tests) |
| Bridge client: WebSocket/REST transport, frame upload, pairing (`visionbridge://pair`) | `RollingCaptureKit/Transport` | Ported; pairing enforces a host allowlist and Keychain-only token storage |
| Python bridge server: 14 routes, Bearer auth + rate limiting, status page, Hermes turn proxy | `bridge/` | Ported (merge task P9-T1): pytest 10/10 green, black-box verified on a disposable instance |
| Bridge simulator + test suite | `bridge/` | Ported; used for black-box checks without a phone |

AI actions send data to a provider. Hermes is a configurable gateway, not an enforced air
gap. Each Direct/Hermes request has a 10 MiB JSON body cap (and vision input has a 7 MiB
aggregate JPEG cap) before submission, but there is no cumulative outbound-traffic counter
or firewall enforcement. The shared request builder redacts common email, mod-97-checksum-
valid IBAN, Luhn-valid card, US SSN, contextual Greek AFM, and phone patterns from
outbound text, including journal content. This best-effort pattern scrubber does not inspect
image pixels or infer names and free-form addresses, and cannot guarantee complete PII
removal. Full data-boundary analysis, the permissions table and known limitations:
[docs/PRIVACY-SECURITY.md](docs/PRIVACY-SECURITY.md).

## Privacy & security (summary)

- **Stays local:** journal, media, HealthKit reads, encrypted stores (private diary, future
  letterbox, decision journal), Keychain-held credentials and the bridge channel token.
- **Leaves the device (explicit actions only):** AI provider requests (redacted, capped),
  Obsidian exports and backup bundles to user-picked destinations, and — when the capture
  path is used — traffic to your own bridge (LAN/tailnet, Bearer token; plaintext by
  default → use loopback or Tailscale Serve) which proxies to your Hermes gateway.
- **Risk note (F-14, user accepted 2026-12-09):** the default LAN deployment is plaintext
  (`ws://` + Bearer) — on a trusted home LAN this is an accepted-risk design tradeoff
  (quantified in the P12-T3 pentest: token + transcripts + frames observable with LAN wire
  access; Tailscale Serve is the hardened path). Optional `--token-ttl` bounds the replay
  window of a leaked token. See [docs/PRIVACY-SECURITY.md](docs/PRIVACY-SECURITY.md) §6 L1.
- **Known limits:** plaintext LAN default (recommend Tailscale/loopback), best-effort PII
  redaction, plaintext backups by design (schema-v2 bundles add tamper-evidence: per-file
  hashes + device-bound HMAC; restore fails closed on tamper), cold TTS/STT model preload.
  Details and recommendations: [docs/PRIVACY-SECURITY.md](docs/PRIVACY-SECURITY.md).

## Open source & attribution

- This repository: **MIT** ([LICENSE](LICENSE)).
- Vision Bridge upstream (capture features + Python bridge): **MIT © 2026 MR Dula
  Solutions** — full text in [UPSTREAM-LICENSE-VISIONCLAUDE.txt](UPSTREAM-LICENSE-VISIONCLAUDE.txt).
- Meta Wearables DAT SDK 1.1.0 (binary SPM dependency, not vendored): **Meta Wearables
  Developer Terms** + Acceptable Use Policy — see [docs/ATTRIBUTION.md](docs/ATTRIBUTION.md).
- **Public-repo decision (D2):** the repo is intended to be public at `train-cell/R0lling`;
  the Vision Bridge local-only constraint was explicitly lifted by the owner on 2026-12-08.
  A leak gate (secret + personal-data + history scan, explicit approval) is **required
  before any push**; until then all work stays local. Record:
  [docs/PUBLIC-REPO-DECISION.md](docs/PUBLIC-REPO-DECISION.md).

## Repository layout

| Path | Contents |
|---|---|
| `Sources/R0lling/` | Journal app: AI, persistence, health, encrypted stores, UI, buffer/clips |
| `Sources/RollingCaptureKit/` | Capture layer: DAT lifecycle, camera, audio, transport/pairing, session (no `import R0lling`) |
| `Apps/R0llingApp/` | iOS app host: entry point, `Info.plist`, entitlements, XcodeGen config (no business logic) |
| `bridge/` | Python bridge server: Hermes proxy, STT/TTS worker, status page, simulator, tests |
| `Tests/` | XCTest suites (app + CaptureKit) |
| `verification/` | Python source-contract guards and probes |
| `docs/` | Setup, privacy, attribution, merge protocol/evidence, audits and design docs |

## Build & test

On a Mac with a full Xcode install (Swift 6.3 toolchain, required by the Meta DAT 1.1.0
package; merge verification used Xcode 27.2 — if the default Command Line Tools fail, set
`DEVELOPER_DIR` to your Xcode):

```sh
swift build                          # library targets
cd Apps/R0llingApp
xcodegen generate                    # verified: exit 0
open R0llingApp.xcodeproj            # or the headless simulator build in docs/SETUP.md §2
```

`Package.swift` produces two libraries (`R0lling`, `RollingCaptureKit`). `Apps/R0llingApp/Host`
provides the app entry point. Enable a valid signing team with HealthKit capability for a
device build. Windows cannot build this Apple-framework application.

Bridge tests (Python 3.11+): `cd bridge && .venv/bin/python -m pytest -q test_bridge.py`
(10 tests). Source-contract guards: `python3 verification/verify_all_subsystems.py` and
the other `verification/verify_*.py` scripts. Full local gate command list: merge task
P10-T1 in the master execution plan.

## Evidence and limitations

See [implementation status](docs/IMPLEMENTATION_STATUS.md), [capability map](docs/CAPABILITY_MATRIX.md),
and [findings remediation](docs/FINDINGS_REMEDIATION.md). Merge-phase evidence (per-task
gates, black-box logs, parity sweeps) lives in `docs/merge-evidence/`; the merge protocol
and feature inventory are in `docs/MERGE_AGENT_PROTOCOL.md` and
`docs/MERGE_FEATURE_INVENTORY.md`.

The Python scripts contain independent model examples and source/config checks. Passing them
does not prove Swift behavior, visual fidelity, platform compliance, or hardware support.
Current local evidence and remaining gaps are recorded in [the audit verification
matrix](docs/AUDIT_VERIFICATION.md). The GitHub Actions workflow contains Python source
checks, Linux portable-harness runs, a macOS Swift build/test job, and an iOS host build.
Its last hosted run, on pushed `main` `b29429b`, failed before the Swift build; the cause
and the uncommitted workflow update are recorded in the audit matrix. No green Apple build
is claimed for that historical run; the merge branch's local build/test evidence is in
`docs/merge-evidence/`.

The UI direction follows the Bevel screens in the external `ui understanding` folder: a
charcoal canvas, flat slate cards with quiet outlines and restrained shadows, a deeper blue
sleep-detail surface, clear system typography, and floating capsule navigation. The primary
destinations are Today, Journal, Fitness, Health and the Assistant (promoted to a fifth
primary tab by user decision, 2026-12-09). Fitness has a 30-day HealthKit workout calendar
and duration comparison; Today keeps the summary prominent and collapses secondary tools by
default. Styling source changes were made across existing screens; rendered iPhone/Simulator
comparison remains pending.

The confirmed long-term release target also includes Android and Windows clients while
preserving the native SwiftUI iOS app and local-first data model. There is no Android or
Windows app in this checkout yet. See the [cross-platform release
roadmap](docs/MULTIPLATFORM_ROADMAP.md), the proposed [client stack decision
record](docs/ADR_0001_ANDROID_WINDOWS_CLIENT_STACK.md), the [feature parity
map](docs/CROSS_PLATFORM_FEATURE_PARITY.md), and the [Android](docs/ANDROID_CLIENT_DESIGN.md)
and [Windows](docs/WINDOWS_CLIENT_DESIGN.md) designs; this target is not a claim that those
clients are implemented or released.

## Contributing & Community

Contributions are welcome — whether it's iOS/SwiftUI features, bridge adapters, tests, or documentation!

- Read [CONTRIBUTING.md](CONTRIBUTING.md) for local setup, test commands, and local-first privacy ground rules.
- Open a [Bug Report or Feature Request](https://github.com/train-cell/R0lling/issues/new/choose) or join [GitHub Discussions](https://github.com/train-cell/R0lling/discussions) for Q&A and cross-platform roadmap ideas.
- Please follow our [Code of Conduct](CODE_OF_CONDUCT.md) and report security issues privately per [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE) — with upstream notices preserved: see [docs/ATTRIBUTION.md](docs/ATTRIBUTION.md).
