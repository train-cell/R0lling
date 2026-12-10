# Evidence — P2-T1

- **Status:** DONE
- **Agent / Role:** sub-agent general (local-qwen / qwen4-35b-a3b)
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, tdd_guide, test-driven-development, cv_safe-refactor, code_reviewer]
- **Owned Paths Touched:** `Package.swift` (modified, +25 lines), `Sources/RollingCaptureKit/**` (new, 11 files / 3,242 lines), `Tests/RollingCaptureKitTests/**` (new, 1 file / 424 lines), `docs/merge-evidence/P2-T1/**` (this folder). Nothing else touched — `git status --short` proves `Sources/R0lling/**`, `Tests/R0llingTests/**`, `Apps/**` (tracked content) have zero modifications.
- **Commit Hash (local):** N/A — orchestrator commits (R1). Suggested: `git add Package.swift Sources/RollingCaptureKit Tests/RollingCaptureKitTests docs/merge-evidence/P2-T1`

## Gates
- **G1 Contract:** pass — goal/owned paths/acceptance from master plan §8 P2-T1; this README opened IN_PROGRESS before any code edit.
- **G2 TDD (Red → Green):** pass (`g2-tdd.log`) — RED: `swift build --build-tests` exit 1, "cannot find type … in scope" for every moved type against the empty placeholder module. GREEN: 25 characterization tests, 0 failures, exit 0. REFACTOR: mechanical public-surface promotion (265 declarations), tests re-run green (25/25).
- **G3 Regression:** pass (`g3-regression.log`) — full suite **410/410** (385 R0lling baseline + 25 new CaptureKit characterization tests, 0 failures); 5/5 python guards exit 0; iOS Simulator build **BUILD SUCCEEDED** (exit 0).
- **G4 Independent Check:** pass (`g4-independent.log`) — (a) git proof: only `Package.swift` modified (+25), new dirs untracked, protected paths untouched; (b) clean-state sim build (`rm -rf build-sim` first): **BUILD SUCCEEDED**; (c) line-count parity table: every delta equals documented adaptation lines exactly; (d) logic-equivalence proof: normalized diff (comments/guards/`public` stripped, redaction reversed) is identical for all 11 files except the 3 documented adaptations; (e) iOS cross-compile of `RollingCaptureKit` for `arm64-apple-ios17.2-simulator` (iPhoneSimulator27.2.sdk, separate scratch path): exit 0 — proves the guarded regions (DAT/UIKit/os(iOS)) type-check on iOS against real DAT 1.1.0; (f) `~/vision-bridge` `git status --short` empty — read-only source untouched (R10).
- **G5 Adversarial:** n/a — pure move, no new behavior; adversarial review of capture code is scheduled in P11-T2 (plan §8). Justification recorded per task instruction.

## Move map (source → destination; type names UNCHANGED in P2-T1)
| Source (vision-bridge/ios/ClaudeVision/) | Destination (Sources/RollingCaptureKit/) | Type name kept |
|---|---|---|
| Models/ChatModels.swift (72) | Models/ChatModels.swift (72) | ChatRequest, ChatResponse, ToolCallResult, HealthResponse, AnyCodable, TranscriptMessage |
| Models/ClaudeConfig.swift (166) | Configuration/CaptureConfig.swift (166) | ClaudeConfig, VisionModelOption |
| Models/ModeManager.swift (114) | Modes/ModeManager.swift (114) | ModeManager |
| Models/VisionMode.swift (93) | Modes/VisionMode.swift (93) | VisionMode |
| Services/AudioSessionManager.swift (151) | Audio/AudioSessionManager.swift (156, +5) | AudioSessionManager |
| Services/SpeechManager.swift (549) | Audio/SpeechManager.swift (557, +8) | SpeechManager, AudioDataPlayer, WAVEncoder |
| Services/CameraManager.swift (257) | Camera/CameraManager.swift (264, +7) | CameraManager, DetectedCode, CameraError |
| Services/FrameSource.swift (48) | DAT/FrameSource.swift (48) | FrameSource, FrameSourceType, FrameSourceStatus |
| Services/RayBanManager.swift (529) | DAT/RayBanManager.swift (535, +6) | RayBanManager |
| Services/ClaudeBridge.swift (593) | Transport/VisionBridgeClient.swift (593) | ClaudeBridge, HermesInfoResponse, ClaudeBridgeError |
| ViewModels/SessionViewModel.swift (628) | Session/CaptureSessionViewModel.swift (644, +16) | SessionViewModel, SessionState |

