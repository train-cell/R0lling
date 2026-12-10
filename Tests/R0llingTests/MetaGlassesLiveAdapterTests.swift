import XCTest
@testable import R0lling
import RollingCaptureKit

// P3-T1 (master plan §8): LiveMetaGlassesAdapter — real DAT connection behind the
// existing MetaGlassesAdapterProtocol. TDD red-first per plan §6: these tests pin the
// state-transition contract (disconnected → connecting → streaming → error) through an
// INJECTABLE FAKE frame source, so the whole state machine runs on macOS `swift test`
// without the DAT SDK (MWDATCore/MWDATCamera are iOS-conditioned; RayBanManager and the
// real-DAT paths stay #if-guarded in Sources).
//
// Contract oracles (read, not invented):
//   - MetaGlassesComplianceTests.swift: honest battery (nil when disconnected) + A06
//     generation semantics (stale handshake must not overwrite a newer attempt; cancellation
//     clears .connecting → .disconnected). The simulation adapter pins stay untouched (D4) —
//     this file only adds the live adapter. (BND-1: the former fail-closed MetaDATStreamBridge
//     hook pins were removed with the superseded bridge; see BND1BoundaryGuardTests.)
//   - FrameSourceContractTests.swift: fake-source lifecycle semantics (idempotent start,
//     non-destructive consumeFrame, .connecting before async work).
//   - MetaGlassesAdapter.swift (simulation): error taxonomy shape, A07 lifecycle behavior
//     (.paused(reason: "background"/"lock")), buffer window application on stream start.

// MARK: - Test-local fake transport (implements the LiveGlassesTransport seam)

/// Scriptable fake for the live-adapter seam. Mirrors the FrameSource contract semantics
/// pinned by FrameSourceContractTests (start guard surface, non-destructive consumeFrame)
/// and adds the telemetry/frame-count surface the live adapter reads for .connected state.
@MainActor
private final class FakeLiveGlassesTransport: LiveGlassesTransport {

    enum SettleMode {
        /// start() completes synchronously to .connected + running (CameraManager pattern).
        case connectedImmediately
        /// start() returns but the transport reports .error (RayBanManager unregistered pattern).
        case errorAfterStart(String)
        /// start() leaves the transport .connecting until a test hook settles it.
        case stuckConnecting
    }

    // MARK: FrameSource surface

    var latestFrame: Data?
    private(set) var isRunning = false
    let sourceType: FrameSourceType = .rayBan
    private(set) var connectionStatus: FrameSourceStatus = .disconnected

    // MARK: LiveGlassesTransport surface

    var deviceDisplayName: String = "Test Ray-Ban Gen 2"
    var batteryPercent: Int? = 87
    var telemetry = LiveGlassesTelemetry(
        linkState: .connected,
        batteryPercent: 87,
        isCharging: false,
        hingesClosed: false,
        isDonned: true,
        thermalWarning: nil
    )
    private(set) var capturedFrameCount = 0

    // MARK: Scripting (test hooks)

    private(set) var startCallCount = 0
    private(set) var stopCallCount = 0
    var startError: Error?
    private(set) var settleMode: SettleMode

    init(settleMode: SettleMode = .connectedImmediately) {
        self.settleMode = settleMode
    }

    func start() throws {
        startCallCount += 1
        if let startError { throw startError }
        connectionStatus = .connecting
        switch settleMode {
        case .connectedImmediately:
            isRunning = true
            connectionStatus = .connected
        case .errorAfterStart(let message):
            connectionStatus = .error(message)
        case .stuckConnecting:
            break // stays .connecting until completeConnection()/settle hook fires
        }
    }

    func stop() {
        stopCallCount += 1
        isRunning = false
        connectionStatus = .disconnected
    }

    func consumeFrame() -> Data? {
        return latestFrame // non-destructive read (both real conformers)
    }

    // MARK: Test hooks

    func completeConnection() {
        isRunning = true
        connectionStatus = .connected
    }

    func simulateStreamLoss(_ message: String) {
        isRunning = false
        connectionStatus = .error(message)
    }

    func deliverFrame(_ data: Data) {
        latestFrame = data
        capturedFrameCount += 1
    }

    func scriptSettleMode(_ mode: SettleMode) {
        settleMode = mode
    }

    func scriptStartError(_ error: Error?) {
        startError = error
    }
}

