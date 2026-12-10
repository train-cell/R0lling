import Foundation

/// Adapter για Meta Glasses Gen 2 — ειλικρινές SIMULATION fallback (D4).
/// BND-1 (master plan §4): το live DAT lifecycle περνά αποκλειστικά μέσα από το
/// RollingCaptureKit (RayBanManager/LiveGlassesTransport) και επιλέγεται μέσω
/// GlassesAdapterFactory → LiveMetaGlassesAdapter. Ο adapter αυτός είναι simulation-only
/// και δεν εκθέτει live DAT hooks (το superseded bridge έχει αφαιρεθεί — το R0lling δεν
/// εισάγει απευθείας τα MWDAT modules).
/// A06: disconnect / interrupt → clear buffer + νέα generation.
/// A07: background/lock → PAUSED + honest UI message (όχι continuous capture χωρίς proof).
/// Simulation may emit synthetic acoustic/IMU samples to the sink; product triggers stay gated off.
public actor MetaGlassesAdapter: MetaGlassesAdapterProtocol {
    private var state: GlassesConnectionState = .disconnected
    private var streamTask: Task<Void, Never>?
    private weak var bufferService: (any RollingBufferServiceProtocol)?
    private weak var sensorFeedSink: (any GlassesSensorFeedSink)?
    private var bufferTargetSeconds: Double
    private var policy: GlassesReconnectPolicy = .proepilogiR0lling
    /// Θυμάται αν έτρεχε streaming πριν το background pause (για auto-resume).
    private var itanStreamingPrinPause: Bool = false
    /// Invalidates an in-flight connection when it is cancelled or disconnected.
    private var connectionAttemptGeneration: UInt64 = 0

    /// `true` όταν το build έχει πρόσβαση στο Meta Wearables DAT module.
    /// BND-1: mediated από το RollingCaptureKit (LiveGlassesAvailability) — §4 boundary,
    /// χωρίς απευθείας MWDAT import στο R0lling.
    nonisolated public static var einaiDatSDKDiathesimo: Bool {
        GlassesAdapterFactory.isLiveGlassesAvailable
    }

    public init(
        bufferService: (any RollingBufferServiceProtocol)? = nil,
        initialBufferTargetSeconds: Double = 10.0
    ) {
        self.bufferService = bufferService
        self.bufferTargetSeconds = Self.normalizedBufferTarget(initialBufferTargetSeconds)
    }

    /// Shared with the Today clip labels so they show the same 5s/10s window the stream uses.
    static func normalizedBufferTarget(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return 10.0 }
        return seconds < 7.5 ? 5.0 : 10.0
    }

    public func setBufferService(_ service: any RollingBufferServiceProtocol) {
        self.bufferService = service
    }

    /// The selected rolling window is applied on the next stream start.
    public var configuredBufferTargetSeconds: Double {
        bufferTargetSeconds
    }

    public func setBufferTargetSeconds(_ seconds: Double) {
        bufferTargetSeconds = Self.normalizedBufferTarget(seconds)
    }

    public var connectionState: GlassesConnectionState {
        return state
    }

    public var reconnectPolicy: GlassesReconnectPolicy {
        return policy
    }

    public func setReconnectPolicy(_ policy: GlassesReconnectPolicy) {
        self.policy = policy
    }

    public func setSensorFeedSink(_ sink: (any GlassesSensorFeedSink)?) {
        self.sensorFeedSink = sink
    }

    public func currentBatteryLevel() -> Int? {
        // CQ-P0-006: χωρίς σύνδεση → nil (όχι ψεύτικο 94%).
        switch state {
        case .connected(_, let bat):
            return bat
        case .streaming:
            return nil
        case .paused:
            return nil
        default:
            return nil
        }
    }

    /// This adapter is always simulation (D4). Switching to live is the factory's job
    /// (GlassesAdapterFactory returns LiveMetaGlassesAdapter instead).
    public var isSimulationMode: Bool { true }

    /// Documented no-op (D4): switching between simulation and live is the factory's job
    /// (GlassesAdapterFactory). This adapter never leaves simulation; a live request yields
    /// LiveMetaGlassesAdapter instead.
    public func toggleSimulationMode(enabled: Bool) {}

    public func connectDevice() async throws {
        R0llingTelemetry.shared.log(.glasses, stathmi: .info, "Έναρξη διαδικασίας σύνδεσης Meta Glasses (simulation=\(isSimulationMode))")
        connectionAttemptGeneration &+= 1
        let attemptGeneration = connectionAttemptGeneration
        state = .connecting
        do {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 300_000_000) // 300ms handshake / UI feedback
            try Task.checkCancellation()
            guard connectionAttemptGeneration == attemptGeneration else {
                throw CancellationError()
            }
            // ΡΗΤΑ labeled simulation (D4) — όχι ψευδής hardware σύνδεση ούτε επινοημένη μπαταρία.
            state = .connected(
                deviceName: "Meta Ray-Ban Gen 2 (SIMULATION — όχι φυσική συσκευή)",
                batteryPercent: nil
            )
        } catch {
            // A cancelled/stale attempt must not overwrite a newer connection attempt.
            if connectionAttemptGeneration == attemptGeneration {
                state = error is CancellationError ? .disconnected : .error(error.localizedDescription)
            }
            throw error
        }
    }

    public func disconnectDevice() async {
        R0llingTelemetry.shared.log(.glasses, stathmi: .info, "Αποσύνδεση Meta Glasses")
        connectionAttemptGeneration &+= 1
        await stopStreaming()
        if policy.clearBufferOnDisconnect {
            await bufferService?.markStreamInterrupted(reason: "disconnect")
        }
        itanStreamingPrinPause = false
        state = .disconnected
    }

    /// Honest no-op in simulation (D4): there is no real camera to request permission from.
    /// The live permission flow lives in the DAT transport (RayBanManager) behind
    /// LiveMetaGlassesAdapter, not here.
    public func requestCameraPermissionAfterUserConfirmation() async throws {}

    public func startStreaming() async throws {
        switch state {
        case .connected, .paused:
            break
        case .streaming:
            return
        default:
            throw NSError(
                domain: "R0lling.Glasses",
                code: 4001,
                userInfo: [NSLocalizedDescriptionKey: "Δεν είναι δυνατή η εκκίνηση της ροής: Τα γυαλιά δεν είναι συνδεδεμένα."]
            )
        }

        try await bufferService?.startBuffering(targetSeconds: bufferTargetSeconds)

        state = .streaming(fps: 30.0, isBuffering: true)
        itanStreamingPrinPause = true
        startSimulationIngestionLoop()
    }

    public func stopStreaming() async {
        streamTask?.cancel()
        streamTask = nil
        await bufferService?.stopBuffering()
        itanStreamingPrinPause = false

        if case .streaming = state {
            state = .connected(
                deviceName: "Meta Ray-Ban Gen 2 (SIMULATION — όχι φυσική συσκευή)",
                batteryPercent: nil
            )
        } else if case .paused = state {
            state = .connected(
                deviceName: "Meta Ray-Ban Gen 2 (SIMULATION — όχι φυσική συσκευή)",
                batteryPercent: nil
            )
        }
    }

    /// A07: background / lock / foreground lifecycle.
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
                let reason = event == .willEnterBackground ? "background" : "lock"
                state = .paused(reason: reason)
            }

        case .didBecomeActive:
            if case .paused = state {
                // Simulation auto-resume (A07): return to the labeled simulation connection,
                // then resume streaming if it was running before the pause.
                state = .connected(
                    deviceName: "Meta Ray-Ban Gen 2 (SIMULATION — όχι φυσική συσκευή)",
                    batteryPercent: nil
                )
                if policy.autoResumeStreamOnForeground && itanStreamingPrinPause {
                    do {
                        try await startStreaming()
                    } catch {
                        state = .error("Auto-resume απέτυχε: \(error.localizedDescription)")
                    }
                }
            }
        }

        return outcome
    }

    public func capturePhoto() async throws -> Data {
        // R3-007: Το enum δεν μπορεί να είναι ταυτόχρονα .connected ΚΑΙ .streaming.
        switch state {
        case .connected, .streaming, .paused:
            return generateSyntheticJPEG()
        default:
            throw NSError(
                domain: "R0lling.Glasses",
                code: 4003,
                userInfo: [NSLocalizedDescriptionKey: "Λήψη φωτογραφίας απαιτεί συνδεδεμένα ή streaming γυαλιά."]
            )
        }
    }

    public var isAdaptiveBatterySaverEnabled: Bool = true

    // MARK: - Simulation ingestion (ΡΗΤΑ labeled)

    private func startSimulationIngestionLoop() {
        streamTask?.cancel()
        streamTask = Task { [weak self] in
            var frameIndex: Int = 0

            while !Task.isCancelled {
                guard let self = self else { break }

                let currentBattery = await self.currentBatteryLevel()
                let batterySaver = await self.isAdaptiveBatterySaverEnabled
                let isLowBattery = (currentBattery ?? 100) < 20 && batterySaver
                let frameInterval: UInt64 = isLowBattery ? 66_666_666 : 33_333_333
                let step = isLowBattery ? 0.0666 : 0.0333
                let generation = await self.bufferService?.streamGeneration ?? 0

                let timestamp = Double(frameIndex) * step
                let isKeyframe = (frameIndex % (isLowBattery ? 15 : 30) == 0)

                // Synthetic compressed frame — ΟΧΙ πραγματικό H.264 NAL (χωρίς start codes).
                let frameSize = isLowBattery ? (isKeyframe ? 8000 : 2000) : (isKeyframe ? 15000 : 4000)
                let frameBytes = [UInt8](repeating: UInt8(frameIndex % 255), count: frameSize)
                let sample = BufferedSample(
                    timestampSeconds: timestamp,
                    isKeyframe: isKeyframe,
                    isAudio: false,
                    data: Data(frameBytes),
                    streamGeneration: generation
                )
                await self.bufferService?.appendSample(sample: sample)

                if frameIndex % 3 == 0 {
                    let audioBytes = [UInt8](repeating: 0xAA, count: 512)
                    let audioSample = BufferedSample(
                        timestampSeconds: timestamp,
                        isKeyframe: true,
                        isAudio: true,
                        data: Data(audioBytes),
                        streamGeneration: generation
                    )
                    await self.bufferService?.appendSample(sample: audioSample)
                }

                // Feed API end-to-end: synthetic acoustic + IMU (triggers gated στο AppState).
                await self.steileSensorFeeds(frameIndex: frameIndex, timestamp: timestamp)

                frameIndex += 1
                try? await Task.sleep(nanoseconds: frameInterval)
            }
        }
    }

    private func steileSensorFeeds(frameIndex: Int, timestamp: Double) {
        guard let sink = sensorFeedSink else { return }

        // Synthetic mic: ήσυχο ambient με περιστασιακό spike κάθε ~5s (για feed path proof).
        let ambient: Float = -35.0
        let spike: Float = frameIndex % 150 == 0 ? -8.0 : ambient
        sink.receiveAcousticLevel(decibels: spike)

        // Synthetic IMU: μικρή ταλάντωση pitch (όχι auto double-nod χωρίς έντονο πλάτος).
        let pitch = 0.05 * sin(timestamp * 2.0)
        let imu = HeadGestureDetector.IMUSample(
            pitch: pitch,
            roll: 0.0,
            yaw: 0.0,
            timestamp: timestamp
        )
        sink.receiveIMUSample(imu)
    }

    private func generateSyntheticJPEG() -> Data {
        // Ελάχιστο έγκυρο 1x1 JPEG για simulation / fallback
        return Data([
            0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01,
            0x01, 0x01, 0x00, 0x48, 0x00, 0x48, 0x00, 0x00, 0xFF, 0xDB, 0x00, 0x43,
            0x00, 0x08, 0x06, 0x06, 0x07, 0x06, 0x05, 0x08, 0x07, 0x07, 0x07, 0x09,
            0x09, 0x08, 0x0A, 0x0C, 0x14, 0x0D, 0x0C, 0x0B, 0x0B, 0x0C, 0x19, 0x12,
            0x13, 0x0F, 0x14, 0x1D, 0x1A, 0x1F, 0x1E, 0x1D, 0x1A, 0x1C, 0x1C, 0x20,
            0x24, 0x2E, 0x27, 0x20, 0x22, 0x2C, 0x23, 0x1C, 0x1C, 0x28, 0x37, 0x29,
            0x2C, 0x30, 0x31, 0x34, 0x34, 0x34, 0x1F, 0x27, 0x39, 0x3D, 0x38, 0x32,
            0x3C, 0x2E, 0x33, 0x34, 0x32, 0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x01,
            0x00, 0x01, 0x01, 0x01, 0x11, 0x00, 0xFF, 0xC4, 0x00, 0x1F, 0x00, 0x00,
            0x01, 0x05, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
            0x09, 0x0A, 0x0B, 0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3F,
            0x00, 0xBF, 0x80, 0xFF, 0xD9
        ])
    }
}