Not moved in P2-T1 (per plan §8): `Views/*` (phase 6), `ClaudeVisionApp.swift` (becomes `DAT/CaptureLifecycle.swift` in P2-T2).

**Type-name-unchanged decision:** file renames follow the plan's move list, but type renames (ClaudeBridge→VisionBridgeClient, ClaudeConfig→CaptureConfig, SessionViewModel→CaptureSessionViewModel) are deferred to P5-T1 when the transport protocol lands. Rationale: a pure move must not alter any symbol graph yet; P3–P6 tasks consume the original names, and a single later rename keeps diffs reviewable. Documented here per task instruction.

## Guard adaptation inventory (every non-byte-identical line)
| File | Adaptation | Lines | Why |
|---|---|---|---|
| Configuration/CaptureConfig.swift | `gatewayHost` default `"[REDACTED-LAN-IP]"` → `"127.0.0.1"` (property default + decoder fallback) | 2 inline | **R7/D2 redaction**: personal LAN IP must not enter the open-source repo. Fallback URLs in the source were already loopback; default now matches them. Behavior delta on iOS: fresh installs default to loopback instead of the old LAN host (no existing RollingCaptureKit users; P5-T2 owns migration). |
| Audio/AudioSessionManager.swift | `#if os(iOS)` around the whole class; 3-line rationale comment; `Notification.Name` extension stays unguarded | +5 | AVAudioSession is iOS-only (plan §3). Extension is pure Foundation → macOS can characterize the notification names. |
| Audio/SpeechManager.swift | `private enum WAVEncoder` → `enum WAVEncoder` (internal); 2-line comment; `#if os(iOS)` around the 3 `AudioSessionManager.shared.configureForVoiceChat()` call sites (AudioDataPlayer.play, startListening, speakWithApple) | +8 | WAVEncoder is the pure PCM-encode test seam (characterization tests via @testable). Call sites reference the iOS-only AudioSessionManager; everything else (AVAudioEngine/Speech/AVSpeechSynthesizer) compiles on macOS 14. |
| Camera/CameraManager.swift | `#if canImport(UIKit)` around `import UIKit` and around class + both delegate extensions; 3-line comment. `DetectedCode`, `CameraError`, `CameraCaptureState` stay unguarded | +7 | UIImage/UIImpactFeedbackGenerator are UIKit-only; the pure types stay macOS-characterizable. |
| DAT/FrameSource.swift | none (byte-identical) | 0 | Pure Foundation/Combine; no DAT-typed members. |
| DAT/RayBanManager.swift | whole file wrapped in `#if canImport(MWDATCore) && canImport(MWDATCamera)`; 4-line comment | +6 | Every symbol depends on DAT (iOS-conditioned dep) + UIKit. Mirrors R0lling's MetaDATStreamBridge pattern; on macOS the file is an empty translation unit and the module still builds. |
| Transport/VisionBridgeClient.swift | none (byte-identical) | 0 | Foundation/AVFoundation/Network only — all macOS-available. |
| Session/CaptureSessionViewModel.swift | `#if canImport(UIKit) && canImport(MWDATCore) && canImport(MWDATCamera)` around `import UIKit` and the class; 5-line comment; **added** `Notification.Name.visionBridgePairingURL` extension (4-line comment + 3 code lines). `SessionState` enum stays unguarded | +16 | The class wires CameraManager (UIKit) + RayBanManager (DAT) + AudioSessionManager (os(iOS)); the combined condition matches its full dependency set. The pairing notification was defined in `ClaudeVisionApp.swift:5`, which is NOT in the P2-T1 move list (becomes CaptureLifecycle in P2-T2) — the definition moves here so the module compiles; P2-T2 may relocate it. |