// MARK: - Test-local recording buffer (implements RollingBufferServiceProtocol)

/// Records the buffer surface the live adapter drives, so append/interrupt/pause behavior
/// is asserted without disk I/O (mirrors the compliance suite's buffer-window test intent).
private actor RecordingBufferFake: RollingBufferServiceProtocol {
    private(set) var startedTargets: [Double] = []
    private(set) var appendedSamples: [BufferedSample] = []
    private(set) var interruptedReasons: [String] = []
    private(set) var pauseCount = 0
    private(set) var stopCount = 0
    private(set) var clearCount = 0
    private(set) var resumeCount = 0
    private var generationCounter: UInt64 = 1

    var currentState: BufferState { .idle }
    var availableDuration: Double { 0 }
    var streamGeneration: UInt64 { generationCounter }

    func startBuffering(targetSeconds: Double) async throws { startedTargets.append(targetSeconds) }
    func stopBuffering() async { stopCount += 1 }
    func pauseBuffering() async { pauseCount += 1 }
    func resumeBuffering() async { resumeCount += 1 }
    func markStreamInterrupted(reason: String) async {
        interruptedReasons.append(reason)
        generationCounter += 1
    }
    func appendSample(sample: BufferedSample) async { appendedSamples.append(sample) }
    func triggerClip(requestedSeconds: Double) async throws -> ClipExportResult {
        // Not part of the live adapter path; the adapter must never call this.
        throw NSError(domain: "RecordingBufferFake", code: -1, userInfo: [
            NSLocalizedDescriptionKey: "triggerClip is not part of the live adapter path",
        ])
    }
    func clearBuffer() async { clearCount += 1 }
}

// MARK: - Compile-time conformance proofs

private func requireMetaGlassesAdapterProtocol<T>(_ type: T.Type) where T: MetaGlassesAdapterProtocol {}
private func requireLiveGlassesTransport<T>(_ type: T.Type) where T: LiveGlassesTransport {}

private struct FakeTransportStartError: Error, LocalizedError {
    var errorDescription: String? { "no camera available" }
}

// MARK: - Tests

final class MetaGlassesLiveAdapterTests: XCTestCase {

    // MARK: Initial state (honest defaults)

    func testLiveAdapterStartsDisconnectedAndNotInSimulationMode() async throws {
        let fake = await MainActor.run { FakeLiveGlassesTransport() }
        let adapter = LiveMetaGlassesAdapter(frameSource: fake)

        let state = await adapter.connectionState
        XCTAssertEqual(state, .disconnected)
        let isSim = await adapter.isSimulationMode
        XCTAssertFalse(isSim, "The live adapter must never report simulation mode")
        // Honest battery/telemetry when disconnected (CQ-P0-006 pattern — never a fake 94%).
        let battery = await adapter.currentBatteryLevel()
        XCTAssertNil(battery)
        let telemetry = await adapter.currentTelemetry()
        XCTAssertNil(telemetry)
    }

    // MARK: disconnected → connecting → connected

