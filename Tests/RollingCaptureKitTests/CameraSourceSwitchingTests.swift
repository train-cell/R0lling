import XCTest
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
@testable import RollingCaptureKit

// P3-T2 camera source switching tests (master plan §8: "Ένα ενεργό capture source·
// μετάβαση με ασφαλή τερματισμό του προηγούμενου· JPEG output"). The coordinator
// under test (Sources/RollingCaptureKit/Camera/CaptureSourceCoordinator.swift) is
// pure Foundation + the FrameSource contract (DAT/FrameSource.swift), so every
// test runs on macOS with recording fakes — CameraManager (UIKit-guarded) and
// RayBanManager (MWDAT-guarded) are never instantiated here. Fake lifecycle
// semantics mirror the real conformers as pinned by FrameSourceContractTests:
// idempotent start (CameraManager.swift:76), stop clears isRunning synchronously
// (CameraManager.swift:159-164, RayBanManager.swift:401-437), consumeFrame is a
// non-destructive latestFrame read.

// MARK: - Recording fakes (shared event log = switch-order oracle)

@MainActor
private final class EventLog {
    private(set) var events: [String] = []
    func record(_ event: String) { events.append(event) }
}

@MainActor
private class RecordingFrameSource: FrameSource {
    var latestFrame: Data?
    private(set) var isRunning = false
    let sourceType: FrameSourceType
    private(set) var connectionStatus: FrameSourceStatus = .disconnected
    let eventLog: EventLog

    /// When set, start() throws this error before touching state (CameraError pattern).
    var startError: Error?
    /// Test hook: stop() does NOT clear isRunning — models a zombie session.
    var zombieOnStop = false

    private(set) var startCallCount = 0
    private(set) var stopCallCount = 0
    private(set) var consumeCallCount = 0
    /// Models pipeline buffer occupancy: increments per delivered frame, never resets.
    private(set) var frameBufferCount = 0

    init(sourceType: FrameSourceType, eventLog: EventLog) {
        self.sourceType = sourceType
        self.eventLog = eventLog
    }

    func start() throws {
        eventLog.record("\(sourceType.rawValue).start")
        startCallCount += 1
        guard !isRunning else { return } // mirrors CameraManager.start()'s guard (:76)
        if let startError { throw startError }
        connectionStatus = .connecting
        isRunning = true
        connectionStatus = .connected
    }

    func stop() {
        eventLog.record("\(sourceType.rawValue).stop")
        stopCallCount += 1
        guard isRunning else { return }
        if zombieOnStop { return } // stays running on purpose (zombie simulation)
        isRunning = false
        connectionStatus = .disconnected // latestFrame retained (CameraManager semantics)
    }

    func consumeFrame() -> Data? {
        consumeCallCount += 1
        return latestFrame // non-destructive read (both real conformers)
    }

    /// Test hook: simulates a captured frame arriving from the capture pipeline.
    func deliverFrame(_ data: Data) {
        latestFrame = data
        frameBufferCount += 1
    }
}

/// Frame source that can produce a true high-res snapshot — the RayBanManager
/// shape (captureHighResPhoto with SDK timeout + latestFrame fallback).
@MainActor
private final class RecordingPhotoSource: RecordingFrameSource, HighResPhotoSource {
    /// What the SDK photoDataPublisher delivers (nil models "no photo arrived").
    var photoResult: Data?
    /// Models `stream.capturePhoto(format: .jpeg)` acceptance (RayBanManager.swift:479-483).
    var sdkAcceptsCapture = true

    private(set) var highResCallCount = 0

