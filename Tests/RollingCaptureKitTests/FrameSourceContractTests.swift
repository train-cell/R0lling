import XCTest
@testable import RollingCaptureKit

// P2-T3 FrameSource contract tests (master plan §8 line 389: "FrameSource
// contract with a fake source"). The FrameSource protocol (DAT/FrameSource.swift:18-27)
// is the seam a
// third adapter (P3-T1 LiveMetaGlassesAdapter) must implement. These tests pin the
// contract semantics that BOTH existing conformers already exhibit, so the fake
// below is a faithful oracle — not an invention:
//
//   - CameraManager (Camera/CameraManager.swift): start() guard !isRunning idempotency
//     (:76), status .connecting set synchronously before async work (:146), then
//     isRunning/.connected on main (:152-153); stop() guard + .disconnected (:159-164)
//     RETAINS latestFrame; consumeFrame() is a NON-DESTRUCTIVE read of latestFrame
//     (:166-176, "Return latest frame but DON'T nil it").
//   - RayBanManager (DAT/RayBanManager.swift): consumeFrame() returns latestFrame
//     (:504-506); stop() resets to .disconnected and CLEARS latestFrame (:396-420).
//     The stop-time frame retention divergence is documented as a contract finding
//     (evidence README), not fixed here (R12: no Sources edits).
//
// The protocol itself mandates no transitions; the fake models the observable
// lifecycle consumers rely on (CaptureSessionViewModel.swift:394-402 maps a throwing
// start() to frameSourceStatus = .error).

// MARK: - Test-local fake implementing the FrameSource contract

/// Scriptable fake frame source. Mirrors CameraManager's observable lifecycle
/// (idempotent start, non-destructive consumeFrame, stop retains last frame).
@MainActor
private final class FakeFrameSource: FrameSource {
    var latestFrame: Data?
    private(set) var isRunning: Bool = false
    let sourceType: FrameSourceType
    private(set) var connectionStatus: FrameSourceStatus = .disconnected

    /// When set, start() throws this error and leaves state untouched (the
    /// RayBanManager pattern sets .error on its own status; the session pattern
    /// at CaptureSessionViewModel.swift:402 maps the throw to its own .error).
    var startError: Error?
    private(set) var startCallCount = 0

    init(sourceType: FrameSourceType = .iPhone) {
        self.sourceType = sourceType
    }

    func start() throws {
        startCallCount += 1
        guard !isRunning else { return } // mirrors CameraManager.start()'s guard (:76)
        if let startError { throw startError }
        connectionStatus = .connecting   // mirrors CameraManager (:146)
        // No real hardware: complete the transition synchronously.
        isRunning = true
        connectionStatus = .connected
    }

    func stop() {
        guard isRunning else { return } // mirrors CameraManager.stop()'s guard (:160)
        isRunning = false
        connectionStatus = .disconnected // latestFrame retained (CameraManager semantics)
    }

    func consumeFrame() -> Data? {
        return latestFrame // non-destructive read (both real conformers)
    }

    /// Test hook: simulates a captured frame arriving from the capture pipeline.
    func deliverFrame(_ data: Data) {
        latestFrame = data
    }
}

#if canImport(UIKit)
/// Compile-time proof helper: the type argument must satisfy FrameSource.
private func requireFrameSourceConformance<T>(_ type: T.Type) where T: FrameSource {}
#endif

/// FrameSourceStatus is not Equatable (product type; R12 forbids source edits),
/// so status comparisons go through this test-local case-key oracle.
private func statusKey(_ status: FrameSourceStatus) -> String {
    switch status {
    case .disconnected: return "disconnected"
    case .connecting: return "connecting"
    case .connected: return "connected"
    case .error(let msg): return "error:\(msg)"
    }
}

// MARK: - Contract tests

final class FrameSourceContractTests: XCTestCase {

    /// Initial state per the contract surface: not running, disconnected, no frame.
    @MainActor
    func testInitialContractStateIsDisconnectedWithNoFrame() {
        let fake = FakeFrameSource()
        XCTAssertFalse(fake.isRunning)
        XCTAssertEqual(statusKey(fake.connectionStatus), "disconnected")
        XCTAssertFalse(fake.connectionStatus.isConnected)
        XCTAssertNil(fake.latestFrame)
        XCTAssertNil(fake.consumeFrame())
    }

    /// start() success: running + connected (CameraManager observable semantics).
    @MainActor
    func testStartTransitionsToRunningAndConnected() throws {
        let fake = FakeFrameSource()
        try fake.start()
        XCTAssertTrue(fake.isRunning)
        XCTAssertEqual(statusKey(fake.connectionStatus), "connected")
        XCTAssertTrue(fake.connectionStatus.isConnected)
        // No frames captured yet — consume stays nil.
        XCTAssertNil(fake.consumeFrame())
    }

