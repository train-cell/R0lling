# DAT 1.0.1 → 1.1.0 — Merge Notes (P1-T2)

**Task:** P1-T2 · Document what changed in the Meta Wearables DAT SDK and what CaptureKit needs (master plan §8)
**Repository:** `~/antigarvity/R0lling` · branch `merge/vision-bridge` @ `62a4f45`
**Date:** 2026-12-08
**Author:** sub-agent (general · local-qwen / qwen4-35b-a3b)
**Status:** DONE

**Sources of truth (verified against real files, not guessed):**

- Resolved 1.1.0 checkout: `.build/checkouts/meta-wearables-dat-ios` @ `2c772e03e6a2e74282ac6564c2424acf6e58d8f0` (upstream tag `1.1.0`) — `CHANGELOG.md`, `Package.swift`, and the `.swiftinterface` files under `<Module>.xcframework/ios-arm64/<Module>.framework/Modules/<Module>.swiftmodule/arm64-apple-ios.swiftinterface`.
- 1.0.1 comparison via `git show 1.0.1:<path>` inside the same checkout (tag `1.0.1` = `0bd369298eef6a980ad0bdb6c8a5502f2c02a08c`, verified with `git rev-parse`).
- R0lling sources: `Sources/`, `Tests/`, `Apps/R0llingApp/Info.plist`, `Package.swift`, `Package.resolved`.
- Vision Bridge (STRICTLY READ-ONLY reference; runs DAT 1.1.0 today via `project.yml` `exactVersion: "1.1.0"`): `~/vision-bridge/ios/ClaudeVision/Services/RayBanManager.swift` @ `777c6b8`, plus `ClaudeVisionApp.swift` and `project.yml`.

---

## 1. Executive summary

The DAT upgrade itself was completed in **P1-T1**: a single dependency pin (`exact: "1.1.0"`, `Package.resolved` revision `2c772e03…`), the removed `MWDAT > CrashReporting > OptOut` Info.plist key deleted, 5 source-level guard tests added, full suite 385/385 green, iOS Simulator launch verified without crash. P1-T1 confirmed that **no R0lling source change was required** to compile and run against 1.1.0 (zero new warnings).

What the 1.0.1 → 1.1.0 delta actually means for this repo:

- **No breaking API changes touch current R0lling code paths.** The one removed surface (CrashReporting plist key) was already handled in P1-T1. `RegistrationState` and `DeviceSessionState` case lists are byte-identical between 1.0.1 and 1.1.0 (verified by `.swiftinterface` diff), so the existing exhaustive switches in `MetaDATStreamBridge.swift` remain valid.
- **One behavioral change matters at runtime:** `Wearables.shared.createSession(deviceSelector:)` now throws `DeviceSessionError.notRegistered` when the app is not registered. R0lling already implements the required precondition pattern (check `registrationState == .registered` before `createSession`, `MetaDATStreamBridge.swift:208-227`); Vision Bridge does the same (`RayBanManager.swift:141-148` before `:216`). Neither repo currently *discriminates* the new `.notRegistered` case — both propagate it through generic error paths. **CaptureKit (P2-T1) should handle it explicitly** (see §2, §4).
- **Telemetry surface grew:** `Stream` now reports `StreamError.thermalHot` / `.batteryLow` / `.peakPowerLimit` (instead of `.videoStreamingError`) when glasses refuse a stream due to heat, low battery, or peak power. Both repos currently handle these generically; distinguishing them is the **P3-T3 telemetry task** (§5).
- **`Stream.capturePhoto(format:)` timeout dropped 30s → 10s.** R0lling never calls `capturePhoto` (it consumes raw video frames + its own H.264 encoder). Vision Bridge calls it with a 3.5s app-level fallback, so it is already inside the new SDK timeout (§2).
- **New optional APIs are unused today but relevant to CaptureKit and testing:** `DeviceSession.pause()`/`resume()`, `RegistrationRequest.cancelRegistration(returnToMetaAI:)`, the `MockDeviceTestClient.kit` API, and the bundled **MockDevice MCP server** — a glasses-free verification path that directly supports the DEV-3 VM-only testing policy (§3).
- **Platform floor unchanged:** iOS 17.2 (introduced back in DAT 0.9.0; nothing platform-related in the 1.0.1 or 1.1.0 entries) (§6).

**Bottom line for CaptureKit (P2-T1/P2-T2):** inherit Vision Bridge's `RayBanManager` patterns as the reference implementation, add explicit handling for `DeviceSessionError.notRegistered` and `RegistrationError.unauthorized`, map the thermal/battery/peak-power `StreamError` cases into telemetry (P3-T3), and use the MockDevice MCP / kit API for simulator-only DAT verification.

---

## 2. Breaking changes table (1.0.1 → 1.1.0)

