import XCTest
@testable import RollingCaptureKit

// P4-T1 audio-session sequence tests (master plan §8 lines 442-450; §3 audio
// constraint line 99: one owner of the AVAudioSession at any moment — only
// AudioSessionManager configures category/mode/options).
//
// Seam design (macOS-runnable): the production owner logic lives in
// `AudioSessionOwner`, which talks to a platform-independent
// `AudioSessionControlling` backend. The real iOS backend (AVAudioSession) is
// #if os(iOS)-guarded; these tests inject a recording fake, so the full
// activate → TTS → activate → mic → interruption → deactivate sequence runs on
// macOS without a real session.
//
// Invariants pinned here:
//   1. No double configuration: activating with the already-active profile makes
//      ZERO additional backend calls (one setCategory per profile transition).
//   2. Ownership sequencing: the first activation snapshots the system config,
//      profile switches re-apply only on change, interruption resume re-applies
//      once, and the final deactivation releases + restores exactly once.
//   3. Source-level invariant: the two R0lling service files contain no direct
//      session-configuration calls (grep-level invariant pinned at runtime);
//      the owner file remains the only CaptureKit configurator (positive control).
//
// Verbose trace: run with P4T1_TRACE=1 to print every simulated session call
// (used for the G4b sequence-trace artifact).

private let systemDefaultSnapshot = AudioSessionConfigurationSnapshot(
    categoryRawValue: "AVAudioSessionCategorySoloAmbient",
    modeRawValue: "AVAudioSessionModeDefault",
    optionsRawValue: 0)

private struct BackendFailure: Error {}

/// Recording fake backend: logs every simulated session call in order.
private final class RecordingAudioSessionBackend: AudioSessionControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    /// Snapshot returned by snapshotCurrentConfiguration(); nil simulates an
    /// unavailable system configuration (restore then must be skipped).
    var snapshotToReturn: AudioSessionConfigurationSnapshot? = systemDefaultSnapshot
    /// When set, apply(_:) throws this error (activation failure path).
    var applyError: Error?

    var calls: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func snapshotCurrentConfiguration() -> AudioSessionConfigurationSnapshot? {
        record("snapshot")
        return snapshotToReturn
    }

    func apply(_ profile: AudioSessionProfile) throws {
        record("apply(\(Self.describe(profile)))")
        if let applyError { throw applyError }
    }

    func restore(_ snapshot: AudioSessionConfigurationSnapshot) throws {
        record("restore(categoryRawValue=\(snapshot.categoryRawValue), "
            + "modeRawValue=\(snapshot.modeRawValue), optionsRawValue=\(snapshot.optionsRawValue))")
    }

    func setActive(_ active: Bool, notifyOthersOnDeactivation: Bool) throws {
        if active {
            record("setActive(true)")
        } else {
            record("setActive(false, notifyOthersOnDeactivation=\(notifyOthersOnDeactivation))")
        }
    }

    private func record(_ call: String) {
        lock.lock()
        recorded.append(call)
        lock.unlock()
        if ProcessInfo.processInfo.environment["P4T1_TRACE"] == "1" {
            print("[AudioSessionTrace] \(call)")
        }
    }

    /// Human-readable profile description for call-log assertions.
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
}

private let voiceChatCall = "apply(category=playAndRecord, mode=voiceChat, "
    + "options=[defaultToSpeaker, allowBluetooth, allowBluetoothA2DP])"
private let playbackCall = "apply(category=playback, mode=default, options=[mixWithOthers])"
private let restoreCall = "restore(categoryRawValue=AVAudioSessionCategorySoloAmbient, "
    + "modeRawValue=AVAudioSessionModeDefault, optionsRawValue=0)"

final class AudioSessionSequenceTests: XCTestCase {

    private func makeOwner() -> (AudioSessionOwner, RecordingAudioSessionBackend) {
        let backend = RecordingAudioSessionBackend()
        return (AudioSessionOwner(backend: backend), backend)
    }

    // MARK: - Invariant 1: no double configuration