**Public surface (REFACTOR step):** mechanical rule — every top-level type and every non-private direct member became `public` (265 declarations), except: private/fileprivate types and their bodies (visibility ceiling), `WAVEncoder` (internal test seam), protocol requirement bodies (implicitly public), `enum CodingKeys` (Codable plumbing), and conformance-declaring extensions (`public extension X: Proto` is illegal Swift — witness members are promoted instead). `public extension Notification.Name` propagates to its members (member-level `public` removed as redundant after compiler warning). Known gap deferred to P5-T1: memberwise inits of public structs (ChatRequest etc.) stay internal — the transport redesign will define proper construction APIs.

## Characterization tests (Tests/RollingCaptureKitTests/CharacterizationTests.swift, 25 tests)
- **CaptureConfigCharacterizationTests (10):** loopback default (pins the R7 redaction), all non-secret default field values, explicit host/port URL building, sanitizedHost strips scheme/port/path, auto-TLS for `*.ts.net`, port 443 TLS + port omission, port 80 omission, explicit `useHTTPS` toggle, blank-host loopback fallback, all 9 endpoint URL path appends. (No `ClaudeConfig.load()`/`decode` — those touch the Keychain; tests never trigger keychain prompts per task instruction.)
- **WAVEncoderCharacterizationTests (4):** canonical 44-byte RIFF/WAVE header vs hand-built spec oracle, little-endian Int16 payload incl. ±32767/−32768 boundaries, empty-samples 44-byte header, custom sample rate (44100 → byteRate 88200).
- **ModeManagerPersistenceTests (2, @MainActor):** custom-mode + active-selection + hidden-mode UserDefaults round-trip across instances; delete-custom-mode fallback to `general`. Keys cleaned in setUp/tearDown (ModeManager hardcodes `UserDefaults.standard`; a pure move cannot inject a suite — see deviations).
- **ChatModelsCharacterizationTests (6):** ChatRequest snake_case encoding, nil conversation_id omission, ChatResponse+ToolCallResult+AnyCodable decode, HealthResponse full/minimal payloads, AnyCodable nested scalars/arrays/null, TranscriptMessage defaults + unique IDs.
- **VisionModeCharacterizationTests (1):** Codable round-trip, built-in catalog ids/order, Cyclops name.
- **FrameSourceEnumTests (2):** FrameSourceType raw values/icons/allCases, FrameSourceStatus labels + isConnected logic.

## Commands Run
1. `swift build --build-tests` (RED, placeholder module) → exit 1 — "cannot find type … in scope" (g2-tdd.log)
2. `swift test --filter RollingCaptureKitTests` (GREEN) → exit 0 — Executed 25 tests, 0 failures
3. `swift build --target RollingCaptureKit` (scoped rebuild for warning census) → exit 0 — 30 raw warning lines / 10 unique StrictConcurrency diagnostics, 0 errors
4. REFACTOR promotion script runs (3 iterations: brace-order bug, private-decl bug, conformance-extension bug — each diagnosed from compiler output per R9) → final `swift build --build-tests` exit 0; `swift test --filter RollingCaptureKitTests` exit 0 — 25/25
5. `swift build --build-tests && swift test` (FULL suite) → exit 0 — **410 tests, 0 failures** (385 R0lling + 25 CaptureKit)
6. `python3 verification/verify_all_subsystems.py` → exit 0
7. `python3 verification/verify_theme_apple_meta_compliance.py` → exit 0
8. `python3 verification/verify_assistant_chat_context.py` → exit 0
9. `python3 verification/verify_transcript_keyword_tagging.py` → exit 0
10. `python3 verification/verify_ui_source_contracts.py` → exit 0
11. `cd Apps/R0llingApp && xcodegen generate` → exit 0
12. `xcodebuild build -project R0llingApp.xcodeproj -scheme R0llingApp -configuration Debug -destination "generic/platform=iOS Simulator" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" BUILD_DIR=$PWD/build-sim` → exit 0 — **BUILD SUCCEEDED**
13. `swift build --scratch-path /tmp/p2t1-ios-build --target RollingCaptureKit -Xswiftc -sdk <iPhoneSimulator27.2.sdk> -Xswiftc -target -Xswiftc arm64-apple-ios17.2-simulator` → exit 0 — iOS compile of guarded regions proven (diagnostics from AudioSessionManager/CaptureSessionViewModel confirm guards active; DAT modules importable on iOS)
14. `rm -rf Apps/R0llingApp/build-sim && xcodegen generate && xcodebuild build …` (clean state) → exit 0 — **BUILD SUCCEEDED**
15. R7 scan of new files: `192.168.` → 0 matches; secret-literal regex → 0 matches; URL literals → loopback only; IP literals → 127.0.0.1 only; personal-handle grep → 1 match (Keychain service name, see deviations)
16. `git -C ~/vision-bridge status --short` → empty, exit 0 (R10: read-only source untouched)

