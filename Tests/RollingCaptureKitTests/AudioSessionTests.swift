import XCTest
@testable import RollingCaptureKit

// P4-T3 interruption & route resilience tests (master plan §8 lines 462-470).
// Contract: interruption begun/ended, route change, media services reset → restore
// correctly, WITHOUT zombie listening. Depends on P4-T1 (commit d997da4): the single
// AVAudioSession owner in Sources/RollingCaptureKit/Audio/AudioSessionManager.swift.
//
// These are CHARACTERIZATION + RESILIENCE proofs, not new-behavior TDD: P4-T1 already
// implemented the owner logic, so most tests pin existing behavior (immediate green is
// accounted as characterization per plan §6.1 — see docs/merge-evidence/P4-T3/g2-tdd.log).
// Where a test pins behavior that GAPs the P4-T3 contract, it is marked with a FINDING
// reference (F-P4T3-n) and the gap is documented in docs/merge-evidence/P4-T3/README.md.
// No Sources/** edits are made by P4-T3 (R12 — the owner is P4-T1's committed work).
//
// P4-T2 DEV-8 REMEDIATION (this file's narrow amendment): the four repro tests that
// pinned the FINDING behavior as characterization (7/11/12/16 — F-P4T3-1/2/3) are
// UPDATED here to pin the CORRECT post-fix owner behavior. The owner fixes live in
// Sources/RollingCaptureKit/Audio/AudioSessionManager.swift (P4-T2 owns Audio/**);
// no other assertion in this file is weakened. Mapping:
//   F-P4T3-1 → testMediaServicesResetObserverRegistered_pinnedF1Fixed
//            + testMediaServicesResetClearsStaleClaim_pinnedF1Fixed
//   F-P4T3-2 → testActivationDuringInterruptionPreservesPendingResume_pinnedF2Fixed
//   F-P4T3-3 → testReactivationAfterNonResumedInterruptionRecovers_pinnedF3Fixed
//
// Seam notes (R9 — read the owner code before asserting):
//   - The platform-independent core `AudioSessionOwner` + `AudioSessionControlling` seam
//     (AudioSessionManager.swift lines 102-211) is what runs on macOS, exactly like
//     AudioSessionSequenceTests.swift (P4-T1). The iOS facade `AudioSessionManager`
//     (#if os(iOS), lines 215-426) parses the real AVAudioSession notification payloads
//     (userInfo → InterruptionType/InterruptionOptions) and is NOT instantiable on macOS.
//   - Notification simulation therefore follows the facade handler's dispatch order
//     (handleInterruption, lines 397-424): began → owner.handleInterruptionBegan();
//     ended + shouldResume → owner.handleInterruptionEnded(shouldResume: true) followed
//     by Bluetooth re-routing (facade-only, iOS); ended without shouldResume →
//     owner.handleInterruptionEnded(shouldResume: false). The facade's payload parsing
//     and Notification.Name posting are characterized by source-level pins below
//     (P4-T1 invariant-3 pattern) + the evidence logs, not by macOS runtime execution.
//   - OS-side truth is modeled in the fake: an interruption began or a media-services
//     reset DEACTIVATES the system session and (for reset) reverts the configuration —
//     the owner is only told via the interruption calls. "No zombie listening" is then
//     provable: after teardown, nothing may re-activate the session unless a resume or
//     a fresh activation request happens.
//
// Verbose trace: run with P4T1_TRACE=1 (or P4T3_TRACE=1) to print every simulated
// session call and OS-side simulation event (used for the G4 sequence-trace artifact).

private let systemDefaultSnapshot = AudioSessionConfigurationSnapshot(
    categoryRawValue: "AVAudioSessionCategorySoloAmbient",
    modeRawValue: "AVAudioSessionModeDefault",
    optionsRawValue: 0)

