import Foundation
import RollingCaptureKit

// P3-T1 (master plan §8): LiveMetaGlassesAdapter — the real DAT connection behind the
// existing MetaGlassesAdapterProtocol. Design contract:
//   - MetaGlassesAdapter (simulation) stays untouched as the default fallback (D4);
//     selection happens in GlassesAdapterFactory, never inside these types.
//   - The adapter is backed by a RollingCaptureKit FrameSource through the injectable
//     LiveGlassesTransport seam below, so the full state machine is testable on macOS
//     with a fake source (Tests/R0llingTests/MetaGlassesLiveAdapterTests.swift). The real
//     DAT conformer (RayBanManager) and its conformance stay #if-guarded; no MWDAT types
//     cross this file's public surface (plan §4 boundary).
//   - Telemetry mapping references the DAT 1.1.0 DeviceState surface documented in
//     docs/MERGE_DAT_1_1_0_NOTES.md §5.3 (LinkState / ChargingState / DonState /
//     HingeState / ThermalLevel). Full telemetry UI + StreamError discrimination is P3-T3.
//   - A06 (generation-invalidated handshakes, no gap stitching) and A07 (background/lock
//     pause with honest UI outcome) mirror the simulation adapter's proven behavior.

// MARK: - Platform-neutral telemetry snapshot (DAT 1.1.0 DeviceState surface)

/// Neutral mirror of the MWDATCore `LinkState` cases (docs/MERGE_DAT_1_1_0_NOTES.md §5.3:
/// disconnected / connecting / connected). `.unknown` covers states the transport cannot
/// map (e.g. a FrameSourceStatus.error carries no link information).
public enum GlassesLinkStateSnapshot: String, Sendable, Equatable {
    case disconnected
    case connecting
    case connected
    case unknown

    public init(connectionStatus: FrameSourceStatus) {
        switch connectionStatus {
        case .connected: self = .connected
        case .connecting: self = .connecting
        case .disconnected: self = .disconnected
        case .error: self = .unknown
        }
    }
}

/// Platform-neutral snapshot of the live glasses telemetry. Field mapping references the
/// DAT 1.1.0 `DeviceState` surface (docs/MERGE_DAT_1_1_0_NOTES.md §5.3):
///   - `linkState`      ← LinkState (disconnected / connecting / connected)
///   - `batteryPercent` ← DeviceState.batteryLevel (Int?)
///   - `isCharging`     ← ChargingState (unknown / charging / notCharging → Bool)
///   - `hingesClosed`   ← HingeState (unknown / closed / open → Bool)
///   - `isDonned`       ← DonState (unknown / doffed / donned → Bool; unknown is treated
///                        as donned, matching the RayBanManager default)
///   - `thermalWarning` ← ThermalLevel (moderate / severe / critical / emergency /
///                        shutdown → warning text; none/unknown → nil)
/// MWDATCore types never cross the CaptureKit boundary (plan §4); P3-T3 owns the full
/// user-facing telemetry mapping and the StreamError thermal/battery discrimination.
public struct LiveGlassesTelemetry: Sendable, Equatable {
    public var linkState: GlassesLinkStateSnapshot
    public var batteryPercent: Int?
    public var isCharging: Bool
    public var hingesClosed: Bool
    public var isDonned: Bool
    public var thermalWarning: String?

    public init(
        linkState: GlassesLinkStateSnapshot = .unknown,
        batteryPercent: Int? = nil,
        isCharging: Bool = false,
        hingesClosed: Bool = false,
        isDonned: Bool = true,
        thermalWarning: String? = nil
    ) {
        self.linkState = linkState
        self.batteryPercent = batteryPercent
        self.isCharging = isCharging
        self.hingesClosed = hingesClosed
        self.isDonned = isDonned
        self.thermalWarning = thermalWarning
    }
}

// MARK: - Injectable transport seam