    func testConnectTransitionsConnectingToConnected() async throws {
        let fake = await MainActor.run { FakeLiveGlassesTransport(settleMode: .stuckConnecting) }
        let adapter = LiveMetaGlassesAdapter(frameSource: fake)

        let connection = Task { try await adapter.connectDevice() }
        var sawConnecting = false
        for _ in 0..<200 {
            if await adapter.connectionState == .connecting { sawConnecting = true; break }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertTrue(sawConnecting, "connectDevice must publish .connecting before the transport settles")

        await fake.completeConnection() // transport reaches .connected + running
        try await connection.value

        let state = await adapter.connectionState
        XCTAssertEqual(state, .connected(deviceName: "Test Ray-Ban Gen 2", batteryPercent: 87))
    }

    func testConnectedStateCarriesTransportTelemetry() async throws {
        let fake = await MainActor.run { FakeLiveGlassesTransport() }
        let adapter = LiveMetaGlassesAdapter(frameSource: fake)

        try await adapter.connectDevice()

        let state = await adapter.connectionState
        XCTAssertEqual(state, .connected(deviceName: "Test Ray-Ban Gen 2", batteryPercent: 87))
        let telemetry = await adapter.currentTelemetry()
        XCTAssertEqual(telemetry?.batteryPercent, 87)
        XCTAssertEqual(telemetry?.linkState, .connected)
        let battery = await adapter.currentBatteryLevel()
        XCTAssertEqual(battery, 87)
    }

    // MARK: connecting → error (three failure shapes)

    func testConnectStartThrowMapsToErrorState() async throws {
        let fake = await MainActor.run { FakeLiveGlassesTransport() }
        await fake.scriptStartError(FakeTransportStartError())
        let adapter = LiveMetaGlassesAdapter(frameSource: fake)

        do {
            try await adapter.connectDevice()
            XCTFail("A throwing transport start must fail the connection")
        } catch is FakeTransportStartError {
            // Expected: the transport error propagates to the caller.
        }

        let state = await adapter.connectionState
        if case .error(let message) = state {
            XCTAssertTrue(message.contains("no camera available"))
        } else {
            XCTFail("Expected .error after a throwing start, got \(state)")
        }
    }

    func testConnectSettleErrorMapsToErrorStateAndThrows() async throws {
        let fake = await MainActor.run {
            FakeLiveGlassesTransport(settleMode: .errorAfterStart("Registration required — open Meta AI"))
        }
        let adapter = LiveMetaGlassesAdapter(frameSource: fake)

        do {
            try await adapter.connectDevice()
            XCTFail("A transport reporting .error must fail the connection")
        } catch let error as NSError {
            XCTAssertEqual(error.domain, "R0lling.Glasses")
            XCTAssertEqual(error.code, 4101)
            XCTAssertTrue(error.localizedDescription.contains("Registration required"))
        }

        let state = await adapter.connectionState
        if case .error(let message) = state {
            XCTAssertTrue(message.contains("Registration required"))
        } else {
            XCTFail("Expected .error after a settle failure, got \(state)")
        }
        // A06: the failed attempt must not leave a half-open transport running.
        let stopCount = await fake.stopCallCount
        XCTAssertGreaterThanOrEqual(stopCount, 1)
    }

    func testConnectSettleTimeoutMapsToErrorState() async throws {
        let fake = await MainActor.run { FakeLiveGlassesTransport(settleMode: .stuckConnecting) }
        let adapter = LiveMetaGlassesAdapter(frameSource: fake, connectionSettleTimeout: 0.3)

        do {
            try await adapter.connectDevice()
            XCTFail("A transport that never settles must time out")
        } catch let error as NSError {
            XCTAssertEqual(error.domain, "R0lling.Glasses")
            XCTAssertEqual(error.code, 4102)
        }

        let state = await adapter.connectionState
        if case .error = state {
            // Expected.
        } else {
            XCTFail("Expected .error after settle timeout, got \(state)")
        }
    }

    // MARK: A06 generation semantics (mirror MetaGlassesComplianceTests patterns)

    func testCancellingConnectionHandshakeClearsToDisconnected() async throws {
        let fake = await MainActor.run { FakeLiveGlassesTransport(settleMode: .stuckConnecting) }
        let adapter = LiveMetaGlassesAdapter(frameSource: fake)

        let connection = Task { try await adapter.connectDevice() }
        var sawConnecting = false
        for _ in 0..<200 {
            if await adapter.connectionState == .connecting { sawConnecting = true; break }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertTrue(sawConnecting)

        connection.cancel()
        do {
            try await connection.value
            XCTFail("A cancelled connection handshake must propagate cancellation")
        } catch is CancellationError {
            // Expected.
        }

        let finalState = await adapter.connectionState
        XCTAssertEqual(finalState, .disconnected)
    }

    func testStaleHandshakeCannotOverwriteANewerConnectionAttempt() async throws {
        let fake = await MainActor.run { FakeLiveGlassesTransport(settleMode: .stuckConnecting) }
        let adapter = LiveMetaGlassesAdapter(frameSource: fake)

        let staleConnection = Task { try await adapter.connectDevice() }
        for _ in 0..<200 {
            if await adapter.connectionState == .connecting { break }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }

        await adapter.disconnectDevice() // invalidates the stale handshake generation
        await fake.scriptSettleMode(.connectedImmediately)

        let currentConnection = Task { try await adapter.connectDevice() }
        try await currentConnection.value

        do {
            try await staleConnection.value
            XCTFail("A connection invalidated by disconnect must not report success")
        } catch is CancellationError {
            // Expected: disconnect invalidates the older handshake generation.
        }

        let finalState = await adapter.connectionState
        XCTAssertTrue(finalState.isConnected)
    }

    // MARK: connected → streaming (buffer integration)

    func testStartStreamingWithoutConnectionThrows() async throws {
        let fake = await MainActor.run { FakeLiveGlassesTransport() }
        let adapter = LiveMetaGlassesAdapter(frameSource: fake)

        do {
            try await adapter.startStreaming()
            XCTFail("startStreaming must require a connected transport")
        } catch let error as NSError {
            XCTAssertEqual(error.domain, "R0lling.Glasses")
            XCTAssertEqual(error.code, 4103)
        }

        let state = await adapter.connectionState
        XCTAssertEqual(state, .disconnected)
        let startCount = await fake.startCallCount
        XCTAssertEqual(startCount, 0, "A disconnected adapter must not touch the transport")
    }

    func testConnectThenStreamAppendsFramesToBufferAndStops() async throws {
        let fake = await MainActor.run { FakeLiveGlassesTransport() }
        let buffer = RecordingBufferFake()
        let adapter = LiveMetaGlassesAdapter(
            frameSource: fake,
            bufferService: buffer,
            initialBufferTargetSeconds: 5.0
        )

        try await adapter.connectDevice()
        try await adapter.startStreaming()

        let state = await adapter.connectionState
        XCTAssertTrue(state.isLive)
        // Configured window applied on start (mirrors the compliance buffer-window test).
        let targets = await buffer.startedTargets
        XCTAssertEqual(targets, [5.0])

        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0]) // JPEG SOI marker prefix (fake payload)
        await fake.deliverFrame(jpeg)

        // The ingestion loop polls at 250ms; wait up to 4s for the append.
        var appended: [BufferedSample] = []
        for _ in 0..<80 {
            appended = await buffer.appendedSamples
            if !appended.isEmpty { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(appended.count, 1)
        XCTAssertEqual(appended.first?.data, jpeg)
        XCTAssertTrue(appended.first?.isKeyframe == true, "Glasses JPEG frames are independently decodable")

        await adapter.stopStreaming()
        let stops = await buffer.stopCount
        XCTAssertGreaterThanOrEqual(stops, 1)
        let stateAfterStop = await adapter.connectionState
        XCTAssertTrue(stateAfterStop.isConnected, "stopStreaming returns to .connected (transport keeps running)")
    }

    // MARK: streaming → error (stream loss + reconnect policy)

    func testStreamLossExhaustsReconnectPolicyAndErrors() async throws {
        let fake = await MainActor.run { FakeLiveGlassesTransport() }
        let buffer = RecordingBufferFake()
        let adapter = LiveMetaGlassesAdapter(frameSource: fake, bufferService: buffer)
        await adapter.setReconnectPolicy(
            GlassesReconnectPolicy(maxReconnectAttempts: 1, reconnectDelayNanoseconds: 1_000_000)
        )

        try await adapter.connectDevice()
        try await adapter.startStreaming()

        // Restart attempts now fail; then kill the live stream.
        await fake.scriptSettleMode(.errorAfterStart("restart failed"))
        await fake.simulateStreamLoss("glasses stream died")

        var sawError = false
        for _ in 0..<100 {
            let current = await adapter.connectionState
            if case .error(let message) = current {
                XCTAssertTrue(message.contains("Live stream lost"))
                sawError = true
                break
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertTrue(sawError, "Stream loss after policy exhaustion must surface .error")

        let interrupts = await buffer.interruptedReasons
        XCTAssertTrue(interrupts.contains("live_stream_lost"))
    }

    // MARK: disconnect / A07 lifecycle

    func testDisconnectStopsTransportAndResetsState() async throws {
        let fake = await MainActor.run { FakeLiveGlassesTransport() }
        let buffer = RecordingBufferFake()
        let adapter = LiveMetaGlassesAdapter(frameSource: fake, bufferService: buffer)

        try await adapter.connectDevice()
        try await adapter.startStreaming()
        await adapter.disconnectDevice()

        let state = await adapter.connectionState
        XCTAssertEqual(state, .disconnected)
        let stopCount = await fake.stopCallCount
        XCTAssertGreaterThanOrEqual(stopCount, 1)
        // Policy default clearBufferOnDisconnect → interrupt recorded (A06: no gap stitching).
        let interrupts = await buffer.interruptedReasons
        XCTAssertTrue(interrupts.contains("disconnect"))
    }

    func testBackgroundLifecyclePausesStreamingAndStopsTransport() async throws {
        let fake = await MainActor.run { FakeLiveGlassesTransport() }
        let buffer = RecordingBufferFake()
        let adapter = LiveMetaGlassesAdapter(frameSource: fake, bufferService: buffer)

        try await adapter.connectDevice()
        try await adapter.startStreaming()

        let outcome = await adapter.handleAppLifecycle(.willEnterBackground)
        XCTAssertTrue(outcome.didPauseStream)

        let state = await adapter.connectionState
        XCTAssertEqual(state, .paused(reason: "background"))
        let stopCount = await fake.stopCallCount
        XCTAssertGreaterThanOrEqual(stopCount, 1, "A07: the DAT session must not outlive background")
        let pauses = await buffer.pauseCount
        XCTAssertGreaterThanOrEqual(pauses, 1)
    }

    // MARK: capturePhoto

    func testCapturePhotoReturnsLatestFrameAndFailsWithoutFrames() async throws {
        let fake = await MainActor.run { FakeLiveGlassesTransport() }
        let adapter = LiveMetaGlassesAdapter(frameSource: fake)

        // Disconnected → refused.
        do {
            _ = try await adapter.capturePhoto()
            XCTFail("capturePhoto must require connected or streaming glasses")
        } catch let error as NSError {
            XCTAssertEqual(error.code, 4103)
        }

        try await adapter.connectDevice()

        // Connected but no frame captured yet → honest failure (never synthetic data).
        do {
            _ = try await adapter.capturePhoto()
            XCTFail("capturePhoto without a captured frame must fail")
        } catch let error as NSError {
            XCTAssertEqual(error.code, 4104)
        }

        let jpeg = Data([0xFF, 0xD8])
        await fake.deliverFrame(jpeg)
        let photo = try await adapter.capturePhoto()
        XCTAssertEqual(photo, jpeg)
    }

    // MARK: Honest no-ops (documented design — see evidence README)

    func testLiveAdapterModeToggleAndPermissionHandoffAreHonestNoOps() async throws {
        let fake = await MainActor.run { FakeLiveGlassesTransport() }
        let adapter = LiveMetaGlassesAdapter(frameSource: fake)

        await adapter.toggleSimulationMode(enabled: true)
        let isSim = await adapter.isSimulationMode
        XCTAssertFalse(isSim, "The live adapter must never report simulation mode")

        try await adapter.connectDevice()
        // Documented no-op: the DAT transport requests camera permission inside its own
        // start() flow (RayBanManager pattern); the FrameSource seam has no separate hook.
        try await adapter.requestCameraPermissionAfterUserConfirmation()
    }

    // MARK: Selection factory (plan §8 P3-T1 contract)

    @MainActor
    func testFactorySelectionAndAvailabilitySurface() {
        // Explicit simulation request → the untouched simulation adapter (D4 default).
        let requested = GlassesAdapterFactory.makeAdapter(simulationModeRequested: true)
        XCTAssertTrue(requested is MetaGlassesAdapter)

        #if canImport(MWDATCore) && canImport(MWDATCamera)
        // DAT-linked build: a live request selects the live adapter (device pass is DEV-3
        // blocked — VM-only policy; see docs/merge-evidence/P3-T1/README.md).
        let live = GlassesAdapterFactory.makeAdapter(simulationModeRequested: false)
        XCTAssertTrue(live is LiveMetaGlassesAdapter)
        #else
        // macOS test build (no DAT modules): a live request must fall back to simulation
        // (D4 — no feature lost; simulation remains the default fallback).
        let fallback = GlassesAdapterFactory.makeAdapter(simulationModeRequested: false)
        XCTAssertTrue(
            fallback is MetaGlassesAdapter,
            "Without DAT modules the factory must keep simulation as the default fallback"
        )
        XCTAssertFalse(GlassesAdapterFactory.isLiveGlassesAvailable)
        XCTAssertEqual(GlassesAdapterFactory.registrationState, "unavailable")
        #endif
    }

    func testLiveAdapterAndFakeSatisfyTheirProtocolsAtCompileTime() {
        requireMetaGlassesAdapterProtocol(LiveMetaGlassesAdapter.self)
        requireLiveGlassesTransport(FakeLiveGlassesTransport.self)
    }
}