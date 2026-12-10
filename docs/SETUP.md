# Rolling — Setup Guide

This guide walks a new user from a clean checkout to a running app + bridge + paired iPhone.
Every command below was executed as written during the P9-T3 documentation walkthrough
(evidence: `docs/merge-evidence/P9-T3/g4-independent.log`).

Related docs: [PRIVACY-SECURITY.md](PRIVACY-SECURITY.md) (permissions, data boundaries),
[ATTRIBUTION.md](ATTRIBUTION.md) (licenses), [PUBLIC-REPO-DECISION.md](PUBLIC-REPO-DECISION.md),
[SETUP_AI_HERMES.md](SETUP_AI_HERMES.md) (AI provider details),
[SETUP_META.md](SETUP_META.md) and [MERGE_DAT_1_1_0_NOTES.md](MERGE_DAT_1_1_0_NOTES.md) (DAT SDK status/delta).

---

## 1. Prerequisites

| Requirement | Notes |
|---|---|
| macOS with a full Xcode install | The package declares Swift tools 6.3 (required by the Meta DAT SDK). Merge verification used Xcode 27.2. If `swift`/`xcodebuild` fail against the default Command Line Tools, point them at a full Xcode: `export DEVELOPER_DIR=/path/to/Xcode.app/Contents/Developer` |
| XcodeGen | `brew install xcodegen` (verified: 2.46.0) |
| iPhone / iPad on iOS 17.2+ or a simulator | DAT SDK floor is iOS 17.2 (unchanged since DAT 0.9.0) |
| Python 3.11+ for the bridge | `bridge/pyproject.toml` requires `>=3.11`. macOS system Python may be older (e.g. 3.9); use a Homebrew/official build (verified with Python 3.12.15) |
| Optional — Meta Ray-Ban glasses + Meta AI app | Needed only for live DAT capture. The app keeps its simulation adapters as a fallback when no glasses are present |
| Optional — Hermes gateway | Primary AI routing path; see [SETUP_AI_HERMES.md](SETUP_AI_HERMES.md). A Direct cloud API also works |

## 2. Build the iOS app

From the repository root:

```sh
swift build                      # library targets (R0lling + RollingCaptureKit)
cd Apps/R0llingApp
xcodegen generate                # creates R0llingApp.xcodeproj (verified: exit 0)
open R0llingApp.xcodeproj        # or build headlessly (command below)
```

Headless simulator build (no code signing; verified `BUILD SUCCEEDED`):

```sh
DEVELOPER_DIR=/path/to/Xcode.app/Contents/Developer \
xcodebuild build -project R0llingApp.xcodeproj -scheme R0llingApp -configuration Debug \
  -destination "generic/platform=iOS Simulator" CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" BUILD_DIR="${PWD}/build-sim"
```

For a physical-device build, enable a valid signing team with the HealthKit capability in
Xcode (the app reads optional HealthKit quantities). `Apps/R0llingApp/project.yml` has no
XcodeGen `info:` block on purpose: `xcodegen generate` must not regenerate the checked-in
`Info.plist` (usage strings, URL schemes and MWDAT keys live there).

Bundle identity is fixed: display name `R0lling`, bundle ID `com.personal.r0lling`
(app name/icon are preserved by user decision D1 — see [PUBLIC-REPO-DECISION.md](PUBLIC-REPO-DECISION.md)).

## 3. Meta Developer Center + DAT app registration

The checked-in `Info.plist` contains a `MWDAT` configuration block with **Developer Mode
scaffolding**: `MetaAppID` = `0`, empty `ClientToken`, `TeamID` = `$(DEVELOPMENT_TEAM)`.
These are placeholders, not production credentials.

1. Create a project/app for Rolling in the Meta Wearables Developer Center
   (wearables.developer.meta.com) and enable the Device Access Toolkit (DAT).
2. Copy your app's **Meta App ID** and **client token** into the `MWDAT` block of
   `Apps/R0llingApp/Info.plist`. Never commit real credentials to the repository.
3. Keep `Analytics > OptOut` = `true` (DAT 1.1.0 removed the separate
   `CrashReporting > OptOut` key; `Analytics.OptOut` now covers both — a guard test
   pins this contract).
