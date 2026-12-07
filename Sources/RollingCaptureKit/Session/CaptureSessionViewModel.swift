import Foundation
import Combine
import OSLog
#if canImport(UIKit) && canImport(MWDATCore) && canImport(MWDATCamera)
import UIKit
#endif

// P2-T2: `Notification.Name.visionBridgePairingURL` moved to DAT/CaptureLifecycle.swift
// — the lifecycle owner that posts it owns its name now (raw value unchanged).
// The pairing sink in `setupBindings()` below consumes it.

public enum SessionState: String {
    case disconnected = "Disconnected"
    case idle = "Ready"
    case listening = "Listening"
    case thinking = "Thinking"
    case speaking = "Speaking"
}

// MARK: - P12-T6 F-P12T2-1: pairing host-policy gate (Session consumer)

/// Pure, platform-independent gate for `visionbridge://pair` URLs applied by
/// `SessionViewModel.applyPairingURL`.
///
/// F-P12T2-1 (HIGH, P12-T2): the Session consumer was an UNGATED double consumer —
/// it applied host/port/token from ANY pairing URL and reconnected + persisted,
/// while `VisionBridgePairingHandler` (the protected consumer) enforced the host
/// allowlist on the same notification. This gate routes the Session apply through
/// the SAME parser/policy (`VisionBridgePairingParser` → `VisionBridgePairingHostPolicy`
/// allowlist: loopback + RFC1918 + link-local + CGNAT + Tailscale suffixes), so a
/// non-allowlisted host is rejected before any config apply / reconnect / save.
///
/// Declared OUTSIDE the UIKit/DAT platform guard so the macOS test bundle can pin
/// the rejection behavior (P12-T2 ML-1: SessionViewModel is not instantiable there).
/// R7/F-KN-4: no URL component (host, port, token) is ever logged or surfaced by
/// this gate — the handler logs the redacted rejection reason.
public enum SessionPairingGate {
    /// Returns the validated pairing request, or `nil` when the URL fails scheme /
    /// credential / port / token / host-policy validation.
    public static func validatedRequest(from url: URL) -> VisionBridgePairingRequest? {
        guard case .success(let request) = VisionBridgePairingParser.parse(url) else { return nil }
        return request
    }
}

// Platform guard (P2-T1 adaptation): the view model wires CameraManager
// (canImport(UIKit)), RayBanManager (DAT modules) and AudioSessionManager
// (os(iOS)); the combined condition matches its full dependency set so the
// macOS test build skips it. SessionState above stays unguarded (pure).
#if canImport(UIKit) && canImport(MWDATCore) && canImport(MWDATCamera)
@MainActor
public class SessionViewModel: ObservableObject {
    @Published public var state: SessionState = .disconnected
    @Published public var transcript: [TranscriptMessage] = []
    @Published public var currentTranscription: String = ""
    @Published public var thinkingStatus: String?
    @Published public var isConnected: Bool = false
    @Published public var isMicArmed: Bool = false
    /// When false, sends pure voice/text to Hermes without attaching a frame (faster for Vault/Web queries).
    @Published public var sendFrameWithVoice: Bool = true
    @Published public var errorMessage: String?
    @Published public var isProcessing: Bool = false
    @Published public var connectionMode: ClaudeBridge.ConnectionMode = .channel

    @Published public var config: ClaudeConfig {
        didSet {
            bridge.updateConfig(config)
            speechManager.configureSTT(useServerSTT: config.useLocalServerSTT, locale: config.sttLocale)
            speechManager.setPauseThreshold(config.speechPauseThreshold)
            // Live-apply camera/glasses frame settings
            cameraManager.configure(frameInterval: config.videoFrameInterval, jpegQuality: config.videoJPEGQuality)
            rayBanManager.configure(frameInterval: config.videoFrameInterval, jpegQuality: config.videoJPEGQuality)
            config.save()

            if !isApplyingRemoteConfig && (oldValue.modelProfile != config.modelProfile || oldValue.ttsMode != config.ttsMode) {
                let tts = config.ttsMode
                let prof = config.modelProfile
                Task { try? await bridge.syncRuntimeConfig(ttsMode: tts, modelProfile: prof) }
            }
        }
    }

    private var isApplyingRemoteConfig = false

    // Frame sources
    @Published public var activeFrameSource: FrameSourceType = .iPhone {
        didSet { switchFrameSource() }
    }
    @Published public var frameSourceStatus: FrameSourceStatus = .disconnected
    /// Flips once when first Ray-Ban frame arrives (replaces 30fps @Published UIImage redraw storm).
    @Published public var hasRayBanFrame: Bool = false