    /// Mirrors RayBanManager.captureHighResPhoto() branch semantics
    /// (RayBanManager.swift:471-494): not running → latestFrame; SDK rejected →
    /// latestFrame; accepted but no photo within the app-level timeout (3.5s <
    /// the SDK's 10s, MERGE_DAT_1_1_0_NOTES.md §2 B5) → latestFrame fallback.
    func captureHighResPhoto() async -> Data? {
        highResCallCount += 1
        eventLog.record("\(sourceType.rawValue).captureHighResPhoto")
        guard isRunning else { return latestFrame }
        guard sdkAcceptsCapture else { return latestFrame }
        return photoResult ?? latestFrame
    }
}

#if canImport(MWDATCore) && canImport(MWDATCamera)
/// Compile-time proof: the shipped RayBanManager satisfies HighResPhotoSource on
/// DAT-linked builds (same pattern as FrameSourceContractTests.swift:208-215).
/// Compiles away on macOS test builds; the real-conformer proof runs on iOS builds.
private func requireHighResPhotoSourceConformance<T>(_ type: T.Type) where T: HighResPhotoSource {}
#endif

// MARK: - JPEG structural oracle (test-local, WAVEncoderGapTests pattern)

/// Independent minimal JPEG structure inspector: SOI marker, APPn segment, EOI
/// trailer. Deliberately NOT the production encoder — an oracle per tdd_guide.
private struct JPEGStructure {
    let hasSOI: Bool
    let appMarkerName: String? // e.g. "APP0".."APP15", nil when absent
    let hasEOI: Bool
}

private func inspectJPEGStructure(_ data: [UInt8]) -> JPEGStructure {
    guard data.count >= 4 else { return JPEGStructure(hasSOI: false, appMarkerName: nil, hasEOI: false) }
    // SOI: FF D8 at offset 0.
    let hasSOI = data[0] == 0xFF && data[1] == 0xD8
    // First marker segment after SOI must be FF Ex (APPn, n = 0...15).
    var appMarkerName: String?
    if hasSOI, data[2] == 0xFF, (0xE0...0xEF).contains(data[3]) {
        appMarkerName = "APP\(data[3] - 0xE0)"
    }
    // EOI: FF D9 as the final two bytes.
    let hasEOI = data.count >= 2 && data[data.count - 2] == 0xFF && data[data.count - 1] == 0xD9
    return JPEGStructure(hasSOI: hasSOI, appMarkerName: appMarkerName, hasEOI: hasEOI)
}

/// Encodes a real JPEG with ImageIO (independent encoder oracle, macOS-available).
private func makeJPEGBytes(width: Int = 8, height: Int = 6) -> Data? {
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.2, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let cgImage = context.makeImage() else { return nil }
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, cgImage, nil)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return data as Data
}

/// Decodability proof via ImageIO (stronger than magic bytes alone).
private func jpegIsDecodable(_ data: Data) -> Bool {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          CGImageSourceGetCount(source) > 0,
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return false }
    return image.width > 0 && image.height > 0
}

// MARK: - Tests

final class CameraSourceSwitchingTests: XCTestCase {

    @MainActor
    private func makeCoordinator() -> (CaptureSourceCoordinator, RecordingFrameSource, RecordingFrameSource, EventLog) {
        let log = EventLog()
        let iphone = RecordingFrameSource(sourceType: .iPhone, eventLog: log)
        let rayBan = RecordingFrameSource(sourceType: .rayBan, eventLog: log)
        let coordinator = CaptureSourceCoordinator(sources: [iphone, rayBan])
        return (coordinator, iphone, rayBan, log)
    }

    // MARK: (a) No double-start

    /// Baseline: activating a registered source starts exactly it and marks it active.
    @MainActor
    func testActivateStartsRegisteredSourceAndSetsActiveType() throws {
        let (coordinator, iphone, rayBan, log) = makeCoordinator()
        XCTAssertNil(coordinator.activeSourceType)
        try coordinator.activate(.iPhone)
        XCTAssertEqual(coordinator.activeSourceType, .iPhone)
        XCTAssertTrue(iphone.isRunning)
        XCTAssertFalse(rayBan.isRunning)
        XCTAssertEqual(log.events, ["iPhone Camera.start"])
    }

