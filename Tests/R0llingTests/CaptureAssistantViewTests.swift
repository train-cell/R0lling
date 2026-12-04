import XCTest
@testable import R0lling
import RollingCaptureKit

// P6-T1 (master plan §8): "Ενοποίηση του Vision Bridge UI μέσα στην εφαρμογή" —
// the assistant destination view-model contract. TDD red-first per plan §6: these tests
// pin the CaptureAssistantViewModel state machine (connection mirroring, mic button
// routing, snap gating, reset confirmation, error banners, mode picker, device telemetry,
// preview presentation) through INJECTABLE PROTOCOL SEAMS + fakes, so the whole contract
// runs on macOS `swift test` without UIKit/DAT/bridge (the SwiftUI view stays thin; the
// live session conformer is #if-guarded and wired by CaptureAssistantServiceFactory).
//
// Contract oracles (read, not invented):
//   - vision-bridge/ios/ClaudeVision/Views/{ContentView,TranscriptView}.swift (R10 read-only):
//     mic routing (busy→interrupt, connected→toggleListening, disconnected→connect),
//     snap gating (!isConnected || isProcessing → disabled), reset confirmation when the
//     transcript is non-empty, banner priority (live transcription > thinking status),
//     mic captions/labels semantics, battery-honest top bar. Functionality adapted to
//     R0llingTheme + the existing architecture — not verbatim copies.
//   - P4-T2 handoff: server-STT injection + .textOnly consumption (live conformer).
//   - P5-T3 handoff: pairing double-consumer gating (Session/** not owned → handoff doc).
//   - P3-T3: telemetry panel embed + honest no-data states (never fabricated values).

// MARK: - Test-local fakes (implement the P6-T1 seams)

/// Scriptable fake for the assistant session seam. Records every intent call and pushes
/// snapshots through the observing handler, mirroring how the live conformer mirrors
/// CaptureSessionViewModel's published state.
@MainActor
private final class FakeCaptureAssistantSession: CaptureAssistantSessioning {
    var snapshot = CaptureAssistantSnapshot()
    private var handler: ((CaptureAssistantSnapshot) -> Void)?

    private(set) var connectCallCount = 0
    private(set) var toggleListeningCallCount = 0
    private(set) var interruptSpeakingCallCount = 0
    private(set) var snapHighResCallCount = 0
    private(set) var resetConversationCallCount = 0

    var latestFrame: Data?

    /// F-P5T4-3 test hook: hold connect() suspended so a second intent can be issued
    /// while the first connect is still in flight.
    var connectShouldSuspend = false
    private var connectContinuation: CheckedContinuation<Void, Never>?

    func releaseConnect() {
        connectContinuation?.resume()
        connectContinuation = nil
    }

    func startObserving(handler: @escaping (CaptureAssistantSnapshot) -> Void) {
        self.handler = handler
    }

    /// Test hook: simulate the session publishing a new snapshot (Combine sink in production).
    func push(_ newSnapshot: CaptureAssistantSnapshot) {
        snapshot = newSnapshot
        handler?(newSnapshot)
    }

    func connect() async {
        connectCallCount += 1
        if connectShouldSuspend {
            await withCheckedContinuation { continuation in
                self.connectContinuation = continuation
            }
        }
    }
    func toggleListening() { toggleListeningCallCount += 1 }
    func interruptSpeaking() { interruptSpeakingCallCount += 1 }
    func snapHighRes() async { snapHighResCallCount += 1 }
    func resetConversation() async { resetConversationCallCount += 1 }
    func latestPreviewFrame() -> Data? { latestFrame }
}

@MainActor
private final class FakeCaptureAssistantDeviceStateProvider: CaptureAssistantDeviceStateProviding {
    var state = CaptureAssistantDeviceState()
    func currentDeviceState() -> CaptureAssistantDeviceState { state }
}

private func makeTelemetry(battery: Int? = nil, thermal: String? = nil) -> LiveGlassesTelemetry {
    LiveGlassesTelemetry(batteryPercent: battery, thermalWarning: thermal)
}

// MARK: - View-model tests

@MainActor
final class CaptureAssistantViewTests: XCTestCase {

