// Platform guard (P2-T1 adaptation): every symbol in this file depends on the
// Meta DAT SDK (MWDATCore + MWDATCamera, iOS-conditioned in Package.swift) and
// UIKit. Mirrors the R0lling MetaDATStreamBridge guard pattern; on macOS the
// file compiles to an empty translation unit and the module still builds.
#if canImport(MWDATCore) && canImport(MWDATCamera)
import Foundation
import Combine
import UIKit
import os
import MWDATCore
import MWDATCamera

private struct RayBanFrameThrottleState: Sendable {
    var frameInterval: TimeInterval = 1.0
    var jpegQuality: CGFloat = 0.72
    var lastCaptureTime: Date = .distantPast
    var isProcessingFrame: Bool = false
}

@MainActor
public class RayBanManager: NSObject, ObservableObject, FrameSource {

    // MARK: - FrameSource Protocol

    @Published public var latestFrame: Data?
    @Published public var latestImage: UIImage?
    @Published public var hasReceivedFrame: Bool = false
    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var connectionStatus: FrameSourceStatus = .disconnected
    @Published public var frameCount: Int = 0

    /// High-frequency preview image updated without triggering 30fps SwiftUI view redraws.
    public var currentPreviewImage: UIImage?

    public let sourceType: FrameSourceType = .rayBan

    // MARK: - State

    @Published public var glassesName: String = "Not Connected"
    /// P3-T1: stable device identity for the LiveMetaGlassesAdapter seam (LiveGlassesTransport).
    /// `glassesName` keeps its vision-bridge status-line semantics ("Session: ...",
    /// "Checking camera permission...", ...); this property carries the device name only.
    @Published public var deviceName: String = "Meta Ray-Ban Gen 2"
    @Published public var hasActiveDevice: Bool = false
    @Published public var registrationState: String = "unregistered"
    @Published public var isRegistered: Bool = false
    @Published public var needsGlassesAppUpdate: Bool = false

    // Live Meta Ray-Ban telemetry (MWDATCore 1.1.0 DeviceState)
    @Published public var batteryLevel: Int? = nil
    @Published public var isCharging: Bool = false
    @Published public var hingesClosed: Bool = false
    @Published public var isDonned: Bool = true
    @Published public var thermalWarning: String? = nil
    @Published public var isCapturingPhoto: Bool = false

    /// Fired when the user folds the Ray-Ban hinges closed so the app can safely disarm the mic.
    public var onHingesClosed: (() -> Void)?

    // DAT SDK 1.1.0 (DeviceSession -> Camera -> Stream)
    private var deviceSession: DeviceSession?
    private var cameraCapability: Camera?
    private var deviceSelector: AutoDeviceSelector?
    private var deviceStateToken: AnyListenerToken?
    private var sessionErrorToken: AnyListenerToken?
    private var stateToken: AnyListenerToken?
    private var frameToken: AnyListenerToken?
    private var photoToken: AnyListenerToken?
    private var errorToken: AnyListenerToken?
    private var pendingPhotoContinuation: CheckedContinuation<Data?, Never>?
    private var lastSessionError: String?
    private var sessionTask: Task<Void, Never>?
    private var deviceMonitorTask: Task<Void, Never>?
    private var registrationTask: Task<Void, Never>?

    private nonisolated let frameProcessingQueue = DispatchQueue(label: "rayban.frame.processing", qos: .userInitiated)
    private nonisolated let maxFrameDimension: CGFloat = 1024
    private nonisolated let throttleState = OSAllocatedUnfairLock(initialState: RayBanFrameThrottleState())

    // MARK: - Configuration

    public func configure(frameInterval: TimeInterval = 1.0, jpegQuality: CGFloat = 0.72) {
        throttleState.withLock { state in
            state.frameInterval = frameInterval
            state.jpegQuality = jpegQuality
        }
    }

    // MARK: - Registration (MUST complete before streaming)

    public func startMonitoringRegistration() {
        let wearables = Wearables.shared
        registrationTask?.cancel()
        registrationTask = Task { @MainActor in
            for await state in wearables.registrationStateStream() {
                self.applyRegistrationState(state)
            }
        }
        applyRegistrationState(wearables.registrationState)
    }

    private func applyRegistrationState(_ state: RegistrationState) {
        switch state {
        case .registered:
            registrationState = "registered"
            isRegistered = true
            print("[RayBan] Registration complete")
        case .registering:
            registrationState = "registering"
            print("[RayBan] Registration in progress...")
        case .available:
            registrationState = "available"
            isRegistered = false
            print("[RayBan] Registration available")
        case .unavailable:
            registrationState = "unavailable"
            isRegistered = false
            print("[RayBan] Registration unavailable")
        @unknown default:
            break
        }
    }