| # | Change (upstream CHANGELOG §1.1.0) | Nature | Where R0lling/VB handle it (file:line) | Action / status |
|---|---|---|---|---|
| B1 | **Removed:** `MWDAT > CrashReporting > OptOut` Info.plist setting. Use `MWDAT > Analytics > OptOut` (covers analytics + crash reporting). | Removed API (build/config) | R0lling: `Apps/R0llingApp/Info.plist:57-72` (block now contains only `AppLinkURLScheme`, `MetaAppID`, `ClientToken` (empty), `TeamID`, `Analytics.OptOut=true`). Guard test: `Tests/R0llingTests/DATVersionUnificationTests.swift:130-139`. | **Handled in P1-T1** (key deleted; guard asserts absence + `Analytics.OptOut == true`). |
| B2 | **Changed:** `Wearables.shared.createSession(deviceSelector:)` now throws `DeviceSessionError.notRegistered` when the app is not registered. Precondition: wait for `registrationState == .registered`. | New error case + precondition contract | R0lling: exhaustive `registrationState` switch `MetaDATStreamBridge.swift:209-223` (`.registered` → proceed; `.registering`/`.available`/`.unavailable` → throw code 4012 / `startRegistration()`), then `createSession(deviceSelector:)` at `:227`; generic error propagation `:241-247`. VB: `RayBanManager.swift:141-148` (`isRegistered` guard → `register()`), `createSession` at `:216` inside a generic `catch` ("Session start error"). | **Precondition pattern already in place in both repos.** Neither discriminates `.notRegistered` explicitly — safe (generic path) but CaptureKit should add a case-specific handler (§4). Verified: case absent from the 1.0.1 `DeviceSessionError` enum, present at 1.1.0 `.swiftinterface:393`. |
| B3 | **Changed:** unregistering the app now stops every active `DeviceSession` (each transitions to `.stopped`; create a new session after re-registering). | Behavioral | R0lling: session is (re)created on demand in `open()` (`MetaDATStreamBridge.swift:199-206`) and closed in `close()` (`:400-404`); R0lling never calls `startUnregistration`. VB: `RayBanManager.swift:516` (`startUnregistration()`). | No R0lling action needed (R0lling has no unregistration flow). **CaptureKit note:** after any unregistration, treat existing sessions as dead — do not reuse; create a new session post re-registration. |
| B4 | **Changed:** when glasses refuse to start a stream because they are too hot, low on battery, or at their peak power limit, `Stream` now reports `StreamError.thermalHot` / `.batteryLow` / `.peakPowerLimit` instead of `.videoStreamingError`. | Behavioral (reporting condition) | R0lling: generic `stream.errorPublisher.listen` → `frameBuffer.finish(errorMessage:)` at `MetaDATStreamBridge.swift:332-334`. VB: generic listener `RayBanManager.swift:369-380` → `connectionStatus = .error(msg)`. | **Important nuance (verified):** the enum cases themselves are NOT new in 1.1.0 — the `StreamError` case list is identical in 1.0.1 and 1.1.0 (`.swiftinterface` diff; cases introduced in DAT 1.0.0). What changed is *when the SDK emits them*. Both repos' generic handling keeps working; **P3-T3 should discriminate these cases for user-facing telemetry** (§5). |
| B5 | **Changed:** `Stream.capturePhoto(format:)` reports `StreamError.photoCaptureFailed` when no photo arrives within **10 seconds** (was 30). | Behavioral (timeout) | R0lling: **does not call `capturePhoto`** — video path is `videoFramePublisher` raw frames + `MetaDATH264Encoder` (`MetaDATStreamBridge.swift:328-330`). VB: `RayBanManager.swift:468` (`capturePhoto(format: .jpeg)`, returns `Bool`) with an app-level 3.5s fallback (`:472-480`) and `photoDataPublisher` listener at `:349`; failures resume the continuation with `nil` via the error listener (`:369-380`). | **Minimal impact.** VB's effective wait (3.5s) is already below the new SDK timeout; R0lling is unaffected. Signature `capturePhoto(format:) -> Bool` unchanged 1.0.1 ↔ 1.1.0 (verified). CaptureKit inherits VB's pattern; keep the app-level fallback shorter than 10s. |
| B6 | **Changed:** `MockDeviceKit.shared.startTestServer` now throws `MockDeviceKitError.testServerUnavailable` whenever the server cannot start (port in use / mismatch), instead of an internal error type. | Test infra only | Not used in R0lling (no `MWDATMockDevice` dependency — `Package.swift:30-31` links only `MWDATCore` + `MWDATCamera`). | No action. Relevant only if simulator-based DAT testing is added (§3, DEV-3). |

---

## 3. API renames / deprecations (Mock & test APIs) and MockDevice MCP

All items below concern the **mock/test surface** (`MWDATMockDevice`, `MWDATMockDeviceTestClient`). R0lling links neither module today, so nothing here requires code changes; they matter for future simulator-based DAT testing under the **DEV-3 VM-only policy** and for CaptureKit verification work.

### 3.1 Deprecated in 1.1.0 (verified in `.swiftinterface`)

| Old API (deprecated) | Replacement | Verified at |
|---|---|---|
| `MockVoiceInvocationKit.sendLaunchAppAction()` | `simulateLaunchAppAction()` ("matches Android") | `MWDATMockDevice…/arm64-apple-ios.swiftinterface:193-194` |
| `MockVoiceInvocationKit.sendIncompleteAction()` | `simulateIncompleteAction()` | same file `:195-196` |
| `MockVoiceInvocationKit.hasConnectedClients` | `hasConnectedApps` | same file `:197-198` (new names at `:188-190`) |
| `MockDeviceTestClient` flat methods: `pairDevice(deviceType:)`, `powerOn(deviceId:)`, `captouchTap(deviceId:)`, `inputNav(deviceId:direction:source:)`, `setPermission(_:status:)`, `sendLaunchAppAction(deviceId:)`, `getDeviceState()` … | `kit` API mirroring `MockDeviceKit`: `kit.pairGlasses(model:)` → then `glasses.powerOn()`, `glasses.don()`, `glasses.services.captouch.tap()`, `kit.permissions.set(_:_:)`, `glasses.services.voiceInvocation.simulateLaunchAppAction()`, `kit.pairedDevices` | `MWDATMockDeviceTestClient…/arm64-apple-ios.swiftinterface:15` (`var kit`), `:20-74` (deprecation annotations with migration messages) |

Key semantic trap documented upstream: **`kit.pairGlasses(model:)` only pairs** — unlike the old `pairDevice`, you must call `powerOn()` and `don()` afterwards (deprecation message at `:20`).

### 3.2 Added in 1.1.0 (test surface)

- `MockGlassesServices.setDATAppUpdateRequirementEnabled(_:)` / `setFirmwareUpdateRequirementEnabled(_:)` — make simulated glasses require a glasses-app or firmware update until turned off, to test update prompts. Glasses-app requirement takes effect from the next session start; set the firmware requirement before powering on. Verified: `MWDATMockDevice…/arm64-apple-ios.swiftinterface:125-126` (protocol) and `:259-260` (class).
- `MockDeviceTestClient.kit` → `MockDeviceTestGlasses` with `.services` kits: `camera`, `cameraCapture`, `captouch`, `display`, `input`, `speech`, `motion`, `voiceInvocation` (plus update-requirement switches), under the same names as `MockGlassesServices`. `async throws`; failures carry `MockDeviceTestClientError`. Verified: `MWDATMockDeviceTestClient…/arm64-apple-ios.swiftinterface:15`.
- **MockDevice MCP server** — a bundled Model Context Protocol server that lets an AI coding assistant drive a **simulated** device to verify app behavior **without physical glasses**. Per the checkout's `README.md:101-106`: it lives at `plugins/mwdat-ios/mcp/mockdevice/mockdevice_mcp_server.py`, registers automatically when the plugin is installed in Muse Code / Claude Code / Codex, runs on the **Python 3.8+ standard library only** (no pip/uv/node), sends nothing off the machine, and follows the same analytics opt-out. The app must start the MockDevice test server first (`startTestServer`; the `CameraAccess` sample does this in a debug build launched with `--ui-testing`). Note: the MCP server is **not present inside the SPM checkout itself** (verified: `find . -iname "*mcp*"` in the checkout returns nothing) — it ships with the plugin distribution. A separate remote docs MCP exists at `https://mcp.developer.meta.com/wearables` (read-only documentation search).
- **Relevance to DEV-3 (VM-only policy):** the MockDevice MCP is the official glasses-free verification path — an agent can drive simulated glasses events and observe the app's own logs. This is the recommended route for P1-T3-style lifecycle probes and CaptureKit session verification when no physical Ray-Ban hardware is available.

---

## 4. Registration flow delta