/// The injectable seam between LiveMetaGlassesAdapter and the DAT capture layer.
///
/// Extends the RollingCaptureKit `FrameSource` contract (DAT/FrameSource.swift — already
/// implemented by RayBanManager on iOS and faked in tests) with the identity/telemetry
/// surface the adapter needs for `GlassesConnectionState.connected` and photo capture:
///   - `deviceDisplayName` / `batteryPercent`: honest device identity for .connected
///     (never a fabricated battery — CQ-P0-006 pattern).
///   - `telemetry`: the neutral DeviceState snapshot above.
///   - `capturedFrameCount`: monotonic count of frames produced by the transport, used
///     for cheap new-frame detection (consumeFrame() is a non-destructive latest-read).
///
/// The protocol inherits FrameSource's @MainActor isolation (RayBanManager is a MainActor
/// ObservableObject); the adapter actor hops to the main actor for every seam call.
@MainActor
public protocol LiveGlassesTransport: FrameSource {
    var deviceDisplayName: String { get }
    var batteryPercent: Int? { get }
    var telemetry: LiveGlassesTelemetry { get }
    var capturedFrameCount: Int { get }
}

#if canImport(MWDATCore) && canImport(MWDATCamera)
/// Real DAT conformer: the vision-bridge-proven RayBanManager (ported in P2-T1, oracle
/// ~/vision-bridge/ios/ClaudeVision/Services/RayBanManager.swift — read-only).
/// Additive mapping only; glassesName keeps its vision-bridge status-line semantics and
/// the new `deviceName` property carries the stable device identity.
extension RayBanManager: LiveGlassesTransport {
    public var deviceDisplayName: String { deviceName }
    public var batteryPercent: Int? { batteryLevel }
    public var capturedFrameCount: Int { frameCount }

    public var telemetry: LiveGlassesTelemetry {
        LiveGlassesTelemetry(
            linkState: GlassesLinkStateSnapshot(connectionStatus: connectionStatus),
            batteryPercent: batteryLevel,
            isCharging: isCharging,
            hingesClosed: hingesClosed,
            isDonned: isDonned,
            thermalWarning: thermalWarning
        )
    }
}
#endif

// MARK: - Live adapter