    /// Activating an unregistered source type is rejected; nothing starts.
    @MainActor
    func testActivateUnregisteredSourceThrowsAndStartsNothing() {
        let log = EventLog()
        let iphone = RecordingFrameSource(sourceType: .iPhone, eventLog: log)
        let coordinator = CaptureSourceCoordinator(sources: [iphone])
        XCTAssertThrowsError(try coordinator.activate(.rayBan)) { error in
            XCTAssertEqual(error as? CaptureSourceCoordinator.CoordinatorError, .sourceNotRegistered(.rayBan))
        }
        XCTAssertNil(coordinator.activeSourceType)
        XCTAssertEqual(iphone.startCallCount, 0)
        XCTAssertTrue(log.events.isEmpty)
    }

    /// No double-start: re-activating the already-active, running source is a no-op.
    @MainActor
    func testDoubleActivateIsIdempotentNoSecondStart() throws {
        let (coordinator, iphone, _, log) = makeCoordinator()
        try coordinator.activate(.iPhone)
        try coordinator.activate(.iPhone) // second call must not restart
        XCTAssertEqual(iphone.startCallCount, 1)
        XCTAssertTrue(iphone.isRunning)
        XCTAssertEqual(coordinator.activeSourceType, .iPhone)
        XCTAssertEqual(log.events, ["iPhone Camera.start"])
    }

    /// Starting the iPhone camera while DAT is active must STOP DAT first (never
    /// two concurrent starts) — the core "χωρίς δύο ενεργά sessions" invariant.
    @MainActor
    func testSwitchStopsPreviousSourceBeforeStartingNew() throws {
        let (coordinator, iphone, rayBan, log) = makeCoordinator()
        try coordinator.activate(.rayBan)
        try coordinator.activate(.iPhone) // switch while DAT active
        // Order oracle: DAT stop happens BEFORE iPhone start.
        XCTAssertEqual(log.events, ["Meta Ray-Ban.start", "Meta Ray-Ban.stop", "iPhone Camera.start"])
        XCTAssertFalse(rayBan.isRunning) // previous fully torn down
        XCTAssertTrue(iphone.isRunning)
        XCTAssertEqual(coordinator.activeSourceType, .iPhone)
    }

    /// Switching from idle starts only the new source (no spurious stops).
    @MainActor
    func testSwitchFromIdleStartsOnlyNewSource() throws {
        let (coordinator, _, rayBan, log) = makeCoordinator()
        try coordinator.activate(.rayBan)
        XCTAssertEqual(log.events, ["Meta Ray-Ban.start"])
        XCTAssertTrue(rayBan.isRunning)
    }

    // MARK: (c) Error recovery — failed switch leaves a known state

    @MainActor
    func testFailedSwitchLeavesKnownIdleStateAndRetrySucceeds() throws {
        struct FakeStartError: Error {}
        let (coordinator, iphone, rayBan, log) = makeCoordinator()
        try coordinator.activate(.rayBan)
        iphone.startError = FakeStartError()
        XCTAssertThrowsError(try coordinator.activate(.iPhone)) { error in
            XCTAssertTrue(error is FakeStartError)
        }
        // Known state: previous source torn down, NOTHING active (not half-active).
        XCTAssertFalse(rayBan.isRunning)
        XCTAssertNil(coordinator.activeSourceType)
        // Retry without the scripted error succeeds (state not corrupted).
        iphone.startError = nil
        try coordinator.activate(.iPhone)
        XCTAssertEqual(coordinator.activeSourceType, .iPhone)
        XCTAssertTrue(iphone.isRunning)
        XCTAssertEqual(log.events, [
            "Meta Ray-Ban.start", "Meta Ray-Ban.stop", // failed attempt teardown
            "iPhone Camera.start", "iPhone Camera.start" // failed attempt + retry
        ])
    }