### 4.1 States — unchanged

`RegistrationState` cases are **identical in 1.0.1 and 1.1.0** (verified by `.swiftinterface` diff): `unavailable`, `available`, `registering`, `registered` (`MWDATCore…/arm64-apple-ios.swiftinterface:181-185`; 1.0.1 at `:182-186`). R0lling's exhaustive switch (`MetaDATStreamBridge.swift:209-223`) therefore remains valid without modification.

### 4.2 What changed

| Item | 1.1.0 behavior | Verified at | Repo status |
|---|---|---|---|
| `RegistrationError.unauthorized` (new case) | Thrown by `Wearables.shared.startRegistration()` **without opening Meta AI** when the app is not authorized to register with Meta Wearables. | `MWDATCore…swiftinterface:201` (case list `:195-201`: `alreadyRegistered`, `configurationInvalid`, `metaAINotInstalled`, `networkUnavailable`, `unknown`, `unauthorized`); absent in 1.0.1 (0 grep hits) | R0lling calls `startRegistration()` at `MetaDATStreamBridge.swift:218` (inside the `.available`/`.unavailable` branch; errors propagate to the caller). VB catches `RegistrationError` **type-based without case discrimination** (`RayBanManager.swift:126-128` — prints `rawValue` + `description`). `.unauthorized` therefore flows through the generic path in both. **CaptureKit should discriminate it** (app-authorization problem ≠ user-action-needed problem). |
| `RegistrationRequest.cancelRegistration(returnToMetaAI:)` (new overload) | Lets an app decline a Meta AI-initiated registration locally with `false`. The parameterless `cancelRegistration()` returns to Meta AI by default. Upstream guidance: user cancellation should return to Meta AI; setup failures should show a warning and open Meta AI only after an explicit user choice. **Existing registration is preserved.** | `MWDATCore…swiftinterface:258-259`; absent in 1.0.1 (0 grep hits for `returnToMetaAI`) | Not called by R0lling or VB today. CaptureKit: available for Meta AI-initiated registration requests (`handleUrl(_:onRegistrationRequest:)` flow, unchanged since 1.0.0). |
| Unregistration stops sessions | Every active `DeviceSession` transitions to `.stopped`; create a new one after re-registering. | CHANGELOG §1.1.0 Changed; see §2 B3 | R0lling: no unregistration flow. VB: `startUnregistration()` at `RayBanManager.swift:516`. |
| `createSession` precondition | Throws `DeviceSessionError.notRegistered` when unregistered; wait for `registrationState == .registered`. | See §2 B2 | Pattern already implemented in both repos (below). |

### 4.3 The reference precondition pattern (what CaptureKit inherits)

R0lling — `MetaDATStreamBridge.swift:208-227`:

1. `let wearables = Wearables.shared` (`:208`)
2. Exhaustive `switch wearables.registrationState` (`:209`): `.registered` → proceed; `.registering` → throw code 4012 ("complete in Meta AI, press Connect again"); `.available`/`.unavailable` → `try await wearables.startRegistration()` (`:218`) then throw 4012 (user completes in Meta AI; callback returns via `handleUrl`).
3. Only then `AutoDeviceSelector(wearables:)` (`:226`) + `try wearables.createSession(deviceSelector:)` (`:227`).

Vision Bridge — `RayBanManager.swift`: `registrationStateStream()` observation (`:86`), `applyRegistrationState(Wearables.shared.registrationState)` (`:116`, `:141`), `register()` with typed `RegistrationError` catch (`:125-128`), `isRegistered` guard in `start()` that triggers `register()` when unregistered (`:141-148`), then `createSession(deviceSelector:)` (`:216`) with `session.errorPublisher.listen` subscribed **before** `start()` so no error is missed (`:221`, special-cases `.datAppOnTheGlassesUpdateRequired` → `needsGlassesAppUpdate`).

**Race-window note:** even with the precondition, registration can be lost between the check and `createSession` — 1.1.0 makes this explicit by throwing `.notRegistered` (previously it surfaced as a generic error). R0lling's generic `catch` (`:241-247`: stop session, rethrow) handles it safely; CaptureKit should additionally map `.notRegistered` to "re-run the registration flow" rather than a fatal error.

### 4.4 URL callback contract — unchanged

`metaWearablesAction` query-item gate + `Wearables.shared.handleUrl(url)`: R0lling `R0llingApp.swift:29` (gate), `:35` (handleUrl); VB `ClaudeVisionApp.swift:33` (gate), `:41` (handleUrl). `Wearables.configure()` single-call-site pattern: R0lling `R0llingApp.swift:13-24` (static `let`, guarded by `#if canImport(MWDATCore)`), VB `ClaudeVisionApp.swift:12`.

---

## 5. Permissions & telemetry

### 5.1 Camera permission — unchanged in 1.1.0

- `Permission` enum: `camera`, `microphone` (`MWDATCore…swiftinterface:136-138`); `PermissionStatus`: `granted`, `denied` (`:149-151`).
- R0lling: `checkPermissionStatus(.camera)` at `MetaDATStreamBridge.swift:252` (after explicit user confirmation, via `zitaCameraPermissionMetaAIHandoff`) and `:279` (again immediately before stream start, with a session-identity re-guard at `:286-291` because Meta AI may background the app during the permission handoff); `requestPermission(.camera)` at `:260`. The handoff is driven from the UI layer through `MetaGlassesAdapter.requestCameraPermissionAfterUserConfirmation()` (`AppState.swift:358`).
- VB: `checkPermissionStatus(.camera)` `RayBanManager.swift:260`, `requestPermission(.camera)` `:263`.
- No 1.1.0 delta — CaptureKit inherits both call sites as-is.

### 5.2 StreamError thermal/battery/peak-power reporting → feeds P3-T3

1.1.0 makes the SDK emit specific cases when glasses refuse a stream: `StreamError.thermalHot`, `.batteryLow`, `.peakPowerLimit` (instead of `.videoStreamingError`). Full 1.1.0 `StreamError` case list (verified, `MWDATCamera…swiftinterface:458-470`): `internalError`, `deviceNotFound(DeviceIdentifier)`, `deviceNotConnected(DeviceIdentifier)`, `timeout`, `videoStreamingError`, `audioStreamingError`, `permissionDenied`, `hingesClosed`, `thermalHot`, `batteryLow`, `peakPowerLimit`, `photoCaptureFailed`.

**Divergence warning for P3-T3:** `DeviceSessionError` keeps the OLD names — `thermalCritical`, `thermalEmergency`, `peakPowerShutdown`, `batteryCritical` (verified present at `MWDATCore…swiftinterface:385-388`, unchanged from 1.0.1). The two enums intentionally diverge (the StreamError rename happened in DAT 1.0.0; DeviceSessionError was never renamed). Do not conflate them in telemetry mapping.