4. The app-link callback scheme `com.personal.r0lling://` is already declared; the DAT
   SDK routes its registration callbacks through it (`metaWearablesAction` query item).

Runtime registration flow (implemented in `RollingCaptureKit/DAT`, single lifecycle owner):
the app calls `Wearables.configure()` once per process; when a glasses session is requested
and the app is not registered, `startRegistration()` opens the Meta AI app; you complete
approval there and return to Rolling (the callback arrives via the app-link URL). DAT 1.1.0
throws `DeviceSessionError.notRegistered` if a session is created before registration
completes — the app re-runs the registration flow instead of failing fatally.

Upstream references (the SDK repository moved `facebook/` → `meta/`; the old URL still
resolves and is what `Package.swift` pins):

- Getting Started guide: `https://github.com/facebook/meta-wearables-dat-ios/blob/main/plugins/mwdat-ios/skills/getting-started/SKILL.md`
- CameraAccess sample: `https://github.com/facebook/meta-wearables-dat-ios/tree/main/samples/CameraAccess`
- SDK terms: Meta Wearables Developer Terms — see [ATTRIBUTION.md](ATTRIBUTION.md)

## 4. Install and run the bridge

The Python bridge (`bridge/`) is the local server between the iPhone app and your AI
stack (Hermes + oMLX, Cohere Transcribe 2 STT, Chatterbox TTS). It is optional for the
journal/health features but required for the voice assistant capture path.

```sh
cd bridge
python3.12 -m venv .venv          # any Python >= 3.11 (verified: 3.12.15)
.venv/bin/pip install "aiohttp>=3.14.5" "pillow>=11.0.0" "pyyaml>=6.0.2" \
  "mlx-audio>=0.6.10" "soundfile>=0.12.1" \
  "pytest>=8.3.0" "pytest-asyncio>=0.24.0"
```

> **Known packaging gap (upstream, documented):** `pip install -e ".[dev]"` fails with
> "Multiple top-level modules discovered in a flat-layout" because `pyproject.toml` has no
> `[build-system]`/`py_modules`. The editable registration is **not required**: pytest runs
> from `bridge/` and `run.sh` execs the venv python by path. The direct install above is
> the verified working path (reproduced exit 1 for `-e`, exit 0 for the direct install).

Run it:

```sh
bash run.sh --help                # CLI reference (verified: exit 0)
bash run.sh                       # defaults: 0.0.0.0:18790, Hermes http://127.0.0.1:8642
```

Useful flags (all optional):

| Flag / env | Default | Purpose |
|---|---|---|
| `--host` / `VISION_BRIDGE_HOST` | `0.0.0.0` | Bind address. Use `127.0.0.1` to keep the bridge loopback-only |
| `--port` / `VISION_BRIDGE_PORT` | `18790` | Listen port |
| `--hermes-url` / `HERMES_API_URL` | `http://127.0.0.1:8642` | Hermes gateway (loopback by default) |
| `--model-profile` / `VISION_BRIDGE_PROFILE` | `qwen4-fast` | Hermes model profile (`qwen4-fast`, `qwen4`, `sage-fast`, `sage`, `daisyrose-fast`) |
| `--tts-mode` / `VISION_BRIDGE_TTS` | `chatterbox` | `chatterbox` (local MLX TTS) or `ios` (device-side speech) |
| `--preload-stt` / `--preload-tts` | off | Warm-load STT/TTS models at startup instead of on first use (see cold-start note below) |
| `--allow-query-token` | off | Allow legacy `?token=` query auth (off by default; Bearer header is the normal path) |

**Bridge token.** Resolution order: `VISION_BRIDGE_TOKEN` environment variable, then
`~/.config/vision-bridge/token` (auto-created on first run as a 256-bit hex token, mode
0600). The Hermes API key resolves from `API_SERVER_KEY` or `~/.hermes/.env`. Never commit
either.

**Status page.** With the bridge running, open `http://127.0.0.1:18790/` on the Mac. The
status page shows bridge/Hermes health and offers copy buttons for the Bearer token and
the pairing URI (used in §5).