All swift/xcodebuild commands ran with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer` (DEV-1).

## Notes / Deviations
- **R7 redaction (behavior delta, documented):** `gatewayHost` default changed `[REDACTED-LAN-IP]` → `127.0.0.1` (2 sites in CaptureConfig.swift). The orchestrator pre-check assumed loopback defaults; the actual source default was a personal LAN IP. Redacted per D2/R7 ("never with personal data"); the in-code fallback URLs were already loopback, so the redaction aligns defaults with existing fallbacks. Pinned by `testDefaultConfigPointsAtLoopback`.
- **Keychain service name kept:** `TokenKeychain.service = "com.johnak.visionbridge"` contains the maintainer handle. Kept byte-identical: it is a functional Keychain lookup key (not a secret), and renaming it in a pure move would silently break channelToken continuity with the existing ClaudeVision app keychain item. **Flagged for P5-T2** (config migration owns the store rename with proper migration) **and the P13-T4 leak gate** (pre-push personal-data scan).
- **UserDefaults suite isolation not possible in P2-T1:** ModeManager hardcodes `UserDefaults.standard`; injecting a defaults parameter would be an API change beyond a pure move. Tests use `.standard` with explicit setUp/tearDown cleanup of the three `VisionClaude_*` keys. P2-T3 may revisit if ModeManager gains an injectable store.
- **StrictConcurrency warnings (pre-existing, preserved):** 10 unique diagnostics in the new target (Sendable/region-isolation in VisionBridgeClient + 1 `speechSynthesizer(_:didCancel:)` signature mismatch). Plan §3 anticipated these when moving files; v5 language mode → warnings, not errors. The `didCancel` warning is a **pre-existing source bug** (parameter typed `AVSpeechSynthesizer` instead of `AVSpeechUtterance` in vision-bridge) — preserved by the pure-move rule; fix belongs to P4-T2/P5-T1. Zero errors on macOS and iOS builds.
- **Guard-condition choice for SessionViewModel:** `canImport(UIKit) && canImport(MWDATCore) && canImport(MWDATCamera)` (combined) rather than plain `os(iOS)`, because the class's dependency set spans all three; this also degrades safely on hypothetical Catalyst-like targets where UIKit exists but DAT does not.
- **`import AVFoundation` in VisionBridgeClient.swift is unused in the source** — kept byte-identical (removing it would be cleanup outside the pure-move scope).
- **DATVersionUnificationTests guard (c) re-verified:** no copied file contains `Wearables.configure(` (grep exit 1 before copy; the single call site remains R0llingApp.swift). Guards (a)/(e) unaffected: Package.swift still declares exactly one DAT `.package(url:)` pin.
- **App sim build does not link RollingCaptureKit** (project.yml depends on the `R0lling` product only; Apps/** is not an owned path). The new target's iOS compilation is therefore proven separately by command 13 (iOS cross-compile) — recorded here so the orchestrator is not misled by the app build's scope.