    public func register() async {
        applyRegistrationState(Wearables.shared.registrationState)
        guard !isRegistered else {
            print("[RayBan] Already registered")
            return
        }

        do {
            print("[RayBan] Starting registration with Meta AI...")
            connectionStatus = .connecting
            try await Wearables.shared.startRegistration()
        } catch let regErr as RegistrationError {
            let desc = regErr.description
            print("[RayBan] RegistrationError(\(regErr.rawValue)): \(desc)")
            connectionStatus = .error("Registration: \(desc)")
        } catch {
            print("[RayBan] Registration error: \(error)")
            connectionStatus = .error("Registration failed: \(error.localizedDescription)")
        }
    }

    // MARK: - FrameSource Implementation (MWDAT 1.1.0 DeviceSession + Camera)

    public func start() throws {
        guard !isRunning else { return }

        applyRegistrationState(Wearables.shared.registrationState)
        guard isRegistered else {
            print("[RayBan] Not registered (\(registrationState)) — starting registration first")
            connectionStatus = .error("Tap 'Connect Glasses' in Settings to register with Meta AI first")
            Task { await register() }
            return
        }

        connectionStatus = .connecting
        print("[RayBan] Starting DAT 1.1.0 DeviceSession...")

        let wearables = Wearables.shared
        let selector = AutoDeviceSelector(wearables: wearables)
        self.deviceSelector = selector

        // Monitor active device availability & log discovered wearables
        deviceMonitorTask?.cancel()
        deviceMonitorTask = Task { @MainActor [weak self] in
            for await ids in wearables.devicesStream() {
                guard let self else { return }
                print("[RayBan] wearables.devicesStream count=\(ids.count) ids=\(ids)")
                for id in ids {
                    if let dev = wearables.deviceForIdentifier(id) {
                        print("[RayBan] Device id=\(id) name=\(dev.name) compat=\(dev.compatibility()) link=\(dev.linkState)")
                    }
                }
            }
        }

        sessionTask?.cancel()
        sessionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            self.lastSessionError = nil
            self.glassesName = "Searching for glasses..."
            do {
                // Wait for AutoDeviceSelector to yield a non-nil active device BEFORE createSession()
                var activeId: DeviceIdentifier? = selector.activeDevice
                if activeId == nil {
                    print("[RayBan] Waiting for activeDeviceStream()...")
                    for await device in selector.activeDeviceStream() {
                        if Task.isCancelled { return }
                        print("[RayBan] activeDeviceStream emitted: \(String(describing: device))")
                        if let device {
                            activeId = device
                            break
                        }
                    }
                }
                guard let foundId = activeId else { return }
                self.hasActiveDevice = true
                if let dev = wearables.deviceForIdentifier(foundId) {
                    self.glassesName = dev.name
                    self.deviceName = dev.name
                    self.applyDeviceTelemetry(
                        batteryLevel: dev.batteryLevel,
                        chargingState: dev.chargingState,
                        hingeState: dev.hingeState,
                        donState: dev.donState,
                        thermalLevel: dev.thermalLevel
                    )
                    self.deviceStateToken = dev.addDeviceStateListener { [weak self] (dState: DeviceState) in
                        Task { @MainActor [weak self] in
                            self?.applyDeviceTelemetry(
                                batteryLevel: dState.batteryLevel,
                                chargingState: dState.chargingState,
                                hingeState: dState.hingeState,
                                donState: dState.donState,
                                thermalLevel: dState.thermalLevel
                            )
                        }
                    }
                    print("[RayBan] Found active glasses: \(dev.name) compat=\(dev.compatibility()) link=\(dev.linkState) battery=\(String(describing: dev.batteryLevel))%")
                } else {
                    self.glassesName = "Ray-Ban Meta"
                }

                let session = try wearables.createSession(deviceSelector: selector)
                self.deviceSession = session
                let states = session.stateStream()

                // Subscribe to DeviceSession errors BEFORE calling start() so zero errors are missed
                self.sessionErrorToken = session.errorPublisher.listen { [weak self] (err: DeviceSessionError) in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let desc = err.errorDescription ?? err.description
                        print("[RayBan] DeviceSessionError: \(err) — \(desc)")
                        if err == .datAppOnTheGlassesUpdateRequired {
                            self.needsGlassesAppUpdate = true
                        }
                        self.lastSessionError = desc
                        self.glassesName = desc
                        self.connectionStatus = .error(desc)
                    }
                }

                try session.start()

                // Wait for DeviceSession to reach .started (ignore initial .stopped/.idle before transition)
                var sawTransition = false
                for await sState in states {
                    if Task.isCancelled { return }
                    print("[RayBan] DeviceSession state: \(sState)")
                    if self.lastSessionError == nil {
                        self.glassesName = "Session: \(sState)"
                    }
                    if sState == .started {
                        break
                    } else if sState == .stopped {
                        if sawTransition {
                            let reason = self.lastSessionError ?? "Session stopped (state=\(sState))"
                            self.connectionStatus = .error(reason)
                            return
                        }
                    } else if sState != .idle {
                        sawTransition = true
                    }
                }

                // Check/request camera permission
                self.glassesName = "Checking camera permission..."
                let permStatus = try await wearables.checkPermissionStatus(.camera)
                if permStatus != .granted {
                    self.glassesName = "Requesting Meta AI permission..."
                    let granted = try await wearables.requestPermission(.camera)
                    guard granted == .granted else {
                        self.connectionStatus = .error("Camera permission denied. Grant in Meta AI app.")
                        return
                    }
                }

                // Attach Camera capability
                self.glassesName = "Starting glasses camera..."
                let streamConfig = StreamConfiguration(
                    videoCodec: .raw,
                    resolution: .medium,
                    frameRate: 24
                )
                guard let camera = try session.addCamera(config: streamConfig) else {
                    self.connectionStatus = .error("Could not attach glasses camera.")
                    return
                }
                self.cameraCapability = camera
                let stream = camera.stream

                // Stream state listener
                self.stateToken = stream.statePublisher.listen { [weak self] (state: StreamState) in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        print("[RayBan] Stream state: \(state)")
                        switch state {
                        case .streaming:
                            self.isRunning = true
                            self.connectionStatus = .connected
                        case .stopped:
                            self.isRunning = false
                            self.connectionStatus = .disconnected
                        case .waitingForDevice, .starting, .stopping, .paused:
                            self.connectionStatus = .connecting
                        @unknown default:
                            break
                        }
                    }
                }