    // Mode system
    @Published public var modeManager = ModeManager()

    // QR/Barcode toast
    @Published public var codeToastMessage: String?
    @Published public var codeToastDetectedCode: DetectedCode?

    public let bridge: ClaudeBridge
    public let speechManager = SpeechManager()
    public let cameraManager = CameraManager()
    public let rayBanManager = RayBanManager()
    // P12-T6 F-P12T2-2: os_log channel for session diagnostics (user-adjacent text
    // is .private — print() bypassed os_log privacy markers; P12-T2 item 5).
    private static let logger = Logger(subsystem: "com.personal.r0lling", category: "CaptureSession")
    private var cancellables = Set<AnyCancellable>()
    private var speechCompletionCancellable: AnyCancellable?
    private var processingTimeoutTask: Task<Void, Never>?

    public init(config: ClaudeConfig = ClaudeConfig.load()) {
        self.config = config
        self.bridge = ClaudeBridge(config: config)
        setupBindings()
        setupBridgeCallbacks()
        setupCodeDetection()
        rayBanManager.startMonitoringRegistration()
        speechManager.configureSTT(useServerSTT: config.useLocalServerSTT, locale: config.sttLocale)

        // Forward single boolean (not 30fps UIImage!) to SwiftUI
        rayBanManager.$hasReceivedFrame
            .receive(on: RunLoop.main)
            .assign(to: &$hasRayBanFrame)

        rayBanManager.$connectionStatus
            .receive(on: RunLoop.main)
            .sink { [weak self] status in
                guard let self, self.activeFrameSource == .rayBan else { return }
                self.frameSourceStatus = status
            }
            .store(in: &cancellables)

        // Auto-start Ray-Ban stream as soon as Meta AI registration completes
        rayBanManager.$isRegistered
            .removeDuplicates()
            .filter { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.activeFrameSource == .rayBan, !self.rayBanManager.isRunning else { return }
                self.startActiveFrameSource()
            }
            .store(in: &cancellables)

        // Auto-disarm mic if user folds Ray-Ban hinges closed
        rayBanManager.onHingesClosed = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.activeFrameSource == .rayBan else { return }
                if self.isMicArmed || self.speechManager.isListening {
                    self.isMicArmed = false
                    self.speechManager.stopListening()
                    if self.state == .listening {
                        self.state = self.isConnected ? .idle : .disconnected
                    }
                }
            }
        }

        bridge.$isConnected
            .receive(on: RunLoop.main)
            .assign(to: &$isConnected)

        bridge.$mode
            .receive(on: RunLoop.main)
            .assign(to: &$connectionMode)
    }

    // MARK: - Processing Timeout Guard (Prevents permanent isProcessing deadlock)

    private func beginProcessingGuard() {
        processingTimeoutTask?.cancel()
        isProcessing = true
        processingTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 75_000_000_000)
            guard let self, !Task.isCancelled, self.isProcessing else { return }
            self.isProcessing = false
            self.thinkingStatus = nil
            self.state = self.isConnected ? .idle : .disconnected
            self.errorMessage = "Hermes response timed out. Ready for next command."
        }
    }

    private func endProcessingGuard() {
        processingTimeoutTask?.cancel()
        processingTimeoutTask = nil
        isProcessing = false
        thinkingStatus = nil
    }

    // MARK: - Bridge Callbacks

    private func setupBridgeCallbacks() {
        bridge.onTranscript = { [weak self] spoken in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.transcript.append(TranscriptMessage(role: .user, text: spoken))
                self.currentTranscription = ""
            }
        }

        bridge.onThinking = { [weak self] statusText in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.thinkingStatus = statusText.isEmpty ? nil : statusText
                if self.isProcessing {
                    self.state = .thinking
                }
            }
        }

        bridge.onReply = { [weak self] text, audioUrl in
            Task { @MainActor [weak self] in
                guard let self else { return }

                self.transcript.append(TranscriptMessage(role: .assistant, text: text))
                self.endProcessingGuard()

                if let audioUrl, let url = URL(string: audioUrl) {
                    self.state = .speaking
                    self.speechManager.playRemoteAudio(url: url, token: self.config.channelToken, fallbackText: text) {}
                    // Single source of truth: triggers once when either remote WAV or Apple TTS fallback finishes
                    self.observeSpeechCompletion()
                } else {
                    self.state = .speaking
                    self.speechManager.speak(text)
                    self.observeSpeechCompletion()
                }
            }
        }

        bridge.onStatus = { [weak self] status in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if status == "connected" {
                    self.endProcessingGuard()
                    self.state = .idle
                    self.errorMessage = nil
                    try? AudioSessionManager.shared.configureForVoiceChat()
                    self.startActiveFrameSource()
                    let tts = self.config.ttsMode
                    let prof = self.config.modelProfile
                    Task { try? await self.bridge.syncRuntimeConfig(ttsMode: tts, modelProfile: prof) }
                } else if status.hasPrefix("model:") {
                    let remoteProfile = String(status.dropFirst("model:".count))
                    if VisionModelOption.all.contains(where: { $0.id == remoteProfile }),
                       self.config.modelProfile != remoteProfile {
                        self.isApplyingRemoteConfig = true
                        self.config.modelProfile = remoteProfile
                        self.isApplyingRemoteConfig = false
                    }
                } else if status.hasPrefix("tts:") {
                    let remoteTTS = String(status.dropFirst("tts:".count))
                    if (remoteTTS == "chatterbox" || remoteTTS == "ios"),
                       self.config.ttsMode != remoteTTS {
                        self.isApplyingRemoteConfig = true
                        self.config.ttsMode = remoteTTS
                        self.isApplyingRemoteConfig = false
                    }
                }
            }
        }

        bridge.onDisconnect = { [weak self] in
            Task { @MainActor in
                self?.endProcessingGuard()
                self?.state = .disconnected
            }
        }

        bridge.onError = { [weak self] message in
            Task { @MainActor in
                guard let self else { return }
                self.endProcessingGuard()
                self.errorMessage = message
                if self.state == .thinking {
                    self.state = self.isConnected ? .idle : .disconnected
                }
            }
        }
    }

    // MARK: - QR/Barcode Detection

    private func setupCodeDetection() {
        cameraManager.$lastDetectedCode
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] code in
                guard let self else { return }
                self.handleDetectedCode(code)
            }
            .store(in: &cancellables)
    }

    private func handleDetectedCode(_ code: DetectedCode) {
        if modeManager.activeMode.id == "qr_scanner" {
            let message = "Σκάναρα έναν κωδικό \(code.type): \(code.value). Τι είναι αυτό;"
            Task { await self.sendText(message) }
        } else {
            codeToastDetectedCode = code
            codeToastMessage = "\(code.type): \(code.value)"
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
                if self?.codeToastDetectedCode?.timestamp == code.timestamp {
                    self?.codeToastMessage = nil
                    self?.codeToastDetectedCode = nil
                }
            }
        }
    }

    public func sendCodeToChat(_ code: DetectedCode) {
        codeToastMessage = nil
        codeToastDetectedCode = nil
        let message = "Σκάναρα έναν κωδικό \(code.type): \(code.value). Τι είναι αυτό;"
        Task { await self.sendText(message) }
    }

    public func copyCodeToClipboard(_ code: DetectedCode) {
        UIPasteboard.general.string = code.value
        codeToastMessage = "Copied!"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.codeToastMessage = nil
            self?.codeToastDetectedCode = nil
        }
    }

    // MARK: - Connection

    public func connect() async {
        errorMessage = nil
        bridge.mode = .channel
        bridge.connectWebSocket()

        do {
            let health = try await bridge.checkHealth()
            if health.status == "ok" {
                print("[Session] Vision Bridge health OK")
            }
        } catch {
            print("[Session] Health check note: \(error.localizedDescription)")
        }
    }

    public func disconnect() {
        isMicArmed = false
        endProcessingGuard()
        speechManager.stopListening()
        speechManager.stopSpeaking()
        cameraManager.stop()
        rayBanManager.stop()
        bridge.disconnect()
        frameSourceStatus = .disconnected
        state = .disconnected
    }

    public func connectGlasses() async {
        await rayBanManager.register()
    }

    public func handleForegroundReturn() {
        bridge.ensureConnectedOnForeground()
    }

    /// Captures a sharp high-resolution JPEG snapshot from Meta Ray-Ban glasses and sends it to Hermes.
    public func snapHighResAndAsk(_ prompt: String = "Διάβασε ή περιέγραψε καθαρά τι βλέπεις μπροστά μου.") async {
        guard !isProcessing, isConnected else { return }
        if speechManager.isListening {
            speechManager.stopListening()
        }
        beginProcessingGuard()
        transcript.append(TranscriptMessage(role: .user, text: "📸 \(prompt)"))
        state = .thinking
        thinkingStatus = "Λήψη HD φωτογραφίας..."
        errorMessage = nil

        let photoData: Data?
        let source: String
        if activeFrameSource == .rayBan {
            photoData = await rayBanManager.captureHighResPhoto()
            source = "rayban"
        } else {
            photoData = cameraManager.consumeFrame()
            source = "iphone"
        }

        thinkingStatus = "Βλέπω την HD εικόνα..."
        if let imageData = photoData {
            do {
                try await bridge.uploadImage(text: prompt, image: imageData, source: source)
            } catch {
                endProcessingGuard()
                errorMessage = "HD upload failed: \(error.localizedDescription)"
                state = isConnected ? .idle : .disconnected
            }
        } else {
            bridge.sendMessage(text: prompt, image: nil, source: source) { [weak self] _ in
                self?.endProcessingGuard()
                self?.state = (self?.isConnected == true) ? .idle : .disconnected
            }
        }
    }

    // MARK: - Frame Source

    private func switchFrameSource() {
        cameraManager.stop()
        rayBanManager.stop()

        if activeFrameSource == .rayBan {
            try? AudioSessionManager.shared.configureForVoiceChat()
            for delay in [0.5, 1.5, 3.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    AudioSessionManager.shared.routeToBluetoothMicIfAvailable()
                }
            }
        }
        startActiveFrameSource()
    }

    private func startActiveFrameSource() {
        do {
            switch activeFrameSource {
            case .iPhone:
                cameraManager.configure(frameInterval: config.videoFrameInterval, jpegQuality: config.videoJPEGQuality)
                try cameraManager.start()
                frameSourceStatus = .connected
            case .rayBan:
                rayBanManager.configure(frameInterval: config.videoFrameInterval, jpegQuality: config.videoJPEGQuality)
                try rayBanManager.start()
            }
            errorMessage = nil
        } catch {
            frameSourceStatus = .error(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Interrupt / Barge-in

    public func interruptSpeaking() {
        speechCompletionCancellable?.cancel()
        speechCompletionCancellable = nil
        speechManager.stopSpeaking()
        let src = activeFrameSource == .rayBan ? "rayban" : "iphone"
        bridge.sendCancel(source: src)
        endProcessingGuard()
        if isMicArmed {
            print("[Session] Speaking interrupted by user — resuming listening")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self, self.isMicArmed else { return }
                self.startListening()
            }
        } else {
            state = isConnected ? .idle : .disconnected
        }
    }

    // MARK: - Voice

    public func toggleListening() {
        if speechManager.isListening || isMicArmed {
            isMicArmed = false
            speechManager.stopListening()
            state = isConnected ? .idle : .disconnected
        } else {
            isMicArmed = true
            startListening()
        }
    }

    public func startListening() {
        if speechManager.isSpeaking {
            speechCompletionCancellable?.cancel()
            speechManager.stopSpeaking()
        }
        do {
            try speechManager.startListening()
            state = .listening
            errorMessage = nil
        } catch {
            isMicArmed = false
            state = isConnected ? .idle : .disconnected
            errorMessage = "Mic: \(error.localizedDescription)"
        }
    }

    private func setupBindings() {
        speechManager.$transcribedText
            .receive(on: RunLoop.main)
            .assign(to: &$currentTranscription)

        speechManager.onSpeechPause = { [weak self] text in
            Task { @MainActor in
                await self?.handleUserSpeech(text)
            }
        }

        speechManager.onAudioUtterance = { [weak self] wavData in
            Task { @MainActor in
                await self?.handleUserAudio(wavData)
            }
        }

        speechManager.setPauseThreshold(config.speechPauseThreshold)

        NotificationCenter.default.publisher(for: .audioInterruptionBegan)
            .sink { [weak self] _ in
                self?.isMicArmed = false
                self?.speechManager.stopListening()
                self?.speechManager.stopSpeaking()
                self?.state = (self?.isConnected == true) ? .idle : .disconnected
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .visionBridgePairingURL)
            .compactMap { $0.object as? URL }
            .receive(on: RunLoop.main)
            .sink { [weak self] url in
                self?.applyPairingURL(url)
            }
            .store(in: &cancellables)
    }

    public func applyPairingURL(_ url: URL) {
        // F-P12T2-1 (P12-T6): route through the shared pairing host-policy gate —
        // the SAME policy VisionBridgePairingHandler enforces on this notification.
        // A rejected URL is ignored here (the handler logs the redacted reason);
        // nothing from a rejected URL reaches config, reconnect or persistence.
        guard let request = SessionPairingGate.validatedRequest(from: url) else { return }
        var updated = config
        updated.gatewayHost = request.host
        updated.gatewayPort = request.port
        updated.channelToken = request.token
        updated.useHTTPS = request.useHTTPS
        config = updated
        Task { await connect() }
    }

    // MARK: - Send Audio (Cohere Transcribe 2 Local STT -> Hermes Qwen4)

    private func handleUserAudio(_ wavData: Data) async {
        guard !isProcessing else { return }
        beginProcessingGuard()
        currentTranscription = ""
        state = .thinking
        thinkingStatus = "Απομαγνητοφώνηση (Cohere 2)..."
        errorMessage = nil

        let (image, source) = captureLatestFrame()
        do {
            try await bridge.uploadAudio(audio: wavData, image: image, source: source, language: "auto")
        } catch {
            endProcessingGuard()
            errorMessage = "Audio upload failed: \(error.localizedDescription)"
            state = isConnected ? .idle : .disconnected
        }
    }

    // MARK: - Send Text / On-Device Speech

    public func sendText(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await handleUserSpeech(trimmed)
    }

    private func captureLatestFrame() -> (Data?, String) {
        let source = activeFrameSource == .rayBan ? "rayban" : "iphone"
        guard sendFrameWithVoice else {
            return (nil, source)
        }
        switch activeFrameSource {
        case .iPhone:
            return (cameraManager.consumeFrame(), "iphone")
        case .rayBan:
            return (rayBanManager.consumeFrame(), "rayban")
        }
    }

    private func handleUserSpeech(_ text: String) async {
        guard !isProcessing else { return }
        if speechManager.isListening {
            speechManager.stopListening()
        }
        beginProcessingGuard()

        transcript.append(TranscriptMessage(role: .user, text: text))
        currentTranscription = ""
        state = .thinking
        thinkingStatus = "Αποστολή στο Hermes..."
        errorMessage = nil

        // P0 Fix: Do NOT inject VisionClaude's English [Mode: ...] prompt — Hermes/Cyclops owns its system prompt!
        let (image, source) = captureLatestFrame()

        if bridge.mode == .channel {
            if let imageData = image, imageData.count > 100_000 {
                do {
                    try await bridge.uploadImage(text: text, image: imageData, source: source)
                } catch {
                    print("[Session] Upload error, falling back to WS: \(error.localizedDescription)")
                    bridge.sendMessage(text: text, image: imageData, source: source) { [weak self] _ in
                        self?.endProcessingGuard()
                        self?.state = (self?.isConnected == true) ? .idle : .disconnected
                    }
                }
            } else {
                bridge.sendMessage(text: text, image: image, source: source) { [weak self] _ in
                    self?.endProcessingGuard()
                    self?.state = (self?.isConnected == true) ? .idle : .disconnected
                }
            }
            // F-P12T2-2 (P12-T6): sent text is user-adjacent content — os_log .private,
            // never print() (console/sysdiagnose leak).
            Self.logger.debug("Sent to Vision Bridge: text=\(text, privacy: .private) image=\(image != nil, privacy: .public)")
        } else {
            do {
                let response = try await bridge.chatREST(text: text, images: image.map { [$0] } ?? [])
                transcript.append(TranscriptMessage(
                    role: .assistant,
                    text: response.text,
                    toolCalls: response.tool_calls
                ))
                endProcessingGuard()
                state = .speaking
                speechManager.speak(response.text)
                observeSpeechCompletion()
            } catch {
                endProcessingGuard()
                errorMessage = error.localizedDescription
                state = .idle
            }
        }
    }

    private func observeSpeechCompletion() {
        speechCompletionCancellable?.cancel()
        speechCompletionCancellable = speechManager.$isSpeaking
            .dropFirst()
            .filter { !$0 }
            .first()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.isConnected, self.state == .speaking else { return }
                if self.isMicArmed {
                    self.startListening()
                } else {
                    self.state = .idle
                }
            }
    }

    public func resetConversation() async {
        isMicArmed = false
        speechCompletionCancellable?.cancel()
        speechCompletionCancellable = nil
        speechManager.stopListening()
        speechManager.stopSpeaking()
        endProcessingGuard()
        transcript.removeAll()
        bridge.resetConversation()
        errorMessage = nil
        if isConnected {
            state = .idle
        }
    }
}
#endif