    // MARK: Hermetic ModeManager persistence cleanup
    //
    // FINDING (test-first): ModeManager persists activeMode/custom/hidden modes to
    // UserDefaults.standard ("VisionClaude_*" keys — private statics, mirrored here as
    // literals; a rename would surface as this suite's initial-state assertion failing,
    // never silently). Without cleanup, a prior run/test leaks state into the next
    // ModeManager() init (observed: "translate" surviving across processes). Product
    // behavior (selection survives relaunch) is intended — the tests must not depend on it.

    private static let modePersistenceKeys = [
        "VisionClaude_CustomModes",
        "VisionClaude_HiddenBuiltInModes",
        "VisionClaude_ActiveModeId",
    ]

    override func setUp() {
        super.setUp()
        Self.clearModeManagerPersistence()
    }

    override func tearDown() {
        Self.clearModeManagerPersistence()
        super.tearDown()
    }

    private static func clearModeManagerPersistence() {
        let defaults = UserDefaults.standard
        for key in modePersistenceKeys {
            defaults.removeObject(forKey: key)
        }
    }

    // MARK: Initial honest state

    func testInitialSnapshotIsHonestDisconnectedIdle() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)

        XCTAssertFalse(viewModel.snapshot.isConnected)
        XCTAssertEqual(viewModel.snapshot.state, .disconnected)
        XCTAssertFalse(viewModel.snapshot.isProcessing)
        XCTAssertTrue(viewModel.snapshot.transcript.isEmpty)
        XCTAssertNil(viewModel.snapshot.errorMessage)
        XCTAssertFalse(viewModel.snapshot.isMicArmed)
        XCTAssertFalse(viewModel.isBusy)
        XCTAssertFalse(viewModel.isSnapEnabled)
        XCTAssertNil(viewModel.sessionUnavailableMessage)
    }

    func testNilSessionSurfacesHonestUnavailableMessage() async {
        // No session (e.g. a build without the capture layer): never fake connectivity —
        // the UI must say so honestly instead of pretending a session exists.
        let viewModel = CaptureAssistantViewModel(session: nil)

        XCTAssertNotNil(viewModel.sessionUnavailableMessage)
        XCTAssertFalse(viewModel.isSnapEnabled)
        // Intents are safe no-ops — no crash, nothing invented.
        await viewModel.toggleMic()
        XCTAssertFalse(viewModel.snapshot.isConnected)
    }

    // MARK: Snapshot mirroring

    func testSnapshotPushMirrorsPublishedState() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)

        session.push(CaptureAssistantSnapshot(
            isConnected: true,
            state: .listening,
            isProcessing: false,
            transcript: [CaptureAssistantTranscriptEntry(isUser: true, text: "ti einai auto;")],
            liveTranscription: "zoi",
            statusMessage: nil,
            errorMessage: nil,
            isMicArmed: true,
            hasPreviewFrames: true,
            frameSourceLabel: "Meta Ray-Ban"))

        XCTAssertTrue(viewModel.snapshot.isConnected)
        XCTAssertEqual(viewModel.snapshot.state, .listening)
        XCTAssertEqual(viewModel.snapshot.transcript.count, 1)
        XCTAssertEqual(viewModel.snapshot.transcript.first?.text, "ti einai auto;")
        XCTAssertEqual(viewModel.snapshot.liveTranscription, "zoi")
        XCTAssertTrue(viewModel.snapshot.isMicArmed)
        XCTAssertTrue(viewModel.snapshot.hasPreviewFrames)
        XCTAssertEqual(viewModel.snapshot.frameSourceLabel, "Meta Ray-Ban")
    }

    // MARK: Mic button routing (oracle: busy→interrupt, connected→toggle, disconnected→connect)

    func testToggleMicConnectsWhenDisconnected() async {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)

        await viewModel.toggleMic()

        XCTAssertEqual(session.connectCallCount, 1)
        XCTAssertEqual(session.toggleListeningCallCount, 0)
        XCTAssertEqual(session.interruptSpeakingCallCount, 0)
    }

    /// F-P5T4-3 (P5-T4 G5 handoff): the view-model must NOT stack a second connect while
    /// one is already in flight (the transport supersedes overlaps harmlessly via its
    /// generation guard, but the VM must not trigger them).
    func testToggleMicDoesNotStackConnectWhileInFlight() async {
        let session = FakeCaptureAssistantSession()
        session.connectShouldSuspend = true
        let viewModel = CaptureAssistantViewModel(session: session)

        let first = Task { await viewModel.toggleMic() }
        // Bounded wait until the fake's connect is suspended (call recorded, continuation pending).
        for _ in 0..<200 {
            if session.connectCallCount == 1 { break }
            await Task.yield()
        }
        XCTAssertEqual(session.connectCallCount, 1)

        // Release the suspend flag so an UNGUARDED second connect returns instead of
        // hanging; the guard (when implemented) blocks before reaching the fake anyway.
        session.connectShouldSuspend = false
        await viewModel.toggleMic() // second tap while the first connect is in flight
        XCTAssertEqual(session.connectCallCount, 1)

        session.releaseConnect()
        await first.value
    }

    func testToggleMicTogglesListeningWhenConnectedAndIdle() async {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .idle))

        await viewModel.toggleMic()

        XCTAssertEqual(session.toggleListeningCallCount, 1)
        XCTAssertEqual(session.connectCallCount, 0)
    }

    func testToggleMicInterruptsWhenSpeaking() async {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .speaking))

        await viewModel.toggleMic()

        XCTAssertEqual(session.interruptSpeakingCallCount, 1)
        XCTAssertEqual(session.toggleListeningCallCount, 0)
    }

    func testToggleMicInterruptsWhenProcessing() async {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .thinking, isProcessing: true))

        await viewModel.toggleMic()

        XCTAssertEqual(session.interruptSpeakingCallCount, 1)
    }

    // MARK: Snap gating (oracle: disabled when !isConnected || isProcessing)

    func testSnapDisabledWhenDisconnected() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        XCTAssertFalse(viewModel.isSnapEnabled)
    }

    func testSnapDisabledWhenProcessing() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .thinking, isProcessing: true))
        XCTAssertFalse(viewModel.isSnapEnabled)
    }

    func testSnapEnabledWhenConnectedAndIdle() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .idle))
        XCTAssertTrue(viewModel.isSnapEnabled)
    }

    func testSnapIgnoredWhenDisabled() async {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)

        await viewModel.snap() // disconnected → guarded no-op

        XCTAssertEqual(session.snapHighResCallCount, 0)
    }

    func testSnapCallsSessionWhenEnabled() async {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .idle))

        await viewModel.snap()

        XCTAssertEqual(session.snapHighResCallCount, 1)
    }

    // MARK: Reset lifecycle (oracle: confirm only when the transcript is non-empty)

    func testRequestResetResetsImmediatelyWhenTranscriptEmpty() async {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)

        await viewModel.requestReset()

        XCTAssertEqual(session.resetConversationCallCount, 1)
        XCTAssertFalse(viewModel.isResetConfirmationPresented)
    }

    func testRequestResetPresentsConfirmationWhenTranscriptNonEmpty() async {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        session.push(CaptureAssistantSnapshot(
            isConnected: true,
            transcript: [CaptureAssistantTranscriptEntry(isUser: false, text: "Hello")]))

        await viewModel.requestReset()

        XCTAssertTrue(viewModel.isResetConfirmationPresented)
        XCTAssertEqual(session.resetConversationCallCount, 0)
    }

    func testConfirmResetResetsAndDismissesConfirmation() async {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        session.push(CaptureAssistantSnapshot(
            isConnected: true,
            transcript: [CaptureAssistantTranscriptEntry(isUser: false, text: "Hello")]))
        await viewModel.requestReset()

        await viewModel.confirmReset()

        XCTAssertEqual(session.resetConversationCallCount, 1)
        XCTAssertFalse(viewModel.isResetConfirmationPresented)
    }

    func testCancelResetKeepsTranscriptAndDismisses() async {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        session.push(CaptureAssistantSnapshot(
            isConnected: true,
            transcript: [CaptureAssistantTranscriptEntry(isUser: false, text: "Hello")]))
        await viewModel.requestReset()

        viewModel.cancelReset()

        XCTAssertFalse(viewModel.isResetConfirmationPresented)
        XCTAssertEqual(session.resetConversationCallCount, 0)
    }

    // MARK: Error banner (mirror + dismiss until a NEW error arrives)

    func testErrorMessageMirroredAndBannerVisible() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        session.push(CaptureAssistantSnapshot(isConnected: true, errorMessage: "Bridge timeout"))

        XCTAssertEqual(viewModel.snapshot.errorMessage, "Bridge timeout")
        XCTAssertTrue(viewModel.isErrorBannerVisible)
    }

    func testDismissErrorHidesBannerUntilNewErrorArrives() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        session.push(CaptureAssistantSnapshot(isConnected: true, errorMessage: "Bridge timeout"))

        viewModel.dismissError()
        XCTAssertFalse(viewModel.isErrorBannerVisible)

        // The SAME error re-pushed must not resurrect a dismissed banner...
        session.push(CaptureAssistantSnapshot(isConnected: true, errorMessage: "Bridge timeout"))
        XCTAssertFalse(viewModel.isErrorBannerVisible)

        // ...but a NEW error is always visible (never silently swallowed).
        session.push(CaptureAssistantSnapshot(isConnected: true, errorMessage: "Glasses disconnected"))
        XCTAssertTrue(viewModel.isErrorBannerVisible)
    }

    func testNoErrorMeansNoBanner() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        XCTAssertFalse(viewModel.isErrorBannerVisible)
    }

    // MARK: Mode picker (ModeManager-backed; injectable instance = seam)

    func testSelectModeUpdatesActiveMode() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        XCTAssertEqual(viewModel.activeMode.id, "general")

        let translate = viewModel.visibleModes.first { $0.id == "translate" }
        XCTAssertNotNil(translate)
        viewModel.selectMode(translate!)

        XCTAssertEqual(viewModel.activeMode.id, "translate")
    }

    func testVisibleModesIncludeInjectedCustomMode() {
        let session = FakeCaptureAssistantSession()
        let modeManager = ModeManager()
        modeManager.addCustomMode(
            name: "Workout Coach", icon: "figure.run", color: "#AFDC6C",
            prompt: "Coach me.", quickActions: ["Check form"])
        let viewModel = CaptureAssistantViewModel(session: session, modeManager: modeManager)

        XCTAssertTrue(viewModel.visibleModes.contains { $0.name == "Workout Coach" })
    }

    // MARK: Device telemetry (P3-T3 panel embed — honest no-data, never fabricated)

    func testDeviceStateRefreshedFromProvider() {
        let session = FakeCaptureAssistantSession()
        let provider = FakeCaptureAssistantDeviceStateProvider()
        provider.state = CaptureAssistantDeviceState(
            telemetry: makeTelemetry(battery: 42, thermal: "Glasses warm"),
            isSimulationMode: true,
            cameraPermissionStatus: .denied)
        let viewModel = CaptureAssistantViewModel(session: session, deviceStateProvider: provider)

        XCTAssertEqual(viewModel.batteryPercent, 42)
        XCTAssertEqual(viewModel.thermalWarningText, "Glasses warm")
        XCTAssertTrue(viewModel.deviceState.isSimulationMode)
        XCTAssertEqual(viewModel.deviceState.cameraPermissionStatus, .denied)
    }

    func testNilDeviceStateProviderKeepsHonestDefaults() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)

        XCTAssertNil(viewModel.deviceState.telemetry) // no fabricated values (CQ-P0-006)
        XCTAssertNil(viewModel.batteryPercent)
        XCTAssertNil(viewModel.thermalWarningText)
        XCTAssertFalse(viewModel.deviceState.isSimulationMode)
        XCTAssertNil(viewModel.deviceState.cameraPermissionStatus)
    }

    func testRefreshDeviceStatePullsLatestProviderSnapshot() {
        let session = FakeCaptureAssistantSession()
        let provider = FakeCaptureAssistantDeviceStateProvider()
        let viewModel = CaptureAssistantViewModel(session: session, deviceStateProvider: provider)
        XCTAssertNil(viewModel.batteryPercent)

        provider.state = CaptureAssistantDeviceState(telemetry: makeTelemetry(battery: 87))
        viewModel.refreshDeviceState()

        XCTAssertEqual(viewModel.batteryPercent, 87)
    }

    // MARK: Preview presentation (oracle: offline CTA condition + waiting/live states)

    func testPreviewPresentationOfflineCTAWhenDisconnectedNoErrorEmptyTranscript() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)

        XCTAssertEqual(viewModel.previewPresentation, .offlineReconnectCTA)
    }

    func testPreviewPresentationWaitingWhenConnectedWithoutFrames() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        session.push(CaptureAssistantSnapshot(
            isConnected: true, state: .idle, hasPreviewFrames: false, frameSourceLabel: "Meta Ray-Ban"))

        XCTAssertEqual(viewModel.previewPresentation, .waitingForFrames("Meta Ray-Ban"))
    }

    func testPreviewPresentationLiveWhenConnectedWithFrames() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        session.push(CaptureAssistantSnapshot(
            isConnected: true, state: .idle, hasPreviewFrames: true, frameSourceLabel: "Meta Ray-Ban"))

        XCTAssertEqual(viewModel.previewPresentation, .live)
    }

    func testPreviewPresentationWaitingWhenDisconnectedWithError() {
        // The oracle shows the CTA only when disconnected AND no error AND empty transcript;
        // an error state must not be masked by a reconnect CTA.
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        session.push(CaptureAssistantSnapshot(isConnected: false, errorMessage: "Pairing rejected"))

        if case .waitingForFrames = viewModel.previewPresentation {} else {
            XCTFail("Expected .waitingForFrames, got \(viewModel.previewPresentation)")
        }
    }

    // MARK: Status banner priority (oracle: live transcription > thinking status)

    func testStatusBannerPrefersLiveTranscription() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        session.push(CaptureAssistantSnapshot(
            isConnected: true, liveTranscription: "kalimera", statusMessage: "Thinking…"))

        let banner = viewModel.activeStatusBanner
        XCTAssertEqual(banner?.icon, "waveform")
        XCTAssertEqual(banner?.text, "kalimera")
    }

    func testStatusBannerFallsBackToThinkingStatus() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        session.push(CaptureAssistantSnapshot(isConnected: true, statusMessage: "Reading the scene…"))

        let banner = viewModel.activeStatusBanner
        XCTAssertEqual(banner?.icon, "sparkles")
        XCTAssertEqual(banner?.text, "Reading the scene…")
    }

    func testStatusBannerNilWhenBothEmpty() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)
        XCTAssertNil(viewModel.activeStatusBanner)
    }

    // MARK: Mic derived strings (oracle semantics, R0lling-adapted copy)

    func testMicDerivedStringsAdaptState() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)

        // Disconnected → reconnect affordance. (UD-1: Greek captions — pins updated with the
        // localization pass; semantics unchanged.)
        XCTAssertEqual(viewModel.micButtonIcon, "wifi.slash")
        XCTAssertEqual(viewModel.micStatusCaption, "Επανασύνδεση")

        // Connected + listening → live.
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .listening, isMicArmed: true))
        XCTAssertEqual(viewModel.micButtonIcon, "mic.fill")
        XCTAssertEqual(viewModel.micStatusCaption, "ΖΩΝΤΑΝΑ")

        // Connected + idle + disarmed → muted.
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .idle, isMicArmed: false))
        XCTAssertEqual(viewModel.micButtonIcon, "mic.slash.fill")
        XCTAssertEqual(viewModel.micStatusCaption, "Σε σίγαση")

        // Processing → stop affordance (oracle: stop.fill + cancel/auto-mic caption).
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .thinking, isProcessing: true, isMicArmed: false))
        XCTAssertEqual(viewModel.micButtonIcon, "stop.fill")
        XCTAssertEqual(viewModel.micStatusCaption, "Ακύρωση")
    }

    func testMicAccessibilityLabelsAdaptState() {
        let session = FakeCaptureAssistantSession()
        let viewModel = CaptureAssistantViewModel(session: session)

        // UD-1: Greek labels (glossary pinned in UD12LocalizationTests).
        XCTAssertEqual(viewModel.micAccessibilityLabel, "Επανασύνδεση στη γέφυρα του βοηθού")

        session.push(CaptureAssistantSnapshot(isConnected: true, state: .speaking))
        XCTAssertEqual(viewModel.micAccessibilityLabel, "Διακοπή απάντησης βοηθού")

        session.push(CaptureAssistantSnapshot(isConnected: true, state: .idle, isMicArmed: true))
        XCTAssertEqual(viewModel.micAccessibilityLabel, "Σίγαση μικροφώνου")

        session.push(CaptureAssistantSnapshot(isConnected: true, state: .idle, isMicArmed: false))
        XCTAssertEqual(viewModel.micAccessibilityLabel, "Έναρξη ακρόασης")
    }

    func testConnectionAccessibilityLabelIsHonestAboutBattery() {
        let session = FakeCaptureAssistantSession()
        let provider = FakeCaptureAssistantDeviceStateProvider()
        provider.state = CaptureAssistantDeviceState(telemetry: makeTelemetry(battery: 64))
        let viewModel = CaptureAssistantViewModel(session: session, deviceStateProvider: provider)

        // UD-1: Greek glossary strings (product name Meta Ray-Ban stays — CaptureKit data).
        let label = viewModel.connectionAccessibilityLabel
        XCTAssertTrue(label.contains("Η γέφυρα αποσυνδέθηκε"))
        XCTAssertTrue(label.contains("Μπαταρία γυαλιών 64 τοις εκατό"))

        session.push(CaptureAssistantSnapshot(isConnected: true, frameSourceLabel: "Meta Ray-Ban"))
        XCTAssertTrue(viewModel.connectionAccessibilityLabel.contains("Η γέφυρα είναι συνδεδεμένη"))
    }

    // MARK: Source contracts (R8 reachability + theme + destination wiring)

    private static func repoRoot() -> String {
        // #filePath = <repo>/Tests/R0llingTests/CaptureAssistantViewTests.swift
        let testFile = #filePath
        let testsDir = (testFile as NSString).deletingLastPathComponent
        let testParent = (testsDir as NSString).deletingLastPathComponent
        return (testParent as NSString).deletingLastPathComponent
    }

    private func readSource(_ relativePath: String) throws -> String {
        let url = URL(fileURLWithPath: Self.repoRoot()).appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testMainDestinationAssistantRoutesToCaptureAssistantView() throws {
        let app = try readSource("Sources/R0lling/App/R0llingApp.swift")
        // The assistant destination block (between the .assistant and .settings cases) must
        // route to CaptureAssistantView — comments allowed, direct legacy routing not.
        guard let assistantCase = app.range(of: "case .assistant:"),
              let settingsCase = app.range(of: "case .settings:", range: assistantCase.upperBound..<app.endIndex)
        else {
            return XCTFail("MainTabView destination switch not found in R0llingApp.swift")
        }
        let assistantBlock = app[assistantCase.upperBound..<settingsCase.lowerBound]
        XCTAssertTrue(
            assistantBlock.contains("CaptureAssistantView()"),
            "MainDestination.assistant must show CaptureAssistantView (P6-T1 contract)")
        XCTAssertFalse(
            assistantBlock.contains("\n            AssistantView()"),
            "The legacy direct AssistantView routing must be replaced (R8 reachability lives in CaptureAssistantView)")
        // R8/guard preservation: the existing routing contracts stay byte-identical.
        XCTAssertTrue(app.contains("onOpenSettings: { selectedDestination = .settings }"))
    }

    func testCaptureAssistantViewEmbedsTelemetryAndKeepsAssistantViewReachable() throws {
        let view = try readSource("Sources/R0lling/UI/Capture/CaptureAssistantView.swift")
        XCTAssertTrue(view.contains("GlassesTelemetryPanel("), "P3-T3 telemetry panel must be embedded, not rewritten")
        XCTAssertTrue(view.contains("GlassesPermissionStatusCard("), "P3-T3 permission card must stay embedded for the denial path")
        XCTAssertTrue(view.contains("AssistantView("), "R8/D4: the existing AssistantView must remain reachable from the assistant destination")
        XCTAssertTrue(view.contains("R0llingTheme"), "P6-T1 contract: the assistant UI uses R0llingTheme")
    }

    func testCaptureAssistantViewModelLivesInOwnedCaptureDirectory() throws {
        // R12 ownership proof: the view-model seam surface lives under Sources/R0lling/UI/Capture/**.
        let viewModelSource = try readSource("Sources/R0lling/UI/Capture/CaptureAssistantViewModel.swift")
        XCTAssertTrue(viewModelSource.contains("protocol CaptureAssistantSessioning"))
        XCTAssertTrue(viewModelSource.contains("protocol CaptureAssistantDeviceStateProviding"))
    }

    func testAssistantPromotedToPrimaryTabBar() throws {
        // User decision P6-T3 (2026-12-09, docs/MERGE_UI_DECISIONS.md §6 Decision 1):
        // `.assistant` is promoted into the primary tab bar as a 5th button.
        let app = try readSource("Sources/R0lling/App/R0llingApp.swift")
        guard let line = app.split(separator: "\n").first(where: { $0.contains("primaryDestinations") && $0.contains("[.today") }) else {
            return XCTFail("primaryDestinations declaration not found in R0llingApp.swift")
        }
        XCTAssertTrue(
            line.contains(".assistant"),
            "User decision P6-T3: primaryDestinations must include .assistant (5th primary tab)")
    }
}