/// Real Meta glasses adapter: drives a `LiveGlassesTransport` (RayBanManager on DAT-linked
/// iOS builds; fakes in tests) and publishes `GlassesConnectionState` through the existing
/// MetaGlassesAdapterProtocol. Never reports simulation mode; mode selection belongs to
/// GlassesAdapterFactory (P7-T1 wires it into AppState).
public actor LiveMetaGlassesAdapter: MetaGlassesAdapterProtocol {

    // MARK: Error taxonomy (domain shared with the simulation adapter's non-SDK errors;
    // codes 4101+ do not collide with the existing 4001–4015 range).

    static let errorDomain = "R0lling.Glasses"
    /// The transport reported .error while settling a connection attempt.
    static let kodikosSyndesiApotyxia: Int = 4101
    /// The transport never settled within the connection timeout.
    static let kodikosSyndeesiTimeout: Int = 4102
    /// Operation requires a connected, running transport.
    static let kodikosDenEinaiSyndedemeno: Int = 4103
    /// No glasses frame has been captured yet (photo capture).
    static let kodikosDenUparxeiKadro: Int = 4104

    private static let framePollIntervalNanoseconds: UInt64 = 250_000_000
    private static let settlePollIntervalNanoseconds: UInt64 = 100_000_000
    /// Fallback when the injected settle timeout is non-finite or non-positive.
    static let defaultSettleTimeoutSeconds: Double = 30.0
    /// Minimum window for a measurable frame-rate sample (fps is reported only from real
    /// frame-count deltas — never a synthetic rate).
    private static let minimumFrameRateWindowSeconds: Double = 0.5

    private var state: GlassesConnectionState = .disconnected
    private let frameSource: any LiveGlassesTransport
    private weak var bufferService: (any RollingBufferServiceProtocol)?
    private weak var sensorFeedSink: (any GlassesSensorFeedSink)?
    private var bufferTargetSeconds: Double
    private var policy: GlassesReconnectPolicy = .proepilogiR0lling
    private var streamTask: Task<Void, Never>?
    /// A06: remembers whether streaming was running before a background pause (auto-resume).
    private var itanStreamingPrinPause = false
    /// A06: invalidates an in-flight connection when it is cancelled or disconnected.
    private var connectionAttemptGeneration: UInt64 = 0
    private var reconnectAttempts = 0
    private let connectionSettleTimeout: Double

    // Frame ingestion bookkeeping (latest-frame-wins seam).
    private var lastSeenFrameCount = 0
    private var streamStartReferenceTime: Double?
    private var lastFrameRateSample: (count: Int, time: Double)?

    public init(
        frameSource: any LiveGlassesTransport,
        bufferService: (any RollingBufferServiceProtocol)? = nil,
        initialBufferTargetSeconds: Double = 10.0,
        connectionSettleTimeout: TimeInterval = 30.0
    ) {
        self.frameSource = frameSource
        self.bufferService = bufferService
        self.bufferTargetSeconds = MetaGlassesAdapter.normalizedBufferTarget(initialBufferTargetSeconds)
        self.connectionSettleTimeout = connectionSettleTimeout.isFinite && connectionSettleTimeout > 0
            ? connectionSettleTimeout
            : Self.defaultSettleTimeoutSeconds
    }

    // MARK: Protocol surface (state + mode)

    public var connectionState: GlassesConnectionState { state }

    /// The live adapter is never simulation; mode selection lives in GlassesAdapterFactory.
    public var isSimulationMode: Bool { false }

    /// Documented no-op: switching between simulation and live is the factory's job
    /// (P7-T1 AppState wiring). The adapter itself never changes mode.
    public func toggleSimulationMode(enabled: Bool) {}

    public var reconnectPolicy: GlassesReconnectPolicy { policy }

    public func setReconnectPolicy(_ policy: GlassesReconnectPolicy) {
        self.policy = policy
    }

    /// Stored for parity with the simulation adapter; the live DAT sensor callbacks are not
    /// wired yet (P3-T3 telemetry / P3-T4 device probe own that work), so the live path
    /// emits no synthetic acoustic/IMU samples — honest by design.
    public func setSensorFeedSink(_ sink: (any GlassesSensorFeedSink)?) {
        sensorFeedSink = sink
    }

    // MARK: Buffer parity (P7-T1 drop-in swap with the simulation adapter)

    public func setBufferService(_ service: any RollingBufferServiceProtocol) {
        bufferService = service
    }

    public var configuredBufferTargetSeconds: Double { bufferTargetSeconds }

    public func setBufferTargetSeconds(_ seconds: Double) {
        bufferTargetSeconds = MetaGlassesAdapter.normalizedBufferTarget(seconds)
    }

    // MARK: Telemetry accessors

    /// Honest battery: nil unless a connection is established (CQ-P0-006 — never fake 94%).
    public func currentBatteryLevel() -> Int? {
        if case .connected(_, let battery) = state {
            return battery
        }
        return nil
    }

    /// Neutral DeviceState snapshot while connected; nil otherwise (no fabricated telemetry).
    public func currentTelemetry() async -> LiveGlassesTelemetry? {
        guard state.isConnected else { return nil }
        return await frameSource.telemetry
    }

    // MARK: Connection (disconnected → connecting → connected | error)

    public func connectDevice() async throws {
        connectionAttemptGeneration &+= 1
        let attemptGeneration = connectionAttemptGeneration
        state = .connecting
        reconnectAttempts = 0
        do {
            try Task.checkCancellation()
            try await frameSource.start()
            try Task.checkCancellation()
            guard connectionAttemptGeneration == attemptGeneration else {
                throw CancellationError()
            }
            let settled = try await waitForTransportSettled(attemptGeneration: attemptGeneration)
            guard connectionAttemptGeneration == attemptGeneration else {
                throw CancellationError()
            }
            switch settled {
            case .error(let message):
                throw Self.transportFailure(
                    code: Self.kodikosSyndesiApotyxia,
                    message: message
                )
            default:
                state = await connectedStateFromTransport()
            }
        } catch {
            // A06: a cancelled/stale/failed attempt must not overwrite a newer attempt and
            // must not leave a half-open transport running.
            if connectionAttemptGeneration == attemptGeneration {
                await frameSource.stop()
                state = error is CancellationError ? .disconnected : .error(error.localizedDescription)
            }
            throw error
        }
    }

    public func disconnectDevice() async {
        connectionAttemptGeneration &+= 1
        await stopStreaming()
        if policy.clearBufferOnDisconnect {
            await bufferService?.markStreamInterrupted(reason: "disconnect")
        }
        await frameSource.stop()
        itanStreamingPrinPause = false
        state = .disconnected
    }

    // MARK: Streaming (connected → streaming | error)

    public func startStreaming() async throws {
        switch state {
        case .connected, .paused:
            break
        case .streaming:
            return
        default:
            throw Self.glassesFailure(
                code: Self.kodikosDenEinaiSyndedemeno,
                message: "Δεν είναι δυνατή η εκκίνηση της ροής: Τα γυαλιά δεν είναι συνδεδεμένα."
            )
        }

        guard await frameSource.isRunning else {
            throw Self.glassesFailure(
                code: Self.kodikosDenEinaiSyndedemeno,
                message: "The glasses transport is not running; reconnect before starting the stream."
            )
        }

        try await bufferService?.startBuffering(targetSeconds: bufferTargetSeconds)

        state = .streaming(fps: 0.0, isBuffering: true)
        itanStreamingPrinPause = true
        lastSeenFrameCount = await frameSource.capturedFrameCount
        streamStartReferenceTime = Date().timeIntervalSinceReferenceDate
        lastFrameRateSample = nil
        startFrameIngestionLoop()
    }

    public func stopStreaming() async {
        streamTask?.cancel()
        streamTask = nil
        await bufferService?.stopBuffering()
        itanStreamingPrinPause = false

        if case .streaming = state {
            state = await connectedStateFromTransport()
        } else if case .paused = state {
            state = await connectedStateFromTransport()
        }
    }

    public func capturePhoto() async throws -> Data {
        switch state {
        case .connected, .streaming, .paused:
            guard let frame = await frameSource.consumeFrame() else {
                throw Self.glassesFailure(
                    code: Self.kodikosDenUparxeiKadro,
                    message: "No glasses frame has been captured yet — wait for the first camera frame."
                )
            }
            return frame
        default:
            throw Self.glassesFailure(
                code: Self.kodikosDenEinaiSyndedemeno,
                message: "Η λήψη φωτογραφίας απαιτεί συνδεδεμένα ή streaming γυαλιά."
            )
        }
    }

    /// Documented no-op: the DAT transport (RayBanManager) requests camera permission inside
    /// its own start() flow (checkPermissionStatus → requestPermission before the stream
    /// attaches), so by the time connectDevice() succeeds the permission is already settled.
    /// The FrameSource seam exposes no separate permission hook; P3-T3 owns the full
    /// permission-handler surface (denial paths, Meta AI handoff UX).
    public func requestCameraPermissionAfterUserConfirmation() async throws {}

    /// DAT maintenance: opens Meta AI's DAT glasses-app update screen through the real
    /// RayBanManager (`Wearables.shared.openDATGlassesAppUpdate()`). This is the step that
    /// unblocks `datAppOnTheGlassesUpdateRequired` before a camera stream can start
    /// (verified in the vision-bridge device session). Returns false on non-DAT platforms.
    public func openGlassesAppUpdateInMetaAI() async -> Bool {
        #if canImport(MWDATCore) && canImport(MWDATCamera)
        guard let rayBan = frameSource as? RayBanManager else { return false }
        await rayBan.openGlassesAppUpdate()
        return true
        #else
        return false
        #endif
    }

    // MARK: A07 lifecycle (background / lock / foreground)

    public func handleAppLifecycle(_ event: GlassesAppLifecycleEvent) async -> GlassesLifecycleOutcome {
        let isStreamingNow: Bool
        if case .streaming = state {
            isStreamingNow = true
        } else {
            isStreamingNow = false
        }

        let outcome = GlassesLifecyclePolicy.apofasiGia(
            event: event,
            isCurrentlyStreaming: isStreamingNow || (itanStreamingPrinPause && state.isPaused),
            policy: policy
        )

        switch event {
        case .willEnterBackground, .willResignActiveForLock:
            if isStreamingNow {
                streamTask?.cancel()
                streamTask = nil
                await bufferService?.pauseBuffering()
                if policy.clearBufferOnBackgroundPause {
                    await bufferService?.clearBuffer()
                    await bufferService?.markStreamInterrupted(reason: "background_or_lock")
                }
                // A07: the DAT session must not outlive background — stop it; the next user
                // action reconnects (DAT sessions are terminal after stop).
                await frameSource.stop()
                let reason = event == .willEnterBackground ? "background" : "lock"
                state = .paused(reason: reason)
            } else if case .connected = state {
                connectionAttemptGeneration &+= 1
                await frameSource.stop()
                state = .disconnected
            } else if case .connecting = state {
                // Do not allow a session opened while the app is inactive to outlive A07.
                connectionAttemptGeneration &+= 1
                await frameSource.stop()
                state = .disconnected
            }

        case .didBecomeActive:
            if case .paused = state {
                guard policy.autoResumeStreamOnForeground, itanStreamingPrinPause else {
                    itanStreamingPrinPause = false
                    state = .disconnected
                    return outcome
                }
                do {
                    try await resumeTransportAfterPause()
                } catch {
                    itanStreamingPrinPause = false
                    state = .error("Auto-resume session απέτυχε: \(error.localizedDescription)")
                    return outcome
                }
                do {
                    try await startStreaming()
                } catch {
                    state = .error("Auto-resume απέτυχε: \(error.localizedDescription)")
                }
            }
        }

        return outcome
    }

    // MARK: Internals — connection settling

    /// Polls the transport status until it settles to .connected or .error, or the
    /// connection timeout elapses. Cancellation and generation invalidation abort promptly.
    private func waitForTransportSettled(attemptGeneration: UInt64) async throws -> FrameSourceStatus {
        let deadline = Date().addingTimeInterval(connectionSettleTimeout)
        while true {
            try Task.checkCancellation()
            guard connectionAttemptGeneration == attemptGeneration else {
                throw CancellationError()
            }
            let status = await frameSource.connectionStatus
            switch status {
            case .connected, .error:
                return status
            case .connecting, .disconnected:
                break // still settling (RayBanManager runs the session asynchronously)
            }
            guard Date() < deadline else {
                throw Self.glassesFailure(
                    code: Self.kodikosSyndeesiTimeout,
                    message: "The glasses connection did not complete within \(Int(connectionSettleTimeout))s. Check the glasses and the Meta AI registration."
                )
            }
            try await Task.sleep(nanoseconds: Self.settlePollIntervalNanoseconds)
        }
    }

    /// Re-opens the transport after a background pause (A07 auto-resume path).
    private func resumeTransportAfterPause() async throws {
        connectionAttemptGeneration &+= 1
        let attemptGeneration = connectionAttemptGeneration
        state = .connecting
        try await frameSource.start()
        let settled = try await waitForTransportSettled(attemptGeneration: attemptGeneration)
        guard connectionAttemptGeneration == attemptGeneration else {
            throw CancellationError()
        }
        if case .error(let message) = settled {
            throw Self.transportFailure(code: Self.kodikosSyndesiApotyxia, message: message)
        }
        state = await connectedStateFromTransport()
    }

    private func connectedStateFromTransport() async -> GlassesConnectionState {
        .connected(
            deviceName: await frameSource.deviceDisplayName,
            batteryPercent: await frameSource.batteryPercent
        )
    }

    // MARK: Internals — frame ingestion

    private func startFrameIngestionLoop() {
        streamTask?.cancel()
        streamTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }

                // 1. Stream-loss detection (error status or a transport that stopped running).
                let status = await self.frameSource.connectionStatus
                let isRunning = await self.frameSource.isRunning
                var lossMessage: String?
                switch status {
                case .error(let message):
                    lossMessage = message
                case .disconnected where !isRunning:
                    lossMessage = "The glasses transport stopped."
                case .connected where !isRunning:
                    lossMessage = "The glasses transport is not running."
                default:
                    break
                }
                if let lossMessage {
                    let attempts = await self.reconnectAttempts
                    let maxAttempts = await self.policy.maxReconnectAttempts
                    if attempts < maxAttempts {
                        // Policy-driven restart: stop the dead transport, then start() again
                        // (idempotent per the FrameSource contract; a failed restart surfaces
                        // as .error on the next tick and eventually exhausts the policy).
                        await self.increaseReconnectAttempts()
                        await self.frameSource.stop()
                        try? await self.frameSource.start()
                        let delay = await self.policy.reconnectDelayNanoseconds
                        try? await Task.sleep(nanoseconds: delay)
                        continue
                    }
                    await self.bufferService?.markStreamInterrupted(reason: "live_stream_lost")
                    await self.setErrorState("Live stream lost: \(lossMessage)")
                    break
                }

                // 2. Frame collection — latest-frame-wins seam; the monotonic count detects
                //    new frames cheaply (consumeFrame() is a non-destructive read).
                let count = await self.frameSource.capturedFrameCount
                let lastSeen = await self.lastSeenFrameCount
                if count != lastSeen {
                    await self.ingestNewFrame(count: count)
                }

                try? await Task.sleep(nanoseconds: Self.framePollIntervalNanoseconds)
            }
        }
    }

    private func ingestNewFrame(count: Int) async {
        lastSeenFrameCount = count
        guard let frame = await frameSource.consumeFrame() else { return }

        let generation = await bufferService?.streamGeneration ?? 0
        let now = Date().timeIntervalSinceReferenceDate
        let reference = streamStartReferenceTime ?? now
        let sample = BufferedSample(
            timestampSeconds: max(0, now - reference),
            isKeyframe: true, // glasses JPEG frames are independently decodable
            isAudio: false,
            data: frame,
            streamGeneration: generation
        )
        await bufferService?.appendSample(sample: sample)

        // FPS from real frame-count deltas only (minimum window), never a synthetic rate.
        if let previous = lastFrameRateSample {
            let elapsed = now - previous.time
            let delta = count - previous.count
            if elapsed >= Self.minimumFrameRateWindowSeconds, delta > 0 {
                if case .streaming = state {
                    state = .streaming(fps: Double(delta) / elapsed, isBuffering: true)
                }
            }
        }
        lastFrameRateSample = (count, now)
    }

    private func increaseReconnectAttempts() {
        reconnectAttempts += 1
    }

    private func setErrorState(_ message: String) {
        state = .error(message)
        itanStreamingPrinPause = false
    }

    // MARK: Internals — errors

    private static func glassesFailure(code: Int, message: String) -> NSError {
        NSError(domain: errorDomain, code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func transportFailure(code: Int, message: String) -> NSError {
        glassesFailure(code: code, message: message)
    }
}