    /// Zombie guard: if the previous source's stop() does NOT clear isRunning,
    /// the coordinator refuses to start a second session (teardownIncomplete) and
    /// keeps honest bookkeeping — no zombie + new source concurrency.
    @MainActor
    func testTeardownIncompleteRefusesToStartSecondSession() throws {
        let (coordinator, iphone, rayBan, log) = makeCoordinator()
        try coordinator.activate(.rayBan)
        rayBan.zombieOnStop = true
        XCTAssertThrowsError(try coordinator.activate(.iPhone)) { error in
            XCTAssertEqual(error as? CaptureSourceCoordinator.CoordinatorError, .teardownIncomplete(.rayBan))
        }
        XCTAssertEqual(iphone.startCallCount, 0) // new source NEVER started
        XCTAssertTrue(rayBan.isRunning)          // zombie still visible (honest state)
        XCTAssertEqual(coordinator.activeSourceType, .rayBan)
        // The zombie is detected again on the next switch attempt (no drift).
        XCTAssertThrowsError(try coordinator.activate(.iPhone))
    }

    /// stopAll() mirrors the app disconnect flow (CaptureSessionViewModel.swift:318-319
    /// stops both managers): every registered source is stopped, nothing active.
    @MainActor
    func testStopAllStopsEverySource() throws {
        let (coordinator, iphone, rayBan, _) = makeCoordinator()
        try coordinator.activate(.iPhone)
        coordinator.stopAll()
        XCTAssertFalse(iphone.isRunning)
        XCTAssertFalse(rayBan.isRunning)
        XCTAssertNil(coordinator.activeSourceType)
    }

    // MARK: (d/e) High-res snap routing + JPEG output contract

    /// Snap routes through the source's high-res photo path when it has one
    /// (RayBanManager shape), NOT through consumeFrame.
    @MainActor
    func testHighResSnapRoutesThroughPhotoCapableSource() async throws {
        let log = EventLog()
        let glasses = RecordingPhotoSource(sourceType: .rayBan, eventLog: log)
        let coordinator = CaptureSourceCoordinator(sources: [glasses])
        try coordinator.activate(.rayBan)
        glasses.deliverFrame(Data([0x0A])) // fallback frame (latestFrame)
        let photo = makeJPEGBytes()
        XCTAssertNotNil(photo)
        glasses.photoResult = photo

        let result = await coordinator.captureHighResPhoto()
        XCTAssertEqual(result, photo)
        XCTAssertEqual(glasses.highResCallCount, 1)
        XCTAssertEqual(glasses.consumeCallCount, 0) // consumeFrame NOT used
    }

    /// Plain sources (CameraManager shape — no high-res path) fall back to
    /// consumeFrame(); their pipeline frames are already JPEG-encoded.
    @MainActor
    func testHighResSnapFallsBackToConsumeFrameForPlainSources() async throws {
        let (coordinator, iphone, _, _) = makeCoordinator()
        try coordinator.activate(.iPhone)
        let frame = makeJPEGBytes()
        XCTAssertNotNil(frame)
        iphone.deliverFrame(frame!)

        let result = await coordinator.captureHighResPhoto()
        XCTAssertEqual(result, frame)
        XCTAssertEqual(iphone.consumeCallCount, 1)
    }

    /// Snap without an active source returns nil (no phantom capture).
    @MainActor
    func testHighResSnapWithoutActiveSourceReturnsNil() async {
        let (coordinator, _, _, _) = makeCoordinator()
        let result = await coordinator.captureHighResPhoto()
        XCTAssertNil(result)
    }