**Tests.** `cd bridge && .venv/bin/python -m pytest -q test_bridge.py` — 10 tests
(verified: 10 passed, exit 0).

**Cold-start note.** STT (Cohere Transcribe 2) and TTS (Chatterbox Multilingual v3) models
load lazily inside the audio worker; the first transcription/synthesis request pays the
model-load time. Use `--preload-stt` / `--preload-tts` to warm them at startup.

**Safe testing (disposable instances).** When experimenting or testing, start a second
instance on a **different port** with an obviously fake token instead of touching your live
bridge:

```sh
VISION_BRIDGE_TOKEN=DUMMY_TEST_TOKEN_NOT_A_SECRET \
  bash run.sh --host 127.0.0.1 --port 18807 --tts-mode ios
# then: curl -s http://127.0.0.1:18807/health   -> {"status": "ok"} (200)
#       curl -s http://127.0.0.1:18807/activity -> 401 without Bearer, 200 with it
```

Verified during the walkthrough (auth matrix 200/401/200/401, status page 200, `/token`
served the env dummy proving env precedence; instance killed afterwards, port verified
free). The merge protocol additionally forbids contacting the live `:18790` instance from
test tooling (rule R14).

**Tailscale (optional, private remote access).** `bridge/enable-tailscale-serve.sh`
exposes the loopback bridge over **tailnet-only** HTTPS (Tailscale Serve). It never enables
`tailscale funnel` (public internet). See [PRIVACY-SECURITY.md](PRIVACY-SECURITY.md) for
the recommended deployment posture.

## 5. Pair the iPhone with the bridge

Two paths; both store the channel token **only in the Keychain** (service
`com.personal.r0lling.capture`) — never in settings files or UserDefaults.

**One-tap pairing URI.** On the Mac, open the bridge status page
(`http://127.0.0.1:18790/`), copy the pairing URI and open it on the paired iPhone (or
send it to yourself and tap it). The URI shape is:

```text
visionbridge://pair?host=<host>&port=<port>[&https=1]&token=<token>
```

The app validates the URL before storing anything: all three parameters are required,
`https=1|true` is an optional passthrough, credentials in the authority are rejected, and
the host must be loopback, an RFC1918 private range, link-local, CGNAT (Tailscale), or a
`.ts.net`/`.tailnet` MagicDNS/serve name. IPv6 literals and public hosts are rejected.
Rejections produce static, UI-safe messages that never echo the URL components (the token
is never logged).

**Manual entry.** In the app: Settings → capture/gateway section — enter the gateway host
and port, paste the channel token (the same token the bridge serves at `/token` on the
Mac, or your `VISION_BRIDGE_TOKEN`), and save. The token field is stored through the
Keychain seam only.

After pairing, the assistant destination (primary tab bar) can reach the bridge over
WebSocket; voice input is transcribed by the bridge STT and answers are spoken per the
configured TTS mode.

## 6. Configure the AI provider

The assistant text path uses the app's AI router: **Hermes gateway (primary)** or
**Direct cloud API**. Full instructions, URL allowlist rules and Keychain handling:
[SETUP_AI_HERMES.md](SETUP_AI_HERMES.md). The bridge separately needs a reachable Hermes
gateway for the capture turn pipeline (`--hermes-url`, default `http://127.0.0.1:8642`).

## 7. Verify the installation

1. `swift build` and `xcodegen generate` exit 0; simulator build succeeds (§2).
2. Bridge: `curl -s http://127.0.0.1:18790/health` returns `{"status": "ok"}`; status page
   loads in a browser (§4).
3. Pairing: after opening the pairing URI, Settings shows the gateway host/port and a
   stored token indicator (§5).
4. App: launch on simulator/device; the assistant destination opens, and with the bridge
   reachable a voice turn completes (transcript in-app, spoken reply per TTS mode).
5. Without glasses the app remains fully usable: simulation adapters stay as fallbacks and
   no feature is lost (decision D4).

Live glasses capture additionally requires the Meta Developer Center credentials (§3),
the Meta AI app, and supported hardware; device-level validation status is tracked in the
merge evidence (`docs/merge-evidence/`) under the VM-only testing policy.