    /// First activation snapshots the system config, then applies the profile and
    /// activates the session — in that order, exactly once each.
    func testFirstActivationCapturesSnapshotThenAppliesAndActivates() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.voiceChatWithBluetooth)
        XCTAssertEqual(backend.calls, ["snapshot", voiceChatCall, "setActive(true)"])
    }

    /// CORE no-double-setCategory pin: repeated activation with the already-active
    /// profile makes ZERO additional backend calls (the triple-configuration bug
    /// re-configured the shared session on every request).
    func testRepeatedSameProfileActivationDoesNotDoubleConfigure() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.voiceChatWithBluetooth)
        try owner.activate(.voiceChatWithBluetooth)
        try owner.activate(.voiceChatWithBluetooth)
        XCTAssertEqual(backend.calls, ["snapshot", voiceChatCall, "setActive(true)"])
    }

    /// Profile switch (e.g. voice chat → TTS playback) re-applies the category but
    /// does NOT redundantly re-activate an already-active session.
    func testProfileSwitchAppliesNewCategoryWithoutRedundantActivation() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.voiceChatWithBluetooth)
        try owner.activate(.playbackMixing)
        XCTAssertEqual(backend.calls, ["snapshot", voiceChatCall, "setActive(true)", playbackCall])
    }

    // MARK: - Invariant 2: ownership sequencing (plan §8 P4-T1 TDD sequence)

    /// The plan's full sequence: activate (mic/voice chat) → TTS (playback) →
    /// activate (mic again) → interruption begun/ended(shouldResume) → deactivate.
    /// Asserts the exact single-owner call order: one snapshot, apply per profile
    /// transition, one activation for the initial request, one re-apply + re-activate
    /// for interruption resume (parity with the oracle's configureForVoiceChat on
    /// resume), then release + restore exactly once.
    func testFullSequenceVoiceChatTTSResumeMicInterruptionDeactivate() throws {
        let (owner, backend) = makeOwner()

        try owner.activate(.voiceChatWithBluetooth)   // assistant mic session starts
        try owner.activate(.playbackMixing)           // TTS speaks (assistant reply)
        try owner.activate(.voiceChatWithBluetooth)   // mic requested again
        owner.handleInterruptionBegan()               // e.g. incoming call — no session calls
        owner.handleInterruptionEnded(shouldResume: true)
        owner.deactivate()

        XCTAssertEqual(backend.calls, [
            "snapshot",
            voiceChatCall,
            "setActive(true)",
            playbackCall,                             // TTS profile switch (no re-activate)
            voiceChatCall,                            // mic profile switch back (no re-activate)
            voiceChatCall,                            // interruption resume re-applies once
            "setActive(true)",                        // ...and re-activates once
            "setActive(false, notifyOthersOnDeactivation=true)",
            restoreCall,
        ])
        // began alone must not add calls: verified by the exact log above (no entry
        // between the mic re-apply and the resume re-apply).
    }

    /// Interruption ended WITHOUT shouldResume does not re-apply or re-activate.
    func testInterruptionEndedWithoutShouldResumeDoesNotReapply() throws {
        let (owner, backend) = makeOwner()
        try owner.activate(.voiceChatWithBluetooth)
        let afterActivate = backend.calls

        owner.handleInterruptionBegan()
        owner.handleInterruptionEnded(shouldResume: false)
        XCTAssertEqual(backend.calls, afterActivate)

        // A later resume still works (interrupted flag cleared by the ended event).
        owner.handleInterruptionBegan()
        owner.handleInterruptionEnded(shouldResume: true)
        XCTAssertEqual(backend.calls, afterActivate + [voiceChatCall, "setActive(true)"])
    }

    /// Interruption events on an idle owner (nothing ever activated) are no-ops —
    /// the owner never activates the session without an outstanding request.
    func testInterruptionEventsOnIdleOwnerAreNoOps() {
        let (owner, backend) = makeOwner()
        owner.handleInterruptionBegan()
        owner.handleInterruptionEnded(shouldResume: true)
        XCTAssertEqual(backend.calls, [])
    }

    /// Deactivation is a no-op while idle; after a full cycle the snapshot is
    /// restored exactly once and further deactivations add nothing.
    func testDeactivateIdleIsNoOpAndRestoreHappensOnce() throws {
        let (owner, backend) = makeOwner()
        owner.deactivate()
        XCTAssertEqual(backend.calls, [])

        try owner.activate(.dictationRecord)
        owner.deactivate()
        XCTAssertEqual(backend.calls, [
            "snapshot",
            "apply(category=record, mode=measurement, options=[duckOthers])",
            "setActive(true)",
            "setActive(false, notifyOthersOnDeactivation=true)",
            restoreCall,
        ])

        owner.deactivate()
        XCTAssertEqual(backend.calls.count, 5) // no extra calls after full teardown
    }

    // MARK: - Failure paths

    /// A failing apply commits nothing: no activation, no restore call, and the owner
    /// stays idle (deactivate is a no-op). The system is provably unchanged when apply
    /// itself throws, so the captured snapshot stays valid and a retry proceeds without
    /// re-snapshotting — no redundant configuration, no stale-restore leak.
    func testActivationFailureDoesNotCommitState() throws {
        let (owner, backend) = makeOwner()
        backend.applyError = BackendFailure()

        XCTAssertThrowsError(try owner.activate(.voiceChatWithBluetooth))
        XCTAssertEqual(backend.calls, ["snapshot", voiceChatCall]) // no setActive, no restore

        owner.deactivate() // idle — must be a no-op
        XCTAssertEqual(backend.calls.count, 2)

        backend.applyError = nil
        try owner.activate(.voiceChatWithBluetooth)
        XCTAssertEqual(backend.calls, [
            "snapshot", voiceChatCall,        // failed attempt (system unchanged → snapshot kept)
            voiceChatCall, "setActive(true)", // retry reuses the kept snapshot (no second snapshot)
        ])
    }

    /// When the system configuration cannot be snapshotted, activation still works
    /// and deactivation skips the restore.
    func testMissingSnapshotSkipsRestoreOnDeactivate() throws {
        let (owner, backend) = makeOwner()
        backend.snapshotToReturn = nil

        try owner.activate(.playbackMixing)
        owner.deactivate()
        XCTAssertEqual(backend.calls, [
            "snapshot",
            playbackCall,
            "setActive(true)",
            "setActive(false, notifyOthersOnDeactivation=true)",
        ]) // no restore entry
    }

    // MARK: - Invariant 3: source-level single-owner pin (grep-level, runtime)

    /// The two R0lling service files must contain NO direct session-configuration
    /// calls — they request activate/deactivate through the CaptureKit owner. The
    /// owner file itself remains the only configurator (positive control). This is
    /// the runtime pin of the G4a static grep proof.
    func testR0llingServiceFilesHaveNoDirectAudioSessionCalls() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Tests/RollingCaptureKitTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repository root

        let serviceFiles = [
            "Sources/R0lling/Speech/SpeechTranscriptionService.swift",
            "Sources/R0lling/Core/SovereignOSServices.swift",
        ]
        for relativePath in serviceFiles {
            let url = repoRoot.appendingPathComponent(relativePath)
            let content = try String(contentsOf: url, encoding: .utf8)
            XCTAssertFalse(content.contains("setCategory"),
                "\(relativePath) must not call setCategory directly (P4-T1 single-owner rule)")
            XCTAssertFalse(content.contains("setActive"),
                "\(relativePath) must not call setActive directly (P4-T1 single-owner rule)")
        }

        // Positive control: the owner file is where configuration lives.
        let ownerURL = repoRoot.appendingPathComponent(
            "Sources/RollingCaptureKit/Audio/AudioSessionManager.swift")
        let ownerContent = try String(contentsOf: ownerURL, encoding: .utf8)
        XCTAssertTrue(ownerContent.contains("setCategory"),
            "AudioSessionManager must remain the single configurator")
    }
}