                // Video frames — drop-while-busy + off-MainActor decode/downscale/JPEG
                let queue = self.frameProcessingQueue
                let lock = self.throttleState
                let maxSide = self.maxFrameDimension
                self.frameToken = stream.videoFramePublisher.listen { [weak self] (videoFrame: VideoFrame) in
                    let canStart = lock.withLock { state -> Bool in
                        if state.isProcessingFrame { return false }
                        state.isProcessingFrame = true
                        return true
                    }
                    guard canStart else { return }

                    queue.async { [weak self] in
                        defer { lock.withLock { $0.isProcessingFrame = false } }
                        guard let uiImage = videoFrame.makeUIImage() else { return }

                        let now = Date()
                        let captureParams: (shouldEncode: Bool, quality: CGFloat) = lock.withLock { state in
                            if now.timeIntervalSince(state.lastCaptureTime) >= state.frameInterval {
                                state.lastCaptureTime = now
                                return (true, state.jpegQuality)
                            }
                            return (false, state.jpegQuality)
                        }

                        var encodedJPEG: Data? = nil
                        if captureParams.shouldEncode {
                            let resized = Self.downscale(uiImage, maxSide: maxSide)
                            encodedJPEG = resized.jpegData(compressionQuality: captureParams.quality)
                        }

                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.currentPreviewImage = uiImage
                            if !self.hasReceivedFrame {
                                self.hasReceivedFrame = true
                            }
                            if let jpegData = encodedJPEG {
                                self.latestFrame = jpegData
                                self.frameCount += 1
                            }
                        }
                    }
                }

                // High-res photo capture listener (stream.capturePhoto(format: .jpeg))
                self.photoToken = stream.photoDataPublisher.listen { [weak self] (photoData: PhotoData) in
                    let rawData = photoData.data
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if let img = UIImage(data: rawData) {
                            self.currentPreviewImage = img
                            self.latestImage = img
                        }
                        self.latestFrame = rawData
                        self.isCapturingPhoto = false
                        if let cont = self.pendingPhotoContinuation {
                            self.pendingPhotoContinuation = nil
                            cont.resume(returning: rawData)
                        }
                        print("[RayBan] Captured high-res photo (\(rawData.count / 1024)KB)")
                    }
                }

                // Stream error listener
                self.errorToken = stream.errorPublisher.listen { [weak self] (error: StreamError) in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let msg = error.localizedDescription
                        print("[RayBan] Stream error: \(msg)")
                        if let cont = self.pendingPhotoContinuation {
                            self.pendingPhotoContinuation = nil
                            self.isCapturingPhoto = false
                            cont.resume(returning: nil)
                        }
                        self.connectionStatus = .error(msg)
                    }
                }

                stream.start()
            } catch {
                print("[RayBan] Session start error: \(error)")
                self.connectionStatus = .error(error.localizedDescription)
            }
        }
    }

    public func stop() {
        sessionTask?.cancel()
        sessionTask = nil
        if let cont = pendingPhotoContinuation {
            pendingPhotoContinuation = nil
            cont.resume(returning: nil)
        }
        isCapturingPhoto = false
        cameraCapability?.stop()
        cameraCapability = nil
        deviceSession?.stop()
        deviceSession = nil
        deviceStateToken = nil
        sessionErrorToken = nil
        stateToken = nil
        frameToken = nil
        photoToken = nil
        errorToken = nil
        lastSessionError = nil
        deviceMonitorTask?.cancel()
        deviceMonitorTask = nil
        deviceSelector = nil
        isRunning = false
        connectionStatus = .disconnected
        latestFrame = nil
        latestImage = nil
        currentPreviewImage = nil
        hasReceivedFrame = false
        glassesName = "Not Connected"
        deviceName = "Meta Ray-Ban Gen 2"
        hasActiveDevice = false
        batteryLevel = nil
        isCharging = false
        hingesClosed = false
        isDonned = true
        thermalWarning = nil
    }

    private func applyDeviceTelemetry(
        batteryLevel: Int?,
        chargingState: ChargingState,
        hingeState: HingeState,
        donState: DonState,
        thermalLevel: ThermalLevel
    ) {
        self.batteryLevel = batteryLevel
        self.isCharging = (chargingState == .charging)
        let wasClosed = self.hingesClosed
        self.hingesClosed = (hingeState == .closed)
        if !wasClosed && self.hingesClosed {
            print("[RayBan] Hinges closed — notifying session")
            onHingesClosed?()
        }
        if donState != .unknown {
            self.isDonned = (donState == .donned)
        }
        switch thermalLevel {
        case .moderate:
            self.thermalWarning = "Glasses warm"
        case .severe:
            self.thermalWarning = "Glasses hot"
        case .critical, .emergency, .shutdown:
            self.thermalWarning = "Glasses overheating"
        default:
            self.thermalWarning = nil
        }
    }

    /// Triggers a crisp high-resolution JPEG snapshot directly from the active Ray-Ban stream.
    /// Falls back cleanly to `latestFrame` if the stream isn't running or times out after 3.5s.
    public func captureHighResPhoto() async -> Data? {
        guard isRunning, let stream = cameraCapability?.stream else {
            return latestFrame
        }
        if pendingPhotoContinuation != nil {
            return latestFrame
        }
        isCapturingPhoto = true
        let accepted = stream.capturePhoto(format: .jpeg)
        guard accepted else {
            isCapturingPhoto = false
            return latestFrame
        }
        return await withCheckedContinuation { continuation in
            self.pendingPhotoContinuation = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                guard let self, let pending = self.pendingPhotoContinuation else { return }
                self.pendingPhotoContinuation = nil
                self.isCapturingPhoto = false
                pending.resume(returning: self.latestFrame)
            }
        }
    }

    nonisolated private static func downscale(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxSide, longest > 0 else { return image }
        let scale = maxSide / longest
        let targetSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    public func consumeFrame() -> Data? {
        return latestFrame
    }

    public func openGlassesAppUpdate() async {
        do {
            print("[RayBan] Calling openDATGlassesAppUpdate()...")
            try await Wearables.shared.openDATGlassesAppUpdate()
        } catch {
            print("[RayBan] openDATGlassesAppUpdate error: \(error)")
            connectionStatus = .error("Update open failed: \(error.localizedDescription)")
        }
    }

    public func reconnectRegistration() async {
        stop()
        do {
            try await Wearables.shared.startUnregistration()
        } catch {
            print("[RayBan] Unregister note: \(error)")
        }
        isRegistered = false
        await register()
    }

    public func cleanup() {
        stop()
        registrationTask?.cancel()
        registrationTask = nil
    }
}
#endif