/// Recording fake backend with a modeled system state (P4-T1's RecordingAudioSessionBackend
/// extended): the call log uses the SAME string format as P4-T1 for trace comparability,
/// and the modeled state (active flag + current configuration) lets tests simulate OS-side
/// events — interruption teardown, media-services reset — that the owner is not told about.
private final class ResilienceFakeBackend: AudioSessionControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    // Modeled system configuration (raw-value strings mirror AVFoundation constants;
    // optionsRawValue uses the SAME synthetic bit layout as AudioSessionProfile.Options —
    // simulation-internal only, not iOS wire values).
    private var systemCategoryRawValue = "AVAudioSessionCategorySoloAmbient"
    private var systemModeRawValue = "AVAudioSessionModeDefault"
    private var systemOptionsRawValue: UInt = 0
    /// Modeled "is the system session active" flag. Updated by setActive(_:) calls AND
    /// directly by tests via the simulate* helpers (OS-side events).
    private var systemActive = false

    var calls: [String] { withLock { recorded } }
    var systemActiveFlag: Bool { withLock { systemActive } }
    var systemCategory: String { withLock { systemCategoryRawValue } }

    func snapshotCurrentConfiguration() -> AudioSessionConfigurationSnapshot? {
        record("snapshot")
        let (category, mode, options) = withLock { (systemCategoryRawValue, systemModeRawValue, systemOptionsRawValue) }
        return AudioSessionConfigurationSnapshot(
            categoryRawValue: category, modeRawValue: mode, optionsRawValue: options)
    }

    func apply(_ profile: AudioSessionProfile) throws {
        record("apply(\(Self.describe(profile)))")
        withLock {
            systemCategoryRawValue = Self.categoryRawValue(profile.category)
            systemModeRawValue = Self.modeRawValue(profile.mode)
            systemOptionsRawValue = profile.options.rawValue
        }
    }

    func restore(_ snapshot: AudioSessionConfigurationSnapshot) throws {
        record("restore(categoryRawValue=\(snapshot.categoryRawValue), "
            + "modeRawValue=\(snapshot.modeRawValue), optionsRawValue=\(snapshot.optionsRawValue))")
        withLock {
            systemCategoryRawValue = snapshot.categoryRawValue
            systemModeRawValue = snapshot.modeRawValue
            systemOptionsRawValue = snapshot.optionsRawValue
        }
    }

    func setActive(_ active: Bool, notifyOthersOnDeactivation: Bool) throws {
        if active {
            record("setActive(true)")
        } else {
            record("setActive(false, notifyOthersOnDeactivation=\(notifyOthersOnDeactivation))")
        }
        withLock { systemActive = active }
    }

    // MARK: - OS-side event simulation (test-driven; the owner is NOT notified)

    /// Simulates the OS deactivating the app's session (e.g. an interruption began and
    /// the system tore the session down). The owner learns nothing about this state
    /// change beyond the interruption calls the test then makes.
    func simulateSystemTeardown() {
        withLock { systemActive = false }
        traceSim("OS-side teardown: system session deactivated (e.g. interruption began)")
    }

    /// Simulates AVAudioSessionMediaServicesWereResetNotification: the system reverts
    /// the category/mode/options to defaults and invalidates (deactivates) the session.
    /// The facade observes this notification and calls owner.handleMediaServicesReset()
    /// (F-P4T3-1 fix); on macOS the test drives that owner call directly.
    func simulateMediaServicesReset() {
        withLock {
            systemCategoryRawValue = "AVAudioSessionCategorySoloAmbient"
            systemModeRawValue = "AVAudioSessionModeDefault"
            systemOptionsRawValue = 0
            systemActive = false
        }
        traceSim("OS-side media services reset: configuration reverted to defaults, session invalidated")
    }

    // MARK: - Internals

    private func record(_ call: String) {
        withLock { recorded.append(call) }
        if ProcessInfo.processInfo.environment["P4T1_TRACE"] == "1"
            || ProcessInfo.processInfo.environment["P4T3_TRACE"] == "1" {
            print("[AudioSessionTrace] \(call)")
        }
    }

    private func traceSim(_ event: String) {
        if ProcessInfo.processInfo.environment["P4T1_TRACE"] == "1"
            || ProcessInfo.processInfo.environment["P4T3_TRACE"] == "1" {
            print("[AudioSessionTrace:sim] \(event)")
        }
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// Human-readable profile description — IDENTICAL format to P4-T1's fake so call
    /// logs and trace artifacts are comparable across both test files.
    private static func describe(_ profile: AudioSessionProfile) -> String {
        var optionNames: [String] = []
        if profile.options.contains(.defaultToSpeaker) { optionNames.append("defaultToSpeaker") }
        if profile.options.contains(.allowBluetooth) { optionNames.append("allowBluetooth") }
        if profile.options.contains(.allowBluetoothA2DP) { optionNames.append("allowBluetoothA2DP") }
        if profile.options.contains(.duckOthers) { optionNames.append("duckOthers") }
        if profile.options.contains(.mixWithOthers) { optionNames.append("mixWithOthers") }
        return "category=\(profile.category), mode=\(profile.mode), "
            + "options=[\(optionNames.joined(separator: ", "))]"
    }

    private static func categoryRawValue(_ value: AudioSessionProfile.Category) -> String {
        switch value {
        case .playAndRecord: return "AVAudioSessionCategoryPlayAndRecord"
        case .record: return "AVAudioSessionCategoryRecord"
        case .playback: return "AVAudioSessionCategoryPlayback"
        }
    }

    private static func modeRawValue(_ value: AudioSessionProfile.Mode) -> String {
        switch value {
        case .default: return "AVAudioSessionModeDefault"
        case .voiceChat: return "AVAudioSessionModeVoiceChat"
        case .measurement: return "AVAudioSessionModeMeasurement"
        }
    }
}