Current handling is generic in both repos (R0lling `MetaDATStreamBridge.swift:332-334`; VB `RayBanManager.swift:369-380`). **P3-T3 task:** discriminate `thermalHot`/`batteryLow`/`peakPowerLimit` (and optionally `hingesClosed`) into user-facing telemetry — e.g. heat warnings, battery-low retry policy, and distinct UX copy instead of a raw `localizedDescription`.

### 5.3 Device state surface available in 1.1.0 (verified case lists — feeds P3-T3)

All of the following exist in the 1.1.0 `MWDATCore` `.swiftinterface` (added in DAT 1.0.0, unchanged in this delta) and are reachable from `DeviceSession.device` (`MetaDATStreamBridge.swift:439`) or `Device.addDeviceStateListener(_:)`:

| Type | Cases / fields (verified) | Interface line |
|---|---|---|
| `LinkState` | `disconnected`, `connecting`, `connected` | `:88-91` |
| `ChargingState` | `unknown`, `charging`, `notCharging` | `:271-275` |
| `DonState` | `unknown`, `doffed`, `donned` | `:429-433` |
| `HingeState` | `unknown`, `closed`, `open` | `:439-443` |
| `ThermalLevel` | `unknown`, `none`, `light`, `moderate`, `severe`, `critical`, `emergency`, `shutdown` | `:576-584` |
| `DeviceState` (struct) | `linkState`, `compatibility`, `batteryLevel: Int?`, `chargingState`, `donState`, `hingeState`, `thermalLevel` | `:418-426` |
| `Device` accessors | `linkState`, `batteryLevel`, `chargingState`, `donState`, `hingeState`, `thermalLevel` | `:308-323` |

Current usage: R0lling reads only `device?.batteryLevel` (`MetaDATStreamBridge.swift:442`) and `device?.nameOrId()` (`:441`). VB reads `compatibility()`, `linkState`, `batteryLevel` (`RayBanManager.swift:211`). Everything above is available for P3-T3 telemetry (don/hinge state → "glasses worn" gating; charging/battery → capture policy; thermalLevel → proactive stream warnings).

### 5.4 Photo capture (VB HD-snap path, inherited by CaptureKit)

`stream.capturePhoto(format: .jpeg)` returns `Bool` (accepted flag; `MWDATCamera…swiftinterface:181` ObjC / `:352` in 1.0.1 — signature unchanged). Results arrive via `stream.photoDataPublisher` (VB `RayBanManager.swift:349`); failures surface as `StreamError.photoCaptureFailed` on `stream.errorPublisher` after the SDK's new 10s timeout (VB additionally applies its own 3.5s app-level fallback at `:472-480`).

---

## 6. Platform / build facts

- **iOS floor 17.2 — unchanged by this delta.** Verified: `MinimumOSVersion = 17.2` in both slice Info.plists (`MWDATCore.xcframework/ios-arm64/MWDATCore.framework/Info.plist` and `…/ios-arm64_x86_64-simulator/MWDATCore.framework/Info.plist`, via `plutil`). The 15.2 → 17.2 bump happened in DAT **0.9.0** (CHANGELOG §0.9.0 Changed); §1.0.1 states "No developer-facing changes" and §1.1.0 contains no platform-related entry. R0lling's `Package.swift` keeps `.iOS("17.2")` (P1-T1).
- **Repo rename facebook → meta.** Upstream moved `github.com/facebook/meta-wearables-dat-ios` → `github.com/meta/meta-wearables-dat-ios`; the old URL still resolves. **R0lling keeps the `facebook/` URL** (`Package.swift:22`, `Package.resolved` location) — switching would re-resolve the pin for zero functional gain; recorded here as an optional future cleanup. VB likewise keeps `facebook/` (`project.yml:10`).
- **Binary xcframework layout.** 8 modules shipped as `.binaryTarget` xcframeworks (`Package.swift`: `MWDATCamera`, `MWDATCore`, `MWDATDisplay`, `MWDATInputs`, `MWDATMockDevice`, `MWDATMockDeviceTestClient`, `MWDATMotion`, `MWDATSpeech`), each with slices `ios-arm64` + `ios-arm64_x86_64-simulator` (verified via `find`). Built with Xcode 27.1 SDK (`DTSDKName iphoneos27.1`, `DTXcode 2710` — informational). R0lling links only **MWDATCore + MWDATCamera** products, gated `.when(platforms: [.iOS])` (`Package.swift:30-31`).
- **Tag revisions:** `1.0.1` = `0bd369298eef6a980ad0bdb6c8a5502f2c02a08c`; `1.1.0` = `2c772e03e6a2e74282ac6564c2424acf6e58d8f0` (= the `Package.resolved` revision; both verified with `git rev-parse` in the checkout).
- **Tooling:** package manifest is `swift-tools-version: 6.0`; the checkout's `git describe --tags` reports `1.1.0` at HEAD `2c772e0`.

---

## 7. Complete DAT usage index (acceptance criterion)

### 7.1 Grep definition and counts

Canonical grep (task-specified pattern, case-sensitive), over `Sources/` + `Tests/` + `Apps/R0llingApp/Info.plist`, excluding generated build output:

```
grep -rn "MWDAT\|Wearables\|DATCamera\|CameraStream\|meta-wearables" \
  Sources/ Tests/ Apps/R0llingApp/Info.plist --include="*.swift" --include="*.plist" \
  | grep -v build-sim
```

**Result: 81 hits.** Per-file breakdown:

| File | Hits |
|---|---|
| `Apps/R0llingApp/Info.plist` | 1 |
| `Sources/R0lling/App/R0llingApp.swift` | 8 |
| `Sources/R0lling/Buffer/H264AnnexBRemuxer.swift` | 1 |
| `Sources/R0lling/Core/AppErrorTaxonomy.swift` | 1 |
| `Sources/R0lling/Experimental/PersonalizedSovereignEngines.swift` | 1 |
| `Sources/R0lling/Glasses/MetaDATStreamBridge.swift` | 43 |
| `Sources/R0lling/Glasses/MetaGlassesAdapter.swift` | 10 |
| `Tests/R0llingTests/DATVersionUnificationTests.swift` | 16 |
| **Total** | **81** |

The same grep **including** `Apps/R0llingApp/build-sim/` (untracked generated simulator build output: 4 framework/app `Info.plist` copies) returns **86** hits; the 5 generated-artifact hits are excluded from the source usage index and listed here for transparency.

The canonical pattern is case-sensitive, so it does not match lowercase `wearables.*` receiver call sites or bare DAT type names (`DeviceSession`, `Camera`, `StreamConfiguration`, …). **Table B** below covers every such SDK API/type usage site (all in `MetaDATStreamBridge.swift`), and **Table C** covers DAT references outside the grep scope (dependency pins, comment/string-only mentions). Coverage statement: **zero DAT usage without a table row** (81 + 38 + grouped supplementary rows).

