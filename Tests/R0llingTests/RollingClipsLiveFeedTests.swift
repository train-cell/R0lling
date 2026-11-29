import XCTest
import AVFoundation
@testable import R0lling
import RollingCaptureKit

// P7-T2 (master plan §8): Rolling clips με πραγματικό DAT feed — synthetic frames through
// a FAKE live source pin the live-feed contract on macOS (no DAT SDK needed):
//   Frames → RollingBufferService.appendSample (real derived timestamps) ·
//   clip → υπάρχον exporter/committer · simulation όταν δεν υπάρχει live source (D4).
//
// Oracles (read, not invented):
//   - LiveMetaGlassesAdapter (P3-T1): latest-frame-wins ingestion, arrival-derived
//     timestamps, A06 generation semantics — pinned here against the REAL buffer.
//   - MetaGlassesAdapter simulation loop (D4): synthetic byte pattern (frameIndex%255
//     fill, keyframe every 30, audio 0xAA every 3) — pinned UNCHANGED.
//   - CaptureSourceCoordinator (P3-T2): safe-teardown/no-double-start invariant —
//     pinned here at adapter level via AppState.teardownOutgoingFeed (P7-T2 wiring).
//   - RollingBufferTests: window trim / memory limit / generation semantics stay green.

// MARK: - Test-local fake live source (LiveGlassesTransport seam)

/// Minimal scriptable fake: settles .connected immediately (CameraManager pattern),
/// delivers frames with a monotonic count (latest-frame-wins read semantics).
@MainActor
private final class FakeLiveFeedTransport: LiveGlassesTransport {
    var latestFrame: Data?
    private(set) var isRunning = false
    let sourceType: FrameSourceType = .rayBan
    private(set) var connectionStatus: FrameSourceStatus = .disconnected
    var deviceDisplayName: String = "Fake Ray-Ban Gen 2"
    var batteryPercent: Int? = 42
    var telemetry = LiveGlassesTelemetry(linkState: .connected, batteryPercent: 42)
    private(set) var capturedFrameCount = 0

    func start() throws {
        isRunning = true
        connectionStatus = .connected
    }

    func stop() {
        isRunning = false
        connectionStatus = .disconnected
    }

    func consumeFrame() -> Data? { latestFrame } // non-destructive (both real conformers)

    func deliverFrame(_ data: Data) {
        latestFrame = data
        capturedFrameCount += 1
    }
}

// MARK: - Tests

final class RollingClipsLiveFeedTests: XCTestCase {
    var mediaStorage: MediaStorageService!
    var bufferService: RollingBufferService!
    var tempDirectory: URL!

    /// Distinctive live-feed payload (simulation fingerprints are 15000/4000/512 bytes).
    private static let livePayload = Data(repeating: 0xBB, count: 777)

    override func setUp() async throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TestLiveFeed_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        mediaStorage = MediaStorageService(baseDirectory: tempDirectory)
        bufferService = RollingBufferService(mediaStorage: mediaStorage)
    }

    override func tearDown() async throws {
        if let dir = tempDirectory {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    // MARK: Helpers

    /// Polls until the condition holds (ingestion loops run at 250ms; simulation at ~33ms).
    private func waitUntil(
        _ description: String,
        timeoutIterations: Int = 100,
        _ condition: () async -> Bool
    ) async {
        for _ in 0..<timeoutIterations {
            if await condition() { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("Timeout waiting for: \(description)")
    }

    private func makeLiveAdapter(
        _ fake: FakeLiveFeedTransport,
        targetSeconds: Double = 10.0
    ) -> LiveMetaGlassesAdapter {
        LiveMetaGlassesAdapter(
            frameSource: fake,
            bufferService: bufferService,
            initialBufferTargetSeconds: targetSeconds
        )
    }

    /// Connects + starts a fake-backed live adapter and delivers `count` frames,
    /// waiting for each ingestion before the next (latest-frame-wins coalescing).
    private func startLiveFeedAndDeliver(_ fake: FakeLiveFeedTransport, count: Int) async throws -> LiveMetaGlassesAdapter {
        let adapter = makeLiveAdapter(fake)
        try await adapter.connectDevice()
        try await adapter.startStreaming()
        for _ in 0..<count {
            await fake.deliverFrame(Self.livePayload)
            let expected = await bufferService.diagnosticSamples.filter { $0.byteCount == Self.livePayload.count }.count
            await waitUntil("live frame ingestion") {
                let n = await self.bufferService.diagnosticSamples.filter { $0.byteCount == Self.livePayload.count }.count
                return n > expected
            }
        }
        return adapter
    }

    // MARK: 1. Live feed wiring — frames reach the buffer with real derived timestamps

    func testLiveFeedFramesReachBufferWithDerivedTimestamps() async throws {
        let fake = await MainActor.run { FakeLiveFeedTransport() }
        _ = try await startLiveFeedAndDeliver(fake, count: 2)

        let samples = await bufferService.diagnosticSamples
        XCTAssertGreaterThanOrEqual(samples.count, 2)
        XCTAssertTrue(samples.allSatisfy { $0.byteCount == Self.livePayload.count }, "Only the live feed appends")
        XCTAssertTrue(samples.allSatisfy { $0.timestampSeconds >= 0 }, "Arrival-derived timestamps are non-negative")
        let timestamps = samples.map(\.timestampSeconds)
        XCTAssertEqual(timestamps, timestamps.sorted(), "Buffer keeps PTS order (late packets dropped)")
        XCTAssertTrue(samples.allSatisfy(\.isKeyframe), "Glasses JPEG frames are independently decodable")
        let duration = await bufferService.availableDuration
        XCTAssertGreaterThanOrEqual(duration, 0)
    }

    // MARK: 2. Clip path — existing exporter consumes the live-fed buffer

    func testLiveFeedClipExportPlayableWithBoundedDuration() async throws {
        let fake = await MainActor.run { FakeLiveFeedTransport() }
        _ = try await startLiveFeedAndDeliver(fake, count: 3)

        let result = try await bufferService.triggerClip(requestedSeconds: 10.0)
        XCTAssertGreaterThan(result.duration, 0)
        XCTAssertLessThanOrEqual(result.duration, 10.0, "Clip duration bounded by the rolling window")
        XCTAssertEqual(result.frameCount, 3)
        XCTAssertTrue(result.isPlayable)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.fileURL.path))
        // JPEG frames are not Annex-B NAL → existing exporter emits the validated
        // playable placeholder (A05/R3-002 semantics — honest, never fake video).
        XCTAssertTrue(result.isSimulationPlaceholder)

        let asset = AVURLAsset(url: result.fileURL)
        let isPlayable = try await asset.load(.isPlayable)
        XCTAssertTrue(isPlayable, "AVFoundation must open the exported clip")
    }

    // MARK: 3. Buffer timing — durations derive from sample timestamps (PTS)

    func testBufferTimingDerivedFromSampleTimestamps() async throws {
        await bufferService.startBuffering(targetSeconds: 10.0)
        for (i, t) in [0.0, 1.0, 2.0, 3.0].enumerated() {
            await bufferService.appendSample(sample: BufferedSample(
                timestampSeconds: t,
                isKeyframe: i == 0,
                isAudio: false,
                data: Data([UInt8(i)])
            ))
        }

        let duration = await bufferService.availableDuration
        XCTAssertEqual(duration, 3.0, accuracy: 0.001, "availableDuration = last PTS - first PTS")

        let result = try await bufferService.triggerClip(requestedSeconds: 10.0)
        XCTAssertEqual(result.duration, 3.0, accuracy: 0.05, "Clip duration derives from sample PTS span")
        XCTAssertEqual(result.frameCount, 4)
    }

    // MARK: 4. Overflow — window trim + hard memory limit under live-style feed

    func testOverflowTrimsRollingWindowAndDropsOversizedSamples() async throws {
        await bufferService.startBuffering(targetSeconds: 5.0)
        for i in 0..<120 { // 12s of frames into a 5s window
            await bufferService.appendSample(sample: BufferedSample(
                timestampSeconds: Double(i) * 0.1,
                isKeyframe: i % 10 == 0,
                isAudio: false,
                data: Data([UInt8(i % 251)])
            ))
        }
        let trimmed = await bufferService.availableDuration
        XCTAssertGreaterThan(trimmed, 0)
        XCTAssertLessThanOrEqual(trimmed, 7.0, "Window trims to target + 1s headroom (keyframe-aligned)")

        // Oversized sample (> 25 MB hard limit) is dropped — buffer content unchanged.
        await bufferService.appendSample(sample: BufferedSample(
            timestampSeconds: 12.0,
            isKeyframe: true,
            isAudio: false,
            data: Data(count: 26 * 1024 * 1024)
        ))
        let afterOversized = await bufferService.availableDuration
        XCTAssertEqual(afterOversized, trimmed, accuracy: 0.001, "Oversized sample must not enter the buffer")
    }

    // MARK: 5. Interruption mid-clip — partial clip DISCARDED (existing semantics pinned)

    func testInterruptionMidClipDiscardsPartialClip() async throws {
        let fake = await MainActor.run { FakeLiveFeedTransport() }
        _ = try await startLiveFeedAndDeliver(fake, count: 1)
        let generationBefore = await bufferService.streamGeneration

        await bufferService.markStreamInterrupted(reason: "test_mid_clip")

        let generationAfter = await bufferService.streamGeneration
        XCTAssertNotEqual(generationBefore, generationAfter, "A06: interrupt bumps the stream generation")
        let duration = await bufferService.availableDuration
        XCTAssertEqual(duration, 0.0, "Interrupt clears the partial clip")

        do {
            _ = try await bufferService.triggerClip(requestedSeconds: 10.0)
            XCTFail("An interrupted buffer must not export a clip")
        } catch let error as NSError {
            XCTAssertEqual(error.code, 3001, "Empty buffer → honest failure, never a partial clip")
        }
    }

    // MARK: 6. Graceful stop — partial clip stays COMMITTABLE (existing semantics pinned)

    func testGracefulStopKeepsPartialClipCommittable() async throws {
        let fake = await MainActor.run { FakeLiveFeedTransport() }
        let adapter = try await startLiveFeedAndDeliver(fake, count: 2)
        let spanBeforeStop = await bufferService.availableDuration

        await adapter.stopStreaming() // graceful stop: NO interrupt — samples preserved

        let result = try await bufferService.triggerClip(requestedSeconds: 10.0)
        XCTAssertGreaterThan(result.duration, 0)
        XCTAssertLessThanOrEqual(result.duration, spanBeforeStop + 0.05, "Partial clip exports the preserved samples")
        XCTAssertTrue(result.isPlayable)
    }

    // MARK: 7. Disconnect mid-stream — policy interrupt blocks the clip (end-to-end)

    func testDisconnectDeviceInterruptsBufferAndBlocksClip() async throws {
        let fake = await MainActor.run { FakeLiveFeedTransport() }
        let adapter = try await startLiveFeedAndDeliver(fake, count: 1)

        await adapter.disconnectDevice() // default policy clearBufferOnDisconnect = true

        let duration = await bufferService.availableDuration
        XCTAssertEqual(duration, 0.0, "Disconnect interrupts the buffer (A06 — no gap stitching)")
        do {
            _ = try await bufferService.triggerClip(requestedSeconds: 10.0)
            XCTFail("A disconnected feed must not leave a committable clip")
        } catch let error as NSError {
            XCTAssertEqual(error.code, 3001)
        }
    }

    // MARK: 8. Simulation fallback (D4) — feed pattern UNCHANGED

    func testSimulationFeedUnchangedD4Pattern() async throws {
        let adapter = MetaGlassesAdapter(bufferService: bufferService, initialBufferTargetSeconds: 10.0)
        try await adapter.connectDevice()
        try await adapter.startStreaming()

        await waitUntil("simulation ingestion") {
            let n = await self.bufferService.diagnosticSamples.count
            return n >= 2
        }

        let samples = await bufferService.diagnosticSamples
        // First simulation frame: t=0.0, keyframe, 15000 bytes filled with frameIndex%255 == 0x00.
        let firstVideo = try XCTUnwrap(samples.first { !$0.isAudio })
        XCTAssertEqual(firstVideo.timestampSeconds, 0.0, accuracy: 0.0001)
        XCTAssertEqual(firstVideo.byteCount, 15000, "Simulation keyframe size unchanged (D4)")
        XCTAssertTrue(firstVideo.isKeyframe)
        // Synthetic audio every 3rd frame: 512 bytes (0xAA fill).
        XCTAssertTrue(
            samples.contains { $0.isAudio && $0.byteCount == 512 },
            "Simulation audio feed unchanged (D4)"
        )
        await adapter.stopStreaming()
    }

    // MARK: 9. No live source → factory keeps the simulation feed (D4 default fallback)

    @MainActor
    func testFactoryFallbackKeepsSimulationFeedWhenNoLiveSource() async throws {
        #if canImport(MWDATCore) && canImport(MWDATCamera)
        throw XCTSkip("DAT-linked build: live selection is available here (device pass is DEV-3 blocked)")
        #else
        let adapter = GlassesAdapterFactory.makeAdapter(
            simulationModeRequested: false,
            bufferService: bufferService
        )
        XCTAssertTrue(adapter is MetaGlassesAdapter, "Without DAT modules the factory must keep simulation (D4)")

        try await adapter.connectDevice()
        try await adapter.startStreaming()
        await waitUntil("fallback simulation feed") {
            let n = await self.bufferService.diagnosticSamples.count
            return n >= 1
        }
        let samples = await bufferService.diagnosticSamples
        XCTAssertTrue(
            samples.contains { $0.byteCount == 15000 || $0.byteCount == 4000 },
            "Simulation synthetic frames feed the buffer when no live source exists"
        )
        await adapter.stopStreaming()
        #endif
    }

    // MARK: 10. No double-start — repeated stream start feeds exactly once

    func testRepeatedStreamStartDoesNotDoubleFeed() async throws {
        // Live adapter: two startStreaming calls → one ingestion loop.
        let fake = await MainActor.run { FakeLiveFeedTransport() }
        let liveAdapter = makeLiveAdapter(fake)
        try await liveAdapter.connectDevice()
        try await liveAdapter.startStreaming()
        try await liveAdapter.startStreaming() // already .streaming → documented no-op

        await fake.deliverFrame(Self.livePayload)
        await waitUntil("single live ingestion") {
            let n = await self.bufferService.diagnosticSamples.filter { $0.byteCount == Self.livePayload.count }.count
            return n >= 1
        }
        try? await Task.sleep(nanoseconds: 400_000_000) // would catch a duplicate loop
        let liveSamples = await bufferService.diagnosticSamples.filter { $0.byteCount == Self.livePayload.count }
        XCTAssertEqual(liveSamples.count, 1, "One delivery must produce exactly one sample (no double-start)")

        await liveAdapter.stopStreaming()

        // Simulation adapter: two startStreaming calls → one loop (single t=0.0 video frame).
        let simBuffer = RollingBufferService(mediaStorage: mediaStorage)
        let simAdapter = MetaGlassesAdapter(bufferService: simBuffer, initialBufferTargetSeconds: 10.0)
        try await simAdapter.connectDevice()
        try await simAdapter.startStreaming()
        try await simAdapter.startStreaming()

        await waitUntil("simulation ingestion") {
            let n = await simBuffer.diagnosticSamples.count
            return n >= 1
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        let zeroTimeVideo = await simBuffer.diagnosticSamples.filter {
            !$0.isAudio && $0.timestampSeconds == 0.0
        }
        XCTAssertEqual(zeroTimeVideo.count, 1, "A double simulation loop would duplicate the t=0.0 frame")
        await simAdapter.stopStreaming()
    }

    // MARK: 11. Restart after stop — fresh generation, no gap stitching (A06)

    func testRestartAfterStopUsesFreshGenerationWithoutGapStitch() async throws {
        let fake = await MainActor.run { FakeLiveFeedTransport() }
        let adapter = try await startLiveFeedAndDeliver(fake, count: 1)
        let generationBefore = await bufferService.streamGeneration

        await adapter.stopStreaming()
        try await adapter.startStreaming() // fresh session: new generation, buffer cleared

        let generationAfter = await bufferService.streamGeneration
        XCTAssertNotEqual(generationBefore, generationAfter, "Restart starts a new stream generation")

        await fake.deliverFrame(Self.livePayload)
        await waitUntil("post-restart ingestion") {
            let n = await self.bufferService.diagnosticSamples.filter { $0.byteCount == Self.livePayload.count }.count
            return n >= 1
        }
        let samples = await bufferService.diagnosticSamples.filter { $0.byteCount == Self.livePayload.count }
        XCTAssertEqual(samples.count, 1, "Pre-restart samples must not survive into the new session")
    }

    // MARK: 12. Feed-source switch — teardown stops the outgoing feed (P7-T2 wiring pin)

    /// AppState.setGlassesSimulationMode routes every switch through
    /// `AppState.teardownOutgoingFeed` (P3-T2 coordinator invariant at adapter level):
    /// the outgoing stream stops BEFORE the new source takes over the buffer, so two
    /// ingestion loops never feed one buffer. Pinned without a DAT build via the seam.
    func testFeedSwitchTeardownStopsOutgoingFeedBeforeLiveTakesOver() async throws {
        let fake = await MainActor.run { FakeLiveFeedTransport() }

        // Outgoing simulation feed is running…
        let simAdapter = MetaGlassesAdapter(bufferService: bufferService, initialBufferTargetSeconds: 10.0)
        try await simAdapter.connectDevice()
        try await simAdapter.startStreaming()
        await waitUntil("simulation feed running") {
            let n = await self.bufferService.diagnosticSamples.count
            return n >= 2
        }

        // …the switch tears it down (the exact call AppState makes)…
        await AppState.teardownOutgoingFeed(simAdapter)

        // …and the incoming live feed takes over the same buffer.
        let liveAdapter = try await startLiveFeedAndDeliver(fake, count: 1)
        try? await Task.sleep(nanoseconds: 500_000_000) // > 15 simulation frames if the loop survived

        let samples = await bufferService.diagnosticSamples
        XCTAssertTrue(
            samples.contains { $0.byteCount == Self.livePayload.count },
            "Live feed appends after the switch"
        )
        XCTAssertFalse(
            samples.contains { $0.byteCount == 15000 || $0.byteCount == 4000 || $0.byteCount == 512 },
            "Torn-down simulation feed must not append into the live session (no double-start)"
        )
        await liveAdapter.stopStreaming()
    }

    // MARK: 13. Hazard negative control — two concurrent streams WOULD contaminate

    /// Documents WHY the teardown invariant exists: without it, an outgoing simulation
    /// loop keeps appending synthetic samples (tagged with the NEW generation) into the
    /// live session. If feed isolation ever regresses, this test fails loudly.
    func testHazardTwoConcurrentStreamsContaminateBufferWithoutTeardown() async throws {
        let fake = await MainActor.run { FakeLiveFeedTransport() }

        let simAdapter = MetaGlassesAdapter(bufferService: bufferService, initialBufferTargetSeconds: 10.0)
        try await simAdapter.connectDevice()
        try await simAdapter.startStreaming()
        await waitUntil("simulation feed running") {
            let n = await self.bufferService.diagnosticSamples.count
            return n >= 2
        }

        // NO teardown — the live feed takes over while simulation keeps running.
        let liveAdapter = try await startLiveFeedAndDeliver(fake, count: 1)
        await waitUntil("hazard contamination") {
            let n = await self.bufferService.diagnosticSamples.filter { $0.byteCount == 15000 || $0.byteCount == 4000 }.count
            return n >= 1
        }

        let samples = await bufferService.diagnosticSamples
        XCTAssertTrue(
            samples.contains { $0.byteCount == Self.livePayload.count },
            "Live feed appends"
        )
        XCTAssertTrue(
            samples.contains { $0.byteCount == 15000 || $0.byteCount == 4000 },
            "Without teardown the outgoing simulation feed contaminates the live session"
        )
        await liveAdapter.stopStreaming()
        await simAdapter.stopStreaming()
    }
}