    /// Idempotent start: a second start() while running is a no-op (CameraManager
    /// guard !isRunning, :76). The session calls start() from multiple UI paths.
    @MainActor
    func testStartWhileRunningIsIdempotent() throws {
        let fake = FakeFrameSource()
        try fake.start()
        fake.deliverFrame(Data([0xFF]))
        try fake.start() // second call must not reset state or drop the frame
        XCTAssertEqual(fake.startCallCount, 2)
        XCTAssertTrue(fake.isRunning)
        XCTAssertEqual(statusKey(fake.connectionStatus), "connected")
        XCTAssertEqual(fake.consumeFrame(), Data([0xFF]))
    }

    /// consumeFrame() is a NON-DESTRUCTIVE read: the same frame is returned twice
    /// (CameraManager.swift:166-176 — "Return latest frame but DON'T nil it").
    @MainActor
    func testConsumeFrameReturnsDeliveredFrameAndIsNonDestructive() throws {
        let fake = FakeFrameSource()
        try fake.start()
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0]) // JPEG SOI marker prefix (fake payload)
        fake.deliverFrame(jpeg)
        XCTAssertEqual(fake.consumeFrame(), jpeg)
        XCTAssertEqual(fake.consumeFrame(), jpeg) // second read returns the same frame
        XCTAssertNotNil(fake.latestFrame)         // still retained after consumption
    }

    /// Latest-frame-wins: a newer delivery replaces the previous frame.
    @MainActor
    func testNewFrameDeliveryReplacesPreviousLatestFrame() throws {
        let fake = FakeFrameSource()
        try fake.start()
        fake.deliverFrame(Data([0x01]))
        fake.deliverFrame(Data([0x02, 0x03]))
        XCTAssertEqual(fake.consumeFrame(), Data([0x02, 0x03]))
    }

    /// stop(): not running + disconnected; CameraManager semantics RETAIN the last
    /// frame (RayBanManager diverges by clearing it — documented finding, not fixed).
    @MainActor
    func testStopReturnsToDisconnectedAndRetainsLastFrame() throws {
        let fake = FakeFrameSource()
        try fake.start()
        fake.deliverFrame(Data([0x0A]))
        fake.stop()
        XCTAssertFalse(fake.isRunning)
        XCTAssertEqual(statusKey(fake.connectionStatus), "disconnected")
        XCTAssertFalse(fake.connectionStatus.isConnected)
        XCTAssertEqual(fake.consumeFrame(), Data([0x0A])) // retained (CameraManager)
    }

    /// Failure path: a throwing start() propagates the error and leaves the source
    /// stopped/disconnected (safe default — no phantom running state).
    @MainActor
    func testStartErrorPropagatesAndLeavesSourceStopped() {
        struct FakeStartError: Error, LocalizedError {
            var errorDescription: String? { "no camera available" }
        }
        let fake = FakeFrameSource()
        fake.startError = FakeStartError()
        XCTAssertThrowsError(try fake.start()) { error in
            XCTAssertTrue(error is FakeStartError)
        }
        XCTAssertFalse(fake.isRunning)
        XCTAssertEqual(statusKey(fake.connectionStatus), "disconnected")
        // A retry without the scripted error succeeds (state was not corrupted).
        fake.startError = nil
        XCTAssertNoThrow(try fake.start())
        XCTAssertTrue(fake.isRunning)
    }

    /// The protocol works as a @MainActor existential (P3-T1 will add a third
    /// conformer; consumers may hold `any FrameSource`).
    @MainActor
    func testProtocolUsableAsExistential() throws {
        let fake = FakeFrameSource(sourceType: .rayBan)
        let source: any FrameSource = fake
        XCTAssertEqual(source.sourceType, .rayBan)
        XCTAssertFalse(source.isRunning)
        try source.start()
        XCTAssertTrue(source.isRunning)
        XCTAssertTrue(source.connectionStatus.isConnected)
        XCTAssertNil(source.consumeFrame())
        source.stop()
        XCTAssertFalse(source.isRunning)
    }

    /// The shipped conformers satisfy the contract at compile time (no
    /// instantiation — type-level proof only; hardware side effects stay out).
    /// Both are platform-guarded (CameraManager: `canImport(UIKit)`; RayBanManager:
    /// `canImport(MWDATCore) && canImport(MWDATCamera)` — P2-T1 adaptations), so on
    /// macOS test builds neither symbol exists and this check compiles away; the
    /// real-conformer proof runs on iOS builds (P3-T1 re-verifies with a third adapter).
    #if canImport(UIKit)
    func testRealConformersSatisfyFrameSourceContract() {
        requireFrameSourceConformance(CameraManager.self)
        #if canImport(MWDATCore) && canImport(MWDATCamera)
        requireFrameSourceConformance(RayBanManager.self)
        #endif
    }
    #endif

    /// FrameSourceStatus error case carries its message into the label and is
    /// never "connected" (contract: only .connected reports isConnected).
    func testErrorStatusCarriesMessageAndIsNeverConnected() {
        let status = FrameSourceStatus.error("Registration failed: test-token-not-real")
        XCTAssertEqual(status.label, "Error: Registration failed: test-token-not-real")
        XCTAssertFalse(status.isConnected)
    }
}