### 7.2 Table A — one row per canonical grep hit (81 rows)

| # | file:line | Reference (API / token) | 1.1.0 status | Notes |
|---|---|---|---|---|
| 1 | `Sources/R0lling/Experimental/PersonalizedSovereignEngines.swift:612` | MARK comment 'Wearables (Meta Glasses & Watch)' | n/a — comment | §7 |
| 2 | `Sources/R0lling/Core/AppErrorTaxonomy.swift:30` | comment 'Meta Wearables Hardware Safety & Compliance' | n/a — comment | §7 |
| 3 | `Sources/R0lling/App/R0llingApp.swift:3` | `#if canImport(MWDATCore)` guard | unchanged | §7 |
| 4 | `Sources/R0lling/App/R0llingApp.swift:4` | `import MWDATCore` | unchanged | §7 |
| 5 | `Sources/R0lling/App/R0llingApp.swift:11` | comment: single `Wearables.configure()` guard rationale | n/a — comment | §4.4 |
| 6 | `Sources/R0lling/App/R0llingApp.swift:15` | `try Wearables.configure()` — single call site (static let, once per process) | unchanged | §4.4 |
| 7 | `Sources/R0lling/App/R0llingApp.swift:29` | `metaWearablesAction` query-item gate on open URL | unchanged (URL callback contract) | §4.4 |
| 8 | `Sources/R0lling/App/R0llingApp.swift:35` | `Wearables.shared.handleUrl(url)` | unchanged | §4.4 |
| 9 | `Sources/R0lling/App/R0llingApp.swift:49` | `#if canImport(MWDATCore)` guard (init → configure) | unchanged | §7 |
| 10 | `Sources/R0lling/App/R0llingApp.swift:74` | `#if canImport(MWDATCore)` guard (`.onOpenURL` → handleURL) | unchanged | §7 |
| 11 | `Sources/R0lling/Glasses/MetaGlassesAdapter.swift:25` | comment 'Meta Wearables DAT module' | n/a — comment | §7 |
| 12 | `Sources/R0lling/Glasses/MetaGlassesAdapter.swift:126` | `#if` guard (connect flow) | unchanged | §7 |
| 13 | `Sources/R0lling/Glasses/MetaGlassesAdapter.swift:143` | string 'Meta Wearables DAT SDK' unavailable | n/a — string | §7 |
| 14 | `Sources/R0lling/Glasses/MetaGlassesAdapter.swift:149` | `#if` guard | unchanged | §7 |
| 15 | `Sources/R0lling/Glasses/MetaGlassesAdapter.swift:198` | `#if` guard (stream flow) | unchanged | §7 |
| 16 | `Sources/R0lling/Glasses/MetaGlassesAdapter.swift:211` | string: MWDATCore + MWDATCamera | n/a — string | §7 |
| 17 | `Sources/R0lling/Glasses/MetaGlassesAdapter.swift:224` | `MetaDATStreamBridge.arxiseLiveCameraStream()` | internal — bridge call | §7 |
| 18 | `Sources/R0lling/Glasses/MetaGlassesAdapter.swift:233` | `MetaDATStreamBridge.stamataLiveCameraStream()` | internal — bridge call | §7 |
| 19 | `Sources/R0lling/Glasses/MetaGlassesAdapter.swift:244` | `MetaDATStreamBridge.stamataLiveCameraStream()` | internal — bridge call | §7 |
| 20 | `Sources/R0lling/Glasses/MetaGlassesAdapter.swift:349` | `#if` guard | unchanged | §7 |
| 21 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:3` | `#if canImport(MWDATCore) && canImport(MWDATCamera)` | unchanged | §7 |
| 22 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:4` | `import MWDATCore` | unchanged | §7 |
| 23 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:5` | `import MWDATCamera` | unchanged | §7 |
| 24 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:8` | comment 'Meta Wearables DAT SDK' | n/a — comment | §7 |
| 25 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:10` | comment: MWDATCore + MWDATCamera build requirement | n/a — comment | §7 |
| 26 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:34` | `#if` guard (sessionController) | unchanged | §7 |
| 27 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:38` | comment: MWDATCore/MWDATCamera availability | n/a — comment | §7 |
| 28 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:40` | `#if` guard (einaiSDKDiathesimo) | unchanged | §7 |
| 29 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:72` | `#if` guard (anoixeLiveSession) | unchanged | §7 |
| 30 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:79` | string: MWDATCore/MWDATCamera unavailable | n/a — string | §7 |
| 31 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:87` | `#if` guard (kleiseLiveSession) | unchanged | §7 |
| 32 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:95` | `#if` guard (zitaCameraPermissionMetaAIHandoff) | unchanged | §5.1 |
| 33 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:101` | string: MWDATCore/MWDATCamera | n/a — string | §7 |
| 34 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:108` | `arxiseLiveCameraStream()` declaration (R0lling API; token in name) | internal — R0lling API | §7 |
| 35 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:109` | `#if` guard | unchanged | §7 |
| 36 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:110` | `sessionController.startCameraStream()` | internal — R0lling API | §7 |
| 37 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:115` | string: MWDATCore/MWDATCamera | n/a — string | §7 |
| 38 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:120` | `stamataLiveCameraStream()` declaration | internal — R0lling API | §7 |
| 39 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:121` | `#if` guard | unchanged | §7 |
| 40 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:122` | `sessionController.stopCameraStream()` | internal — R0lling API | §7 |
| 41 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:129` | `#if` guard (diavaseEpomenoVideoFrame) | unchanged | §7 |
| 42 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:135` | string: MWDATCore/MWDATCamera | n/a — string | §7 |
| 43 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:142` | `#if` guard (diavaseEpomenoAudioSample) | unchanged | §7 |
| 44 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:153` | string: MWDATCore/MWDATCamera | n/a — string | §7 |
| 45 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:160` | `#if` guard (diavaseEpomenoIMU) | unchanged | §7 |
| 46 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:171` | string: MWDATCore/MWDATCamera | n/a — string | §7 |
| 47 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:177` | `#if` guard (MetaDATSessionController actor) | unchanged | §7 |
| 48 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:203` | `stopCameraStream()` (open path, session reuse) | internal — R0lling API | §7 |
| 49 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:208` | `Wearables.shared` (registration precondition entry) | unchanged | §4.3 |
| 50 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:251` | `Wearables.shared` (camera permission path) | unchanged | §5.1 |
| 51 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:269` | `startCameraStream()` declaration | internal — R0lling API | §7 |
| 52 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:277` | `stopCameraStream()` (restart path) | internal — R0lling API | §7 |
| 53 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:279` | `Wearables.shared.checkPermissionStatus(.camera)` | unchanged | §5.1 |
| 54 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:295` | `stopCameraStream(ifCurrentID:...)` (frame-buffer failure callback) | internal — R0lling API | §7 |
| 55 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:352` | `stopCameraStream(failureMessage:)` (start-gate failure) | internal — R0lling API | §7 |
| 56 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:359` | `stopCameraStream()` (nextVideoFrame restart) | internal — R0lling API | §7 |
| 57 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:360` | `startCameraStream()` (nextVideoFrame restart) | internal — R0lling API | §7 |
| 58 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:371` | `stopCameraStream()` declaration | internal — R0lling API | §7 |
| 59 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:372` | `stopCameraStream(failureMessage: nil)` | internal — R0lling API | §7 |
| 60 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:375` | `stopCameraStream(failureMessage:)` private declaration | internal — R0lling API | §7 |
| 61 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:395` | `stopCameraStream(ifCurrentID:failureMessage:)` private declaration | internal — R0lling API | §7 |
| 62 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:397` | `stopCameraStream(failureMessage:)` (guarded teardown) | internal — R0lling API | §7 |
| 63 | `Sources/R0lling/Glasses/MetaDATStreamBridge.swift:401` | `stopCameraStream()` (close path) | internal — R0lling API | §7 |
| 64 | `Sources/R0lling/Buffer/H264AnnexBRemuxer.swift:49` | error string mentioning MWDATCore/MWDATCamera + Gen 2 | n/a — string | §7 |
| 65 | `Tests/R0llingTests/DATVersionUnificationTests.swift:6` | comment: Wearables.configure() call-site guard | n/a — comment | §4.4 |
| 66 | `Tests/R0llingTests/DATVersionUnificationTests.swift:7` | comment: MWDAT > CrashReporting removed / Analytics.OptOut | n/a — comment | §2 B1 |
| 67 | `Tests/R0llingTests/DATVersionUnificationTests.swift:45` | regex scanning Package.swift for meta-wearables-dat-ios | unchanged — P1-T1 guard | §6 |
| 68 | `Tests/R0llingTests/DATVersionUnificationTests.swift:50` | assertion message: exactly one meta-wearables-dat-ios dependency | unchanged — P1-T1 guard | §6 |
| 69 | `Tests/R0llingTests/DATVersionUnificationTests.swift:79` | Package.resolved identity check (meta-wearables-dat-ios) | unchanged — P1-T1 guard | §6 |
| 70 | `Tests/R0llingTests/DATVersionUnificationTests.swift:80` | Package.resolved location check (meta-wearables-dat-ios) | unchanged — P1-T1 guard | §6 |
| 71 | `Tests/R0llingTests/DATVersionUnificationTests.swift:82` | assertion: exactly one DAT pin in Package.resolved | unchanged — P1-T1 guard | §6 |
| 72 | `Tests/R0llingTests/DATVersionUnificationTests.swift:88` | MARK comment: Wearables.configure() call site | n/a — comment | §4.4 |
| 73 | `Tests/R0llingTests/DATVersionUnificationTests.swift:90` | `testExactlyOneWearablesConfigureCallSiteAcrossSources()` declaration | unchanged — P1-T1 guard | §4.4 |
| 74 | `Tests/R0llingTests/DATVersionUnificationTests.swift:108` | comment: skip full-line comments containing Wearables.configure( | n/a — comment | §4.4 |
| 75 | `Tests/R0llingTests/DATVersionUnificationTests.swift:110` | `line.contains("Wearables.configure(")` guard logic | unchanged — P1-T1 guard | §4.4 |
| 76 | `Tests/R0llingTests/DATVersionUnificationTests.swift:117` | assertion message: exactly one Wearables.configure() call site | unchanged — P1-T1 guard | §4.4 |
| 77 | `Tests/R0llingTests/DATVersionUnificationTests.swift:130` | Info.plist `root["MWDAT"]` block check | unchanged — P1-T1 guard | §2 B1 |
| 78 | `Tests/R0llingTests/DATVersionUnificationTests.swift:131` | assertion message: MWDAT configuration block kept | unchanged — P1-T1 guard | §2 B1 |
| 79 | `Tests/R0llingTests/DATVersionUnificationTests.swift:135` | assertion: DAT 1.1.0 removed MWDAT > CrashReporting; Analytics.OptOut covers both | unchanged — P1-T1 guard | §2 B1 |
| 80 | `Tests/R0llingTests/DATVersionUnificationTests.swift:139` | assertion: DAT 1.1.0 requires keeping MWDAT > Analytics | unchanged — P1-T1 guard | §2 B1 |
| 81 | `Apps/R0llingApp/Info.plist:57` | `MWDAT` config block (AppLinkURLScheme `com.personal.r0lling://`, MetaAppID `0`, ClientToken empty, TeamID, Analytics.OptOut=true) | unchanged (CrashReporting key removed in P1-T1) | §2 B1, §6 |

### 7.3 Table B — DAT SDK API/type usage sites not matched by the canonical grep tokens

All in `Sources/R0lling/Glasses/MetaDATStreamBridge.swift` (verified: the only file with lowercase `wearables.*` receivers or direct DAT type names; `MetaGlassesAdapter.swift` reaches DAT exclusively through the bridge). Disjoint from Table A line sets.

| file:line | DAT SDK API / type used | 1.1.0 status | Notes |
|---|---|---|---|
| `MetaDATStreamBridge.swift:13` | comment mentioning DeviceSession lifecycle | n/a — comment | §7 |
| `MetaDATStreamBridge.swift:27` | comment mentioning DeviceSession `.started` | n/a — comment | §7 |
| `MetaDATStreamBridge.swift:47` | comment mentioning DAT DeviceSession | n/a — comment | §7 |
| `MetaDATStreamBridge.swift:67` | comment mentioning DAT DeviceSession | n/a — comment | §7 |
| `MetaDATStreamBridge.swift:68` | comment mentioning registration + DeviceSession `.started` | n/a — comment | §4 |
| `MetaDATStreamBridge.swift:181` | `DeviceSession?` property (MWDATCore type) | unchanged | §7 |
| `MetaDATStreamBridge.swift:182` | `Camera?` property (MWDATCamera type) | unchanged | §7 |
| `MetaDATStreamBridge.swift:183` | `ListenerTokenBag?` property (MWDATCore type) | unchanged | §7 |
| `MetaDATStreamBridge.swift:209` | `wearables.registrationState` exhaustive switch (:210-223) | unchanged — cases identical 1.0.1↔1.1.0 | §4.1, §4.3 |
| `MetaDATStreamBridge.swift:218` | `wearables.startRegistration()` | unchanged API; new `.unauthorized` case not discriminated | §4.2 |
| `MetaDATStreamBridge.swift:226` | `AutoDeviceSelector(wearables:)` | unchanged | §4.3 |
| `MetaDATStreamBridge.swift:227` | `wearables.createSession(deviceSelector:)` | changed behavior (1.1.0): throws `.notRegistered` when unregistered; guarded by :209-223 precondition | §2 B2, §4.3 |
| `MetaDATStreamBridge.swift:231` | `newSession.start()` | unchanged | §7 |
| `MetaDATStreamBridge.swift:242` | `newSession.stop()` (error path) | unchanged | §7 |
| `MetaDATStreamBridge.swift:252` | `wearables.checkPermissionStatus(.camera)` | unchanged | §5.1 |
| `MetaDATStreamBridge.swift:260` | `wearables.requestPermission(.camera)` | unchanged | §5.1 |
| `MetaDATStreamBridge.swift:273` | string mentioning DeviceSession started state | n/a — string | §7 |
| `MetaDATStreamBridge.swift:289` | string mentioning DAT DeviceSession change/stop | n/a — string | §7 |
| `MetaDATStreamBridge.swift:306` | `StreamConfiguration(videoCodec: .raw, resolution: .medium, frameRate: 24)` | unchanged | §7 |
| `MetaDATStreamBridge.swift:307` | `Camera` type annotation | unchanged | §7 |
| `MetaDATStreamBridge.swift:309` | `session.addCamera(config:)` | unchanged (consolidated Camera API since 0.9.0) | §7 |
| `MetaDATStreamBridge.swift:313` | string mentioning DeviceSession Camera capability | n/a — string | §7 |
| `MetaDATStreamBridge.swift:323` | `ListenerTokenBag()` | unchanged | §7 |
| `MetaDATStreamBridge.swift:324` | `nextCamera.stream` (Camera.stream) | unchanged | §7 |
| `MetaDATStreamBridge.swift:328` | `stream.videoFramePublisher.listen` | unchanged | §7 |
| `MetaDATStreamBridge.swift:332` | `stream.errorPublisher.listen` (StreamError — generic handling) | reporting changed (1.1.0): thermalHot/batteryLow/peakPowerLimit instead of videoStreamingError; handled generically here | §2 B4, §5.2 |
| `MetaDATStreamBridge.swift:336` | `stream.statePublisher.listen` (StreamState) | unchanged | §7 |
| `MetaDATStreamBridge.swift:348` | `stream.start()` | unchanged | §7 |
| `MetaDATStreamBridge.swift:388` | `currentCamera?.stop()` | unchanged | §7 |
| `MetaDATStreamBridge.swift:402` | `session?.stop()` (close) | unchanged; note 1.1.0: unregistering stops all sessions → `.stopped` | §2 B3 |
| `MetaDATStreamBridge.swift:406` | `waitUntilStarted(_ session: DeviceSession)` — type reference | unchanged | §7 |
| `MetaDATStreamBridge.swift:411` | `session.stateStream()` | unchanged (finishes on `.stopped` since 0.9.0) | §7 |
| `MetaDATStreamBridge.swift:438` | `sessionHandle(for session: DeviceSession)` — type reference | unchanged | §7 |
| `MetaDATStreamBridge.swift:439` | `session.device` (Device?) | unchanged (since 1.0.0) | §5.3 |
| `MetaDATStreamBridge.swift:441` | `device?.nameOrId()` | unchanged | §5.3 |
| `MetaDATStreamBridge.swift:442` | `device?.batteryLevel` | unchanged (since 1.0.0) | §5.3 |
| `MetaDATStreamBridge.swift:571` | `observe(_ state: StreamState)` — MWDATCamera type | unchanged | §7 |
| `MetaDATStreamBridge.swift:647` | `shouldTerminate(for state: StreamState)` — MWDATCamera type | unchanged | §7 |

### 7.4 Table C — DAT references outside the canonical grep scope (dependency pins, comments/strings, indirect calls)

| file(s):line(s) | Reference | Type | Notes |
|---|---|---|---|
| `Package.swift:22` | `.package(url: "https://github.com/facebook/meta-wearables-dat-ios"` | dependency declaration | facebook/ URL kept (upstream rename facebook→meta documented; old URL still resolves) — §6 |
| `Package.swift:23` | `exact: "1.1.0"` | dependency pin | P1-T1 — §6 |
| `Package.swift:30-31` | products `MWDATCore` + `MWDATCamera`, `.when(platforms: [.iOS])` | product linkage | only 2 of 8 SDK modules linked — §6 |
| `Package.resolved:5-11` (repo root) | pin: identity `meta-wearables-dat-ios`, location facebook/ URL, revision `2c772e03…`, version `1.1.0` | dependency pin | P1-T1; = upstream tag 1.1.0 — §6, §8.3 |
| `Apps/R0llingApp/R0llingApp.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved:5-10` | Xcode-side pin, same identity/location/version 1.1.0 | dependency pin | consistent with root pin — §6 |
| `Apps/R0llingApp/project.yml:36` | comment mentioning MWDAT keys (xcodegen drops usage strings/URL scheme/MWDAT keys) | n/a — comment | — §6 |
| `Sources/R0lling/App/AppState.swift:318, 358-361, 366` | UI strings + `glassesAdapter.requestCameraPermissionAfterUserConfirmation()` call (DAT camera-permission handoff via adapter) + comment 'closes the old DAT session' | indirect (adapter → bridge) | §5.1 |
| `Sources/R0lling/App/AppState.swift:1160, 1750` | simulation-sink comments (no live DAT microphone/IMU source) | n/a — comment | §7 |
| `Sources/R0lling/Glasses/GlassesStreamLifecycle.swift:44, 88` | comment/string mentioning DAT-verified background mode | n/a — comment/string | §7 |
| `Sources/R0lling/Glasses/MetaDATH264Encoder.swift:9-16, 40-50, 67, 244` | class name + comments/strings about DAT raw frames (504×896 medium stream) | consumes bridge frames; no direct SDK API | §7 |
| `Sources/R0lling/Glasses/MetaGlassesProtocol.swift:3` | comment (live Meta DAT sensor callbacks not wired) | n/a — comment | §7 |
| `Tests/R0llingTests/MetaGlassesComplianceTests.swift:19-29` | fail-closed tests over `MetaDATStreamBridge` API (anoixeLiveSession / diavaseEpomenoVideoFrame / diavaseEpomenoAudioSample) | bridge-level tests (no canonical tokens) | §7 |
| `Sources/R0lling/AI/AIRouter.swift:164` | comment (live DAT H264-to-image capture feed) | n/a — comment | §7 |
| `Sources/R0lling/Buffer/PlayableClipExporter.swift:6, 9` | comments (DAT remux lives in H264AnnexBRemuxer) | n/a — comment | §7 |
| `Sources/R0lling/Core/FeatureReadinessRegistry.swift:95, 100, 160, 165` | readiness strings mentioning DAT proofs / capture pipeline / telemetry | n/a — string | §5.2, §7 |
| `Sources/R0lling/UI/SettingsView.swift:62, 74` | `MetaDATStreamBridge.einaiLiveYlopoiimeno` flag + UI string | indirect (bridge flag) | §7 |
| `Sources/R0lling/UI/Components.swift:706` | 'SYNTHETIC DATA' string | FALSE POSITIVE — not a DAT reference (matched an exploratory grep only) | excluded |
| `Apps/R0llingApp/build-sim/**` (5 generated grep hits) | untracked simulator build output (framework/app Info.plist copies) | generated artifacts | excluded from source index; counted in §7.1 (86 raw vs 81 source) |

---

## 8. Source references

### 8.1 Upstream CHANGELOG (`.build/checkouts/meta-wearables-dat-ios/CHANGELOG.md`)

- **§1.1.0 (2026-11-20)** — Added / Changed / Deprecated / Removed entries cited throughout §2-§4 above (pause/resume; `DeviceSessionError.notRegistered`; `RegistrationError.unauthorized`; `cancelRegistration(returnToMetaAI:)`; Mock update-requirement switches; `MockDeviceTestClient.kit`/`MockDeviceTestGlasses.services`; MockDevice MCP; createSession precondition; unregistering stops sessions; StreamError thermal/battery/peak reporting; capturePhoto 10s; `testServerUnavailable`; MockVoiceInvocationKit + flat-method deprecations; CrashReporting key removal).
- **§1.0.1 (2026-10-09)** — "No developer-facing changes."
- **§1.0.0 (2026-09-24)** — origin of the `StreamError` case renames (`thermalHot`/`peakPowerLimit`/`batteryLow` replacing `thermalCritical`/`thermalEmergency`/`peakPowerShutdown`/`batteryCritical`), `Device` state accessors (`batteryLevel`, `chargingState`, `donState`, `hingeState`, `thermalLevel`), `Device.addDeviceStateListener`, `handleUrl(_:onRegistrationRequest:)` flow, experimental Inputs/Motion/Speech/VoiceInvocations/PhotoCapture modules.
- **§0.9.0 (2026-08-03)** — iOS 15.2 → **17.2** minimum deployment bump; consolidated `Camera` capability (`addCamera(config:)`, `camera.stream`); `CaptureError` removal (photo failures → `StreamError.photoCaptureFailed`).

### 8.2 `.swiftinterface` files consulted (resolved checkout, `ios-arm64` slices)

Base path: `.build/checkouts/meta-wearables-dat-ios/<Module>.xcframework/ios-arm64/<Module>.framework/Modules/<Module>.swiftmodule/arm64-apple-ios.swiftinterface`

- `MWDATCore`: `RegistrationState` (:181-185), `RegistrationError` (:195-201), `NavigationError` (:118-121 — note: its `notRegistered` case exists in BOTH versions and is unrelated to the new `DeviceSessionError.notRegistered`), `Permission`/`PermissionStatus` (:136-157), `DeviceSessionError` (:377-401, incl. retained thermal cases :385-388 and new `notRegistered` :393), `DeviceSessionState` (:402-), `DeviceSession.pause()/resume()` (:371-372, ObjC :521-522), `RegistrationRequest.cancelRegistration` (:258-259), `Wearables` API (:559-566, :634-661), `LinkState` (:88-91), `ChargingState` (:271-275), `DeviceState` (:418-426), `DonState` (:429-433), `HingeState` (:439-443), `ThermalLevel` (:576-584), `Device` accessors (:308-323).
- `MWDATCamera`: `StreamError` (:458-470), `StreamState` (:479-486), `capturePhoto(format:) -> Bool` (:181 ObjC; :352 in 1.0.1), `capturePhoto(resolution:quality:)` (:332).
- `MWDATMockDevice`: `MockGlassesServices` update-requirement switches (:125-126, :259-260), `MockVoiceInvocationKit` new/deprecated members (:188-198).
- `MWDATMockDeviceTestClient`: `kit` (:15), deprecated flat methods with migration messages (:20-74).

1.0.1 comparisons performed with `git show 1.0.1:<same path>` inside the checkout (DeviceSessionState incl. `paused`; RegistrationState; DeviceSessionError without `notRegistered`; RegistrationError without `unauthorized`; StreamError identical case list; no `pause()`/`resume()`; no `returnToMetaAI`; `capturePhoto(format:) -> Bool` identical).

### 8.3 Upstream revisions

- Tag `1.0.1` = `0bd369298eef6a980ad0bdb6c8a5502f2c02a08c`
- Tag `1.1.0` = `2c772e03e6a2e74282ac6564c2424acf6e58d8f0` (= `Package.resolved` revision, identity `meta-wearables-dat-ios`, location `https://github.com/facebook/meta-wearables-dat-ios`)

### 8.4 Vision Bridge cross-reference (READ-ONLY, `@ 777c6b8`, runs DAT 1.1.0)

- `ios/project.yml:9-11` — `meta-wearables-dat-ios`, `facebook/` URL, `exactVersion: "1.1.0"`.
- `ios/ClaudeVision/Services/RayBanManager.swift` — registration: `:86`, `:90`, `:116`, `:125-128`, `:141-148`; session: `:216` (`createSession`), `:218-232` (`errorPublisher.listen`, `.datAppOnTheGlassesUpdateRequired` special case); permissions: `:260`, `:263`; photo: `:349` (`photoDataPublisher`), `:369-380` (`StreamError` listener), `:468` (`capturePhoto(format: .jpeg)`), `:472-480` (3.5s fallback); update/unregistration: `:506` (`openDATGlassesAppUpdate`), `:516` (`startUnregistration`).
- `ios/ClaudeVision/ClaudeVisionApp.swift:2,12,33,41` — `import MWDATCore`, `Wearables.configure()`, `metaWearablesAction` gate, `handleUrl`.
- `ios/ClaudeVision/Services/FrameSource.swift` — no direct MWDAT/Wearables references (consumes RayBanManager frames); confirms the DAT surface is fully contained in RayBanManager.

### 8.5 R0lling cross-references

- P1-T1 evidence: `docs/merge-evidence/P1-T1/README.md` (+ `g2-tdd.log`, `g3-regression.log`, `g4-independent.log`) — upgrade mechanics, 385/385 tests, sim launch.
- Guard tests: `Tests/R0llingTests/DATVersionUnificationTests.swift` (5 source-level guards: single DAT pin, single `Wearables.configure()` call site, plist contract).
- Lane documentation: `docs/LANE_CLIP_META.md` (referenced by bridge error strings).