    /// High-res snap respects the source's timeout/fallback contract: when the SDK
    /// delivers no photo (app-level 3.5s fallback < SDK 10s timeout,
    /// MERGE_DAT_1_1_0_NOTES.md §2 B5) or rejects capturePhoto, the coordinator
    /// returns the source's latestFrame fallback verbatim — never nil-by-routing.
    @MainActor
    func testHighResSnapRespectsSourceTimeoutFallback() async throws {
        let log = EventLog()
        let glasses = RecordingPhotoSource(sourceType: .rayBan, eventLog: log)
        let coordinator = CaptureSourceCoordinator(sources: [glasses])
        try coordinator.activate(.rayBan)
        let fallbackFrame = makeJPEGBytes()
        XCTAssertNotNil(fallbackFrame)
        glasses.deliverFrame(fallbackFrame!) // streaming frame = fallback candidate

        // Case 1: accepted but no photo arrived within the timeout → latestFrame.
        glasses.photoResult = nil
        let timeoutFallback = await coordinator.captureHighResPhoto()
        XCTAssertEqual(timeoutFallback, fallbackFrame)
        // Case 2: SDK rejected capturePhoto (accepted == false) → latestFrame.
        glasses.sdkAcceptsCapture = false
        let rejectedFallback = await coordinator.captureHighResPhoto()
        XCTAssertEqual(rejectedFallback, fallbackFrame)
        // Case 3: source stopped → still the latestFrame fallback (RayBanManager:472-474).
        glasses.stop()
        let stoppedFallback = await coordinator.captureHighResPhoto()
        XCTAssertEqual(stoppedFallback, fallbackFrame)
    }

    /// JPEG output contract: photo bytes flowing through the fake capture pipeline
    /// (both snap routes) are structurally valid JPEG — SOI + APPn + EOI — and
    /// decode via ImageIO. Negative controls prove the oracle has teeth.
    @MainActor
    func testSnapReturnsValidJpegBytes() async throws {
        let jpeg = try XCTUnwrap(makeJPEGBytes())
        let bytes = [UInt8](jpeg)

        // Positive: the oracle-encoded JPEG passes the structural check.
        let structure = inspectJPEGStructure(bytes)
        XCTAssertTrue(structure.hasSOI, "missing SOI marker (FF D8)")
        XCTAssertNotNil(structure.appMarkerName, "missing APPn marker segment after SOI")
        XCTAssertTrue(structure.hasEOI, "missing EOI trailer (FF D9)")
        XCTAssertTrue(jpegIsDecodable(jpeg), "ImageIO could not decode the oracle JPEG")

        // Positive: glasses snap route returns valid JPEG bytes.
        let log = EventLog()
        let glasses = RecordingPhotoSource(sourceType: .rayBan, eventLog: log)
        let coordinator = CaptureSourceCoordinator(sources: [glasses])
        try coordinator.activate(.rayBan)
        glasses.photoResult = jpeg
        let rawSnap = await coordinator.captureHighResPhoto()
        let snapResult = try XCTUnwrap(rawSnap)
        let snapStructure = inspectJPEGStructure([UInt8](snapResult))
        XCTAssertTrue(snapStructure.hasSOI && snapStructure.appMarkerName != nil && snapStructure.hasEOI)
        XCTAssertTrue(jpegIsDecodable(snapResult))

        // Positive: iPhone snap route (consumeFrame) returns valid JPEG bytes.
        let iphoneLog = EventLog()
        let iphone = RecordingFrameSource(sourceType: .iPhone, eventLog: iphoneLog)
        let cameraCoordinator = CaptureSourceCoordinator(sources: [iphone])
        try cameraCoordinator.activate(.iPhone)
        iphone.deliverFrame(jpeg)
        let rawCameraSnap = await cameraCoordinator.captureHighResPhoto()
        let cameraSnap = try XCTUnwrap(rawCameraSnap)
        XCTAssertTrue(jpegIsDecodable(cameraSnap))

        // Negative controls: non-JPEG payloads FAIL the structural check.
        let pngMagic = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        XCTAssertFalse(inspectJPEGStructure([UInt8](pngMagic)).hasSOI)
        XCTAssertFalse(inspectJPEGStructure([0x01, 0x02, 0x03, 0x04]).hasSOI)
        XCTAssertFalse(inspectJPEGStructure([]).hasSOI)
    }