private let voiceChatCall = "apply(category=playAndRecord, mode=voiceChat, "
    + "options=[defaultToSpeaker, allowBluetooth, allowBluetoothA2DP])"
private let playbackCall = "apply(category=playback, mode=default, options=[mixWithOthers])"
private let dictationCall = "apply(category=record, mode=measurement, options=[duckOthers])"
private let activateCall = "setActive(true)"
private let deactivateCall = "setActive(false, notifyOthersOnDeactivation=true)"
private let restoreCall = "restore(categoryRawValue=AVAudioSessionCategorySoloAmbient, "
    + "modeRawValue=AVAudioSessionModeDefault, optionsRawValue=0)"

final class AudioSessionTests: XCTestCase {

    private func makeOwner() -> (AudioSessionOwner, ResilienceFakeBackend) {
        let backend = ResilienceFakeBackend()
        return (AudioSessionOwner(backend: backend), backend)
    }

    /// Repo root for the source-level pins (P4-T1 invariant-3 pattern).
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Tests/RollingCaptureKitTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repository root
    }

    private func ownerSourceContent() throws -> String {
        try String(contentsOf: repoRoot.appendingPathComponent(
            "Sources/RollingCaptureKit/Audio/AudioSessionManager.swift"), encoding: .utf8)
    }

    /// Slice of the owner source between two markers (nil when a marker moved — the
    /// pin then fails loudly, forcing re-characterization instead of passing silently).
    private func slice(_ content: String, from startMarker: String, to endMarker: String) -> String? {
        guard let start = content.range(of: startMarker),
              let end = content.range(of: endMarker, range: start.upperBound..<content.endIndex)
        else { return nil }
        return String(content[start.lowerBound..<end.lowerBound])
    }

    // MARK: - A. Interruption lifecycle & resume semantics (handoff item 1)

    /// CONTRACT: interruption begun makes ZERO session calls while a profile is active —
    /// the owner only marks itself interrupted (AudioSessionManager.swift:191-196). The
    /// OS-side teardown is simulated separately (the fake's systemActive flag), proving
    /// the owner neither re-applies nor re-activates during the interruption.
    func testInterruptionBeganWhileActiveMakesNoSessionCalls() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.voiceChatWithBluetooth)
        let afterActivate = backend.calls

        owner.handleInterruptionBegan()

        XCTAssertEqual(backend.calls, afterActivate)
        XCTAssertEqual(afterActivate, ["snapshot", voiceChatCall, activateCall])
    }

    /// HANDOFF ITEM 1 (P4-T1 deviation pin): resume re-applies the ACTIVE profile —
    /// here playbackMixing (TTS), NOT voiceChatWithBluetooth. The vision-bridge oracle
    /// unconditionally re-configured voiceChat on resume; the owner resumes whatever
    /// profile is currently claimed (AudioSessionManager.swift:198-210).
    func testResumeReappliesActiveProfileNotVoiceChat() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.playbackMixing)

        owner.handleInterruptionBegan()
        owner.handleInterruptionEnded(shouldResume: true)

        XCTAssertEqual(backend.calls, [
            "snapshot", playbackCall, activateCall,
            playbackCall, activateCall, // resume: re-apply the ACTIVE profile + re-activate
        ])
        XCTAssertFalse(backend.calls.contains(voiceChatCall),
            "resume must NOT unconditionally re-configure voiceChat (oracle deviation is intentional)")
    }

    /// HANDOFF ITEM 1 (second profile): resume also works for the dictation profile —
    /// the resumed configuration is record/measurement/duckOthers, never voiceChat.
    func testResumeReappliesDictationRecordProfile() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.dictationRecord)

        owner.handleInterruptionBegan()
        owner.handleInterruptionEnded(shouldResume: true)

        XCTAssertEqual(backend.calls, [
            "snapshot", dictationCall, activateCall,
            dictationCall, activateCall,
        ])
    }

    /// Resume re-applies and re-activates even when the profile did NOT change —
    /// the system may have torn the session down during the interruption
    /// (AudioSessionManager.swift:205-207 comment; parity with the oracle's
    /// configureForVoiceChat-on-resume).
    func testResumeReappliesAndReactivatesEvenWhenProfileUnchanged() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.voiceChatWithBluetooth)

        owner.handleInterruptionBegan()
        owner.handleInterruptionEnded(shouldResume: true)

        XCTAssertEqual(backend.calls, [
            "snapshot", voiceChatCall, activateCall,
            voiceChatCall, activateCall, // unconditional re-apply + re-activate on resume
        ])
    }

    /// HANDOFF ITEM 4 (zombie proof): interruption ended WITHOUT shouldResume after an
    /// OS-side teardown must NOT re-apply or re-activate — the fake's modeled system
    /// session stays inactive (no zombie listening / no phantom activation).
    func testNoZombieReactivationAfterInterruptionEndedWithoutResume() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.voiceChatWithBluetooth)
        XCTAssertTrue(backend.systemActiveFlag)

        backend.simulateSystemTeardown() // OS-side: interruption began tore the session down
        owner.handleInterruptionBegan()
        owner.handleInterruptionEnded(shouldResume: false)

        XCTAssertEqual(backend.calls, ["snapshot", voiceChatCall, activateCall]) // nothing added
        XCTAssertFalse(backend.systemActiveFlag, "session must stay inactive — no zombie re-activation")
    }

    /// An ended event WITHOUT a preceding began is a no-op (guard isInterrupted,
    /// AudioSessionManager.swift:201) — a stray ended notification must never
    /// resurrect or re-configure anything.
    func testEndedWithoutPriorBeganIsNoOp() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.voiceChatWithBluetooth)
        let afterActivate = backend.calls

        owner.handleInterruptionEnded(shouldResume: true)

        XCTAssertEqual(backend.calls, afterActivate)
    }

    /// F-P4T3-2 FIXED (P4-T2 DEV-8): activating a DIFFERENT profile during an
    /// interruption applies it but does NOT re-activate (wasIdle == false) and — the
    /// fix — PRESERVES the pending resume: ended(shouldResume: true) then re-applies
    /// the NEW profile and re-activates once, so the session never stays
    /// configured-but-inactive after an OS-side teardown. (Previously activate()
    /// cleared the pending resume, orphaning it.)
    func testActivationDuringInterruptionPreservesPendingResume_pinnedF2Fixed() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.voiceChatWithBluetooth)

        owner.handleInterruptionBegan()
        backend.simulateSystemTeardown() // OS-side teardown during the interruption
        try owner.activate(.playbackMixing) // e.g. TTS requested while the call is up

        XCTAssertEqual(backend.calls, [
            "snapshot", voiceChatCall, activateCall,
            playbackCall, // applied, but NOT re-activated (session was not idle)
        ])

        owner.handleInterruptionEnded(shouldResume: true) // pending resume SURVIVED the activation

        XCTAssertEqual(backend.calls, [
            "snapshot", voiceChatCall, activateCall,
            playbackCall,
            playbackCall, activateCall, // resume re-applies the NEW profile + re-activates once
        ])
        XCTAssertTrue(backend.systemActiveFlag,
            "F-P4T3-2 FIXED: the session ends up active with the new profile — no configured-but-inactive state")
    }

    /// HANDOFF ITEM 4 (zombie proof): after deactivate(), interruption events never
    /// re-activate the session — an ended(shouldResume: true) with no outstanding claim
    /// adds ZERO calls (idle guard at :194 + isInterrupted guard at :201).
    func testInterruptionEndedAfterDeactivateNeverReactivates() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.voiceChatWithBluetooth)
        owner.deactivate()
        let afterDeactivate = backend.calls

        owner.handleInterruptionBegan()
        owner.handleInterruptionEnded(shouldResume: true)

        XCTAssertEqual(backend.calls, afterDeactivate)
        XCTAssertFalse(backend.systemActiveFlag)
    }

    /// Deactivating DURING an interruption cancels the pending resume (deactivate clears
    /// isInterrupted, AudioSessionManager.swift:188): the later ended(shouldResume: true)
    /// is a no-op — a released session is never resurrected (no zombie listening).
    func testDeactivateDuringInterruptionClearsPendingResume() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.voiceChatWithBluetooth)

        owner.handleInterruptionBegan()
        owner.deactivate() // released mid-interruption
        let afterDeactivate = backend.calls

        owner.handleInterruptionEnded(shouldResume: true)

        XCTAssertEqual(backend.calls, afterDeactivate)
        XCTAssertEqual(afterDeactivate, [
            "snapshot", voiceChatCall, activateCall, deactivateCall, restoreCall,
        ])
        XCTAssertFalse(backend.systemActiveFlag)
    }

    // MARK: - B. Route changes (handoff item 2 — facade-level, source-pinned)

    /// HANDOFF ITEM 2 (characterization): route-change handling lives in the iOS facade
    /// only (#if os(iOS) — not runtime-testable on macOS), so it is pinned at source
    /// level (P4-T1 invariant-3 pattern): a route change NEVER touches owner state,
    /// category/mode or activation. newDeviceAvailable → Bluetooth mic re-routing via
    /// setPreferredInput (route selection, not category configuration); oldDeviceUnavailable
    /// → log-only fallback (the system routes to the built-in mic; recording continuity is
    /// system/recorder-level, outside the owner seam — no zombie listening is introduced
    /// or prevented by the owner). AudioSessionManager.swift:361-395.
    func testRouteChangeHandlerCharacterization() throws {
        let content = try ownerSourceContent()

        // Both observers are registered by the facade.
        XCTAssertTrue(content.contains("AVAudioSession.interruptionNotification"))
        XCTAssertTrue(content.contains("AVAudioSession.routeChangeNotification"))

        // The route handler: new device → Bluetooth mic routing; old device → log-only.
        let routeHandler = slice(content,
            from: "@objc private func handleRouteChange",
            to: "@objc private func handleInterruption")
        XCTAssertNotNil(routeHandler, "handleRouteChange marker moved — re-characterize the facade")
        guard let routeHandler else { return }
        XCTAssertTrue(routeHandler.contains("case .newDeviceAvailable:"))
        XCTAssertTrue(routeHandler.contains("routeToBluetoothMicIfAvailable()"))
        XCTAssertTrue(routeHandler.contains("case .oldDeviceUnavailable:"))
        XCTAssertTrue(routeHandler.contains("falling back to iPhone mic"),
            "oldDeviceUnavailable must stay a log-only fallback (system re-routes automatically)")

        // Route changes never re-configure or re-request the profile.
        XCTAssertFalse(routeHandler.contains("owner.activate"))
        XCTAssertFalse(routeHandler.contains("owner.deactivate"))
        XCTAssertFalse(routeHandler.contains("setCategory"))

        // The platform-independent owner core has NO route concept at all: category/mode
        // are untouched by route changes (Bluetooth connect/disconnect).
        let ownerCore = slice(content,
            from: "final class AudioSessionOwner",
            to: "// MARK: - iOS real backend")
        XCTAssertNotNil(ownerCore, "AudioSessionOwner marker moved — re-characterize the core")
        guard let ownerCore else { return }
        XCTAssertFalse(ownerCore.contains("route"),
            "route handling must stay facade-level; the owner core must remain route-agnostic")
    }

    // MARK: - C. Media services reset (contract item 3 — F-P4T3-1 FIXED by P4-T2)

    /// F-P4T3-1 FIXED (P4-T2 DEV-8, static pin): the facade now observes
    /// AVAudioSession.mediaServicesWereResetNotification and routes it to the owner
    /// core's platform-independent handleMediaServicesReset() (macOS-testable seam),
    /// which clears the stale claim so the next activation starts fresh. (Previously
    /// no observer existed — setupNotifications watched only interruption + route.)
    func testMediaServicesResetObserverRegistered_pinnedF1Fixed() throws {
        let content = try ownerSourceContent()
        XCTAssertTrue(content.contains("AVAudioSession.mediaServicesWereResetNotification"),
            "F-P4T3-1 FIXED: the facade must observe the media-services-reset notification")

        let setup = slice(content,
            from: "private func setupNotifications",
            to: "@objc private func handleRouteChange")
        XCTAssertNotNil(setup, "setupNotifications marker moved — re-characterize the facade")
        XCTAssertTrue(setup?.contains("handleMediaServicesReset") == true,
            "setupNotifications must register the reset observer")

        let ownerCore = slice(content,
            from: "final class AudioSessionOwner",
            to: "// MARK: - iOS real backend")
        XCTAssertNotNil(ownerCore, "AudioSessionOwner marker moved — re-characterize the core")
        XCTAssertTrue(ownerCore?.contains("func handleMediaServicesReset") == true,
            "the owner core must expose a platform-independent reset handler (macOS-testable seam)")
    }

    /// F-P4T3-1 FIXED (P4-T2 DEV-8, runtime repro — was the stale-claim repro): after a
    /// simulated media-services reset the facade's owner call clears the claim (no
    /// backend calls — the system already reverted everything), so re-activating the
    /// SAME profile is a full fresh start (re-snapshot + apply + activate) instead of
    /// a no-op against the torn-down session. No silent-failure zombie state.
    func testMediaServicesResetClearsStaleClaim_pinnedF1Fixed() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.voiceChatWithBluetooth)
        XCTAssertTrue(backend.systemActiveFlag)

        backend.simulateMediaServicesReset() // OS-side reset; owner learns via the facade observer
        owner.handleMediaServicesReset()    // what the facade does on the notification (the fix)

        try owner.activate(.voiceChatWithBluetooth) // app re-requests the same profile

        XCTAssertEqual(backend.calls, [
            "snapshot", voiceChatCall, activateCall,
            "snapshot", voiceChatCall, activateCall, // claim cleared → fresh re-snapshot + apply + activate
        ])
        XCTAssertTrue(backend.systemActiveFlag,
            "F-P4T3-1 FIXED: re-activation after reset fully restores the session — no stale claim")
        XCTAssertEqual(backend.systemCategory, "AVAudioSessionCategoryPlayAndRecord",
            "system configuration is re-applied (no silent-failure zombie state)")
    }

    /// RESILIENCE (partial mitigation for F-P4T3-1): deactivate() + a fresh activate()
    /// always recovers from the stale state — deactivate releases once (it only guards
    /// activeProfile != nil, which the stale claim satisfies) and the next activation
    /// re-snapshots, re-applies and re-activates. Recovery requires an explicit
    /// deactivate; nothing in the owner triggers it automatically after a reset.
    func testDeactivateAfterResetRecoversFully() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.voiceChatWithBluetooth)
        backend.simulateMediaServicesReset()

        owner.deactivate() // recovers: full release of the stale claim
        try owner.activate(.voiceChatWithBluetooth) // fresh start

        XCTAssertEqual(backend.calls, [
            "snapshot", voiceChatCall, activateCall,
            deactivateCall, restoreCall, // release of the stale claim (restore once)
            "snapshot", voiceChatCall, activateCall, // fresh: re-snapshot + apply + activate
        ])
        XCTAssertTrue(backend.systemActiveFlag)
    }

    // MARK: - D. No-claim-stack limitation & full release (handoff item 3)

    /// HANDOFF ITEM 3 (pin): the owner is a SINGLE SLOT, not a claim stack — activating
    /// profile B while A is active silently replaces A (last wins), and deactivate()
    /// fully releases the session exactly once (no per-claim release for the overwritten
    /// profile). This matches the pre-merge per-service behavior documented in P4-T1's
    /// evidence ("Known limitation ... no claim stack"); a claim stack remains a future
    /// candidate only if device testing shows nested-activation needs. A subsequent
    /// activation starts fresh (re-snapshot), proving the release is complete.
    func testDeactivateFullyReleasesSingleSlotNoClaimStack() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.voiceChatWithBluetooth) // e.g. assistant mic claim
        try owner.activate(.dictationRecord)        // second service replaces it — no stack

        owner.deactivate()

        XCTAssertEqual(backend.calls, [
            "snapshot", voiceChatCall, activateCall,
            dictationCall,                          // profile switch: apply only (no re-activate)
            deactivateCall, restoreCall,            // ONE full release for the single active claim
        ])
        XCTAssertFalse(backend.systemActiveFlag)

        // The release is complete: a new activation re-snapshots from scratch.
        try owner.activate(.voiceChatWithBluetooth)
        XCTAssertEqual(backend.calls, [
            "snapshot", voiceChatCall, activateCall,
            dictationCall,
            deactivateCall, restoreCall,
            "snapshot", voiceChatCall, activateCall, // fresh snapshot — full release proven
        ])
    }

    /// CONTRACT "restore correctly": an interruption resume does NOT double the teardown —
    /// after resume (re-apply + re-activate) a single deactivate() releases and restores
    /// exactly once.
    func testResumeThenDeactivateReleasesExactlyOnce() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.voiceChatWithBluetooth)

        owner.handleInterruptionBegan()
        owner.handleInterruptionEnded(shouldResume: true)
        owner.deactivate()

        XCTAssertEqual(backend.calls, [
            "snapshot", voiceChatCall, activateCall,
            voiceChatCall, activateCall,             // resume: re-apply + re-activate once
            deactivateCall, restoreCall,             // release + restore exactly once
        ])
    }

    // MARK: - E. Reactivation after a non-resumed interruption (F-P4T3-3 FIXED by P4-T2)

    /// F-P4T3-3 FIXED (P4-T2 DEV-8): after ended(shouldResume: false) the owner
    /// neutralizes the claim (the system tore the session down and will not hand it
    /// back) WITHOUT backend calls — a subsequent same-profile activation is no longer
    /// a no-op: it re-applies + re-activates (robust recovery). activeProfile is kept
    /// for restore fidelity; the neutralization is transient (a later resume cycle
    /// behaves normally). Previously the stale claim made re-activation silently do
    /// nothing against the torn-down session (recovery required deactivate()).
    func testReactivationAfterNonResumedInterruptionRecovers_pinnedF3Fixed() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.voiceChatWithBluetooth)

        backend.simulateSystemTeardown() // OS-side: the call tore the session down
        owner.handleInterruptionBegan()
        owner.handleInterruptionEnded(shouldResume: false)

        // The non-resumed end added NO backend calls (nothing safe to call on a session
        // the system already tore down) — but it neutralized the claim.
        XCTAssertEqual(backend.calls, ["snapshot", voiceChatCall, activateCall])

        try owner.activate(.voiceChatWithBluetooth) // assistant re-requests the same profile

        XCTAssertEqual(backend.calls, [
            "snapshot", voiceChatCall, activateCall,
            voiceChatCall, activateCall, // robust re-activation of the neutralized claim
        ])
        XCTAssertTrue(backend.systemActiveFlag,
            "F-P4T3-3 FIXED: session is active again after re-activation — no silent-failure zombie state")

        // The neutralization is transient: the next interruption cycle behaves normally.
        owner.handleInterruptionBegan()
        owner.handleInterruptionEnded(shouldResume: true)
        XCTAssertEqual(backend.calls.count, 7, "resume re-applies + re-activates exactly once")
        XCTAssertTrue(backend.systemActiveFlag)
    }
}