    /// Compile-time proof on DAT-linked builds that RayBanManager (the shipped
    /// high-res source) satisfies HighResPhotoSource. macOS: compiles away.
    #if canImport(MWDATCore) && canImport(MWDATCamera)
    func testRayBanManagerSatisfiesHighResPhotoSourceContract() {
        requireHighResPhotoSourceConformance(RayBanManager.self)
    }
    #endif

    // MARK: G4(a) VM-level substitution — 50× switch stress probe

    /// Repeated-switch stress (plan §8 P3-T2 independent check, VM substitution
    /// per DEV-3): 50 rapid alternating switches with recording fakes. Asserts
    /// (1) never two concurrent sessions, (2) no zombie starts/stops in the event
    /// trace, (3) exact start/stop accounting (no double-starts), (4) frame-buffer
    /// counters stay linear/bounded — no accumulation across switches. Limits:
    /// MetalFrameBufferPool / DAT H264 buffers are NOT part of this seam (the
    /// coordinator moves Data? bytes only); hardware memory checks stay BLOCKED DEV-3.
    @MainActor
    func testStressFiftyRapidSwitchesNoZombiesStableAllocation() throws {
        let (coordinator, iphone, rayBan, log) = makeCoordinator()
        let sources = [iphone, rayBan]

        // Baseline: nothing running, no buffers.
        XCTAssertEqual(sources.filter { $0.isRunning }.count, 0)
        XCTAssertEqual(iphone.frameBufferCount + rayBan.frameBufferCount, 0)

        let switchCount = 50
        for index in 0..<switchCount {
            let target: FrameSourceType = (index % 2 == 0) ? .iPhone : .rayBan
            try coordinator.activate(target)
            // Invariant after EVERY switch: exactly one active session.
            XCTAssertEqual(sources.filter { $0.isRunning }.count, 1, "switch #\(index)")
            // Model pipeline traffic: one frame delivered to the active source.
            (target == .iPhone ? iphone : rayBan).deliverFrame(Data([0xFF, 0xD8, 0xFF, 0xE0]))
        }

        // Exact accounting: alternating starts ⇒ 25 starts + 24 stops per the trace
        // (last source stays active). Any double-start or missed stop breaks this.
        XCTAssertEqual(iphone.startCallCount, 25)
        XCTAssertEqual(rayBan.startCallCount, 25)
        XCTAssertEqual(iphone.stopCallCount, 25)
        XCTAssertEqual(rayBan.stopCallCount, 24)
        XCTAssertEqual(coordinator.activeSourceType, .rayBan)

        // Event-trace replay: a start may NEVER occur while another source runs,
        // and a stop must always target the running source (zombie detector).
        var running: FrameSourceType?
        for event in log.events {
            let parts = event.split(separator: ".", maxSplits: 1)
            XCTAssertEqual(parts.count, 2)
            let name = String(parts[0])
            let action = String(parts[1])
            let type: FrameSourceType = (name == "iPhone Camera") ? .iPhone : .rayBan
            if action == "start" {
                XCTAssertNil(running, "double-start detected at event: \(event)")
                running = type
            } else {
                XCTAssertEqual(running, type, "stop without matching start: \(event)")
                running = nil
            }
        }
        XCTAssertEqual(running, .rayBan) // final state: last source still active

        // Frame-buffer stability: counters grew linearly with delivered frames
        // (25 each), never reset/accumulated beyond delivery — no leak across 50 switches.
        XCTAssertEqual(iphone.frameBufferCount, 25)
        XCTAssertEqual(rayBan.frameBufferCount, 25)

        // Full teardown returns to baseline: zero running sessions.
        coordinator.stopAll()
        XCTAssertEqual(sources.filter { $0.isRunning }.count, 0)
        XCTAssertNil(coordinator.activeSourceType)
    }
}