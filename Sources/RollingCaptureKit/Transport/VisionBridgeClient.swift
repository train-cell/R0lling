import Foundation
import AVFoundation
import Network

public struct HermesInfoResponse: Codable {
    public let ok: Bool
    public let hermes_reachable: Bool?
    public let version: String?
    public let gateway_state: String?
    public let platforms: [String: String]?
    public let disk_free_gb: Double?
    public let disk_used_pct: Double?
    public let jobs_count: Int?
    public let toolsets: [String]?
    public let toolsets_count: Int?
    public let skills_count: Int?
    public let active_profile: String?
    public let active_model: String?
}

/// Bridges the iOS app to the local Vision Bridge Python server (Hermes Agent + Qwen4 oMLX + Cohere 2 + Chatterbox).
///
/// P5-T1: all channel-mode (WebSocket) networking runs behind the injectable
/// `VisionBridgeTransport` seam; message encode/decode lives in the pure
/// `BridgeMessageParser` / `BridgeOutboundMessage` / `BridgeMultipartBody`
/// builders; the reconnect schedule is the pure `ReconnectBackoff`. The Bearer
/// token travels ONLY via the ClaudeConfig/Keychain seam into connect-request
/// headers — never in URLs, logs or error strings (R7).
public class ClaudeBridge: NSObject, ObservableObject {
    @Published public var isConnected: Bool = false
    @Published public var mode: ConnectionMode = .channel
    @Published public var networkSatisfied: Bool = true
    @Published public var networkInterfaceLabel: String = "Wi-Fi"

    public enum ConnectionMode: String {
        case channel  // WebSocket -> Vision Bridge -> Hermes Agent
        case gateway  // Legacy REST fallback
    }

    // Callbacks
    public var onReply: ((String, String?) -> Void)?       // (text, audioURL?)
    public var onTranscript: ((String) -> Void)?           // Server-STT (Cohere 2) transcript
    public var onStatus: ((String) -> Void)?
    public var onThinking: ((String) -> Void)?
    public var onDisconnect: (() -> Void)?
    public var onError: ((String) -> Void)?
    /// Typed auth-failure seam (P5-T4): fires when the bridge rejects the token.
    /// Complements `onError` (static human-readable string) — consumers that need
    /// to distinguish "re-pair required" from transient errors use this.
    public var onAuthFailure: ((VisionBridgeAuthError) -> Void)?

    private let ephemeralSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }()
    private let pathMonitor = NWPathMonitor()
    private let pathMonitorQueue = DispatchQueue(label: "visionbridge.nwpathmonitor")
    private var lastNetworkSignature: String = ""
    private var config: ClaudeConfig
    private var conversationId: String?
    private var reconnectAttempts = 0
    private var isManualDisconnect = false
    private var pingTimer: Timer?

    // P5-T1 seams (see type doc): injectable transport + retry scheduler.
    private let transport: VisionBridgeTransport
    private let retryScheduler: RetryScheduler
    private let backoff = ReconnectBackoff()

    // Connection generation bookkeeping: every connectWebSocket bumps the
    // generation; events from superseded generations are dropped (replaces the
    // pre-P5 `task === self.webSocket` identity guards, :185/:200/:561).
    private var sessionGeneration = 0
    private var sessionLostHandledGeneration = -1
    /// Non-nil while a reconnect is pending; nil-ing it cancels the pending retry
    /// (replaces DispatchWorkItem cancellation — the closure re-checks the token).
    private var pendingReconnectToken: UUID?

    public init(config: ClaudeConfig) {
        self.config = config
        self.transport = URLSessionVisionBridgeTransport()
        self.retryScheduler = mainQueueRetryScheduler
        super.init()
        startNetworkMonitor()
    }

    /// P5-T1 test seam: inject a fake transport + synchronous retry scheduler.
    /// Skips the NWPathMonitor — tests drive connectivity explicitly.
    init(config: ClaudeConfig,
         transport: VisionBridgeTransport,
         retryScheduler: @escaping RetryScheduler = mainQueueRetryScheduler) {
        self.config = config
        self.transport = transport
        self.retryScheduler = retryScheduler
        super.init()
    }

    deinit {
        pathMonitor.cancel()
        pingTimer?.invalidate()
        pendingReconnectToken = nil
        transport.cancel() // no zombie socket/session after the bridge is gone
    }

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            let iface: String
            if path.usesInterfaceType(.wifi) {
                iface = "Wi-Fi"
            } else if path.usesInterfaceType(.cellular) {
                iface = "5G/4G"
            } else if path.usesInterfaceType(.wiredEthernet) {
                iface = "Ethernet"
            } else {
                iface = satisfied ? "Network" : "Offline"
            }
            let sig = "\(satisfied)-\(iface)-\(path.isExpensive)"
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let prevSig = self.lastNetworkSignature
                self.lastNetworkSignature = sig
                self.networkSatisfied = satisfied
                self.networkInterfaceLabel = iface

                // Ignore very first emission at init; react to real Wi-Fi <-> 5G or Offline -> Online transitions
                guard !prevSig.isEmpty, prevSig != sig else { return }
                print("[Bridge] Network transition: \(prevSig) -> \(sig)")
                if satisfied && !self.isManualDisconnect {
                    self.applyNetworkRecovery()
                }
            }
        }
        pathMonitor.start(queue: pathMonitorQueue)
    }

    /// P5-T4 test seam: the network-monitor recovery transition (Wi-Fi ↔ Tailscale
    /// ↔ offline → online), extracted verbatim from the pathUpdateHandler so tests
    /// can drive transitions without NWPathMonitor (DEV-3: manual hardware network
    /// switching is blocked; VM/black-box substitutions documented in g4-independent.log).
    /// Production: invoked by the path handler on a real transition to satisfied.
    func applyNetworkRecovery() {
        reconnectAttempts = 0
        pendingReconnectToken = nil
        // Force fresh socket over the new route (handles Wi-Fi -> 5G Tailscale handover cleanly)
        connectWebSocket(isRetry: false)
    }

    public func ensureConnectedOnForeground() {
        guard !isManualDisconnect else { return }
        if !isConnected {
            reconnectAttempts = 0
            connectWebSocket(isRetry: false)
        } else {
            // Immediately probe socket liveness after background wake
            let generation = sessionGeneration
            transport.ping { [weak self] error in
                if let error {
                    print("[Bridge] Foreground ping failed: \(error.localizedDescription)")
                    DispatchQueue.main.async {
                        self?.handleSessionLost(generation: generation, errorDescription: "Reconnecting after wake...")
                    }
                }
            }
        }
    }

    public func updateConfig(_ config: ClaudeConfig) {
        let previous = self.config
        self.config = config
        // P5-T4 token rotation / gateway switch: a changed credential or gateway
        // coordinate invalidates the in-flight session — supersede it and reconnect
        // with the new config ("next connect uses the new token, old in-flight
        // cancelled"). Non-connection settings (model profile, TTS, frame options)
        // never churn the socket: updateConfig is called on EVERY config didSet in
        // the Session consumer. Manual disconnect wins (stay off until the user
        // connects); a cold client (no session started) does not auto-connect — its
        // next explicit connect picks up the new token.
        guard !isManualDisconnect, sessionGeneration > 0 else { return }
        let connectionChanged = previous.channelToken != config.channelToken
            || previous.gatewayHost != config.gatewayHost
            || previous.gatewayPort != config.gatewayPort
            || previous.useHTTPS != config.useHTTPS
        guard connectionChanged else { return }
        connectWebSocket(isRetry: false)
    }

    // MARK: - Channel Mode (WebSocket)

    public func connectWebSocket(isRetry: Bool = false) {
        isManualDisconnect = false
        pendingReconnectToken = nil
        if !isRetry {
            reconnectAttempts = 0
        }

        // Supersede any previous session; the generation guard below drops stale
        // events (transport.connect also supersedes internally — pre-P5 detached
        // the old socket/session before cancelling, :139-147).
        pingTimer?.invalidate()
        pingTimer = nil
        sessionGeneration += 1
        let generation = sessionGeneration

        let wsURL = config.wsURL
        print("[Bridge] Connecting WebSocket to \(wsURL.host ?? "?"):\(wsURL.port ?? 0)\(wsURL.path)")

        // R7: the Bearer token travels in headers ONLY — never in the URL, logs
        // or error strings (P2-T3 F3: URL hosts are percent-decoded by Foundation).
        var headers: [String: String] = [:]
        if !config.channelToken.isEmpty {
            headers["Authorization"] = "Bearer \(config.channelToken)"
        }
        let request = VisionBridgeConnectRequest(url: wsURL, headers: headers)

        transport.connect(request: request) { [weak self] event in
            DispatchQueue.main.async {
                guard let self, generation == self.sessionGeneration else { return }
                self.handleTransportEvent(event, generation: generation)
            }
        }
    }

    public func disconnect() {
        isManualDisconnect = true
        pendingReconnectToken = nil
        pingTimer?.invalidate()
        pingTimer = nil
        transport.cancel()
        isConnected = false
        onDisconnect?()
    }

    private func handleTransportEvent(_ event: VisionBridgeTransportEvent, generation: Int) {
        switch event {
        case .message(let text):
            handleWebSocketMessage(text)

        case .failure(let error):
            // P5-T4: a typed auth rejection (probe-confirmed 401 in production; any
            // conformer may deliver it) takes the auth path — clear typed error,
            // NO backoff. Everything else is a transport failure → session-lost path.
            if let authError = error as? VisionBridgeAuthError {
                handleAuthRejection(generation: generation, authError: authError)
            } else {
                print("[Bridge] WebSocket receive error: \(error.localizedDescription)")
                handleSessionLost(generation: generation, errorDescription: "Connection lost: \(error.localizedDescription)")
            }

        case .closed:
            handleSessionLost(generation: generation, errorDescription: nil)
        }
    }

    /// P5-T4 single auth-rejection path: same teardown + per-generation dedup as
    /// handleSessionLost, but NO reconnect scheduling — retrying a rejected token
    /// is the forbidden silent loop (contract: "expired token → clear error"). The
    /// shared terminal-event dedup (sessionLostHandledGeneration) also ensures a
    /// later .closed for the same generation cannot schedule a retry. Recovery =
    /// token rotation (updateConfig diff) or manual connect; the rejection is NOT a
    /// persistent lock. R7: only static, token-free strings are surfaced.
    private func handleAuthRejection(generation: Int, authError: VisionBridgeAuthError) {
        guard generation == sessionGeneration else { return } // stale event from a superseded session
        guard !isManualDisconnect else { return }
        guard sessionLostHandledGeneration != generation else { return }
        sessionLostHandledGeneration = generation

        pingTimer?.invalidate()
        pingTimer = nil
        let wasConnected = isConnected
        isConnected = false
        transport.cancel()
        if wasConnected {
            onDisconnect?()
        }
        onAuthFailure?(authError)
        onError?(authError.errorDescription ?? "Vision Bridge rejected the token")
    }

    /// Single session-lost path for receive-failure / close / ping-failure events.
    /// Deduplicated per connection generation (pre-P5 `webSocket = nil` guards at
    /// :200/:561 made the second of two racing events a no-op): the first event of
    /// a generation processes, later ones drop. Tears the dead session down (no
    /// zombie tasks — design requirement 4; the pre-P5 receive-failure path leaked
    /// the socket until the next connect) and schedules reconnect.
    private func handleSessionLost(generation: Int, errorDescription: String?) {
        guard generation == sessionGeneration else { return } // stale event from a superseded session
        guard !isManualDisconnect else { return }
        guard sessionLostHandledGeneration != generation else { return }
        sessionLostHandledGeneration = generation

        pingTimer?.invalidate()
        pingTimer = nil
        let wasConnected = isConnected
        isConnected = false
        transport.cancel()
        if wasConnected {
            onDisconnect?()
        }
        if let errorDescription {
            onError?(errorDescription)
        }
        attemptReconnect()
    }

    private func handleWebSocketMessage(_ text: String) {
        // Pure parse (P5-T1): malformed frames are typed errors, ignored here
        // exactly like the previous silent guard-else (:216-218 pre-P5).
        let message: BridgeInboundMessage
        do {
            message = try BridgeMessageParser.parse(text)
        } catch {
            return
        }

        switch message {
        case .status(let status):
            print("[Bridge] Status: \(status)")
            if status == "connected" {
                isConnected = true
                reconnectAttempts = 0
                pendingReconnectToken = nil
                startPingTimer()
            }
            onStatus?(status)

        case .transcript(let spoken):
            if !spoken.isEmpty {
                onTranscript?(spoken)
            }

        case .reply(let replyText, let audioPath):
            let fullAudioUrl: String?
            if let audioPath {
                fullAudioUrl = config.baseURL.absoluteString + audioPath
            } else {
                fullAudioUrl = nil
            }
            print("[Bridge] Reply: \(replyText.prefix(80))...")
            onReply?(replyText, fullAudioUrl)

        case .thinking(let thinkText):
            onThinking?(thinkText)

        case .unknown:
            break // safe handling of future types (pre-P5 `default: break`, :257-258)
        }
    }

    // MARK: - Send Messages

    public func sendMessage(text: String, image: Data? = nil, source: String = "iphone", onFailure: ((Error) -> Void)? = nil) {
        guard mode == .channel else {
            Task { try? await chatREST(text: text, images: image.map { [$0] } ?? []) }
            return
        }

        guard isConnected else {
            let err = ClaudeBridgeError.notConnected
            onError?(err.localizedDescription)
            onFailure?(err)
            return
        }

        let payload = BridgeOutboundMessage.chat(
            id: "ios-\(Date().timeIntervalSince1970)",
            text: text,
            source: source,
            imageBase64: image?.base64EncodedString()
        )
        guard let jsonString = BridgeOutboundMessage.encodeJSON(payload) else { return }

        transport.send(text: jsonString) { [weak self] error in
            if let error {
                print("[Bridge] WebSocket send error: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    self?.onError?("Send failed: \(error.localizedDescription)")
                    onFailure?(error)
                }
            }
        }
        print("[Bridge] Sent: \"\(text.prefix(60))\" source=\(source) image=\(image != nil)")
    }

    public func sendCancel(source: String = "rayban") {
        guard let str = BridgeOutboundMessage.encodeJSON(BridgeOutboundMessage.cancel(source: source)) else { return }
        transport.send(text: str) { _ in }
    }

    public func sendReset(source: String? = nil) {
        guard let str = BridgeOutboundMessage.encodeJSON(BridgeOutboundMessage.reset(source: source)) else { return }
        transport.send(text: str) { _ in }
    }

    /// Upload image via HTTP multipart (for images > 100KB)
    public func uploadImage(text: String, image: Data, source: String = "iphone") async throws {
        var request = URLRequest(url: config.uploadURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        if !config.channelToken.isEmpty {
            request.setValue("Bearer \(config.channelToken)", forHTTPHeaderField: "Authorization")
        }

        let boundary = "VisionBridge-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = BridgeMultipartBody.imageBody(
            fields: [
                ("id", "ios-\(Date().timeIntervalSince1970)"),
                ("text", text),
                ("source", source),
            ],
            imageData: image,
            boundary: boundary
        )

        let (_, response) = try await ephemeralSession.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 204 else {
            throw ClaudeBridgeError.serverError(statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, message: "Upload failed")
        }
        print("[Bridge] Uploaded \(source) image (\(image.count / 1024)KB)")
    }

    /// Upload 16kHz WAV audio + optional frame for local Mac Cohere Transcribe 2 STT -> Hermes pipeline
    public func uploadAudio(audio: Data, image: Data?, source: String = "rayban", language: String = "auto") async throws {
        var request = URLRequest(url: config.uploadURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        if !config.channelToken.isEmpty {
            request.setValue("Bearer \(config.channelToken)", forHTTPHeaderField: "Authorization")
        }

        let boundary = "VisionBridge-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = BridgeMultipartBody.audioBody(
            fields: [
                ("id", "ios-audio-\(Date().timeIntervalSince1970)"),
                ("source", source),
                ("language", language),
            ],
            audioData: audio,
            image: image,
            boundary: boundary
        )

        let (_, response) = try await ephemeralSession.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 204 else {
            throw ClaudeBridgeError.serverError(statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, message: "Audio upload failed")
        }
        print("[Bridge] Uploaded \(source) audio (\(audio.count / 1024)KB) + image=\(image != nil)")
    }

    // MARK: - Gateway Mode (Legacy REST fallback)

    public func chatREST(text: String, images: [Data] = []) async throws -> ChatResponse {
        let base64Images = images.map { $0.base64EncodedString() }
        let request = ChatRequest(text: text, images: base64Images, conversation_id: conversationId)

        var urlRequest = URLRequest(url: config.chatURL)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.timeoutInterval = 60
        urlRequest.httpBody = try JSONEncoder().encode(request)

        let (data, response) = try await ephemeralSession.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw ClaudeBridgeError.serverError(statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, message: body)
        }

        let chatResponse = try JSONDecoder().decode(ChatResponse.self, from: data)
        conversationId = chatResponse.conversation_id
        return chatResponse
    }

    public func checkHealth() async throws -> HealthResponse {
        var req = URLRequest(url: config.healthURL)
        req.timeoutInterval = 5
        let (data, _) = try await ephemeralSession.data(for: req)
        return try JSONDecoder().decode(HealthResponse.self, from: data)
    }

    /// Verifies BOTH server reachability and Bearer token authentication.
    public func checkAuth() async throws {
        var req = URLRequest(url: config.activityURL)
        req.timeoutInterval = 5
        if !config.channelToken.isEmpty {
            req.setValue("Bearer \(config.channelToken)", forHTTPHeaderField: "Authorization")
        }
        let (_, response) = try await ephemeralSession.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw ClaudeBridgeError.invalidResponse
        }
        guard http.statusCode == 200 else {
            throw ClaudeBridgeError.serverError(
                statusCode: http.statusCode,
                message: http.statusCode == 401 ? "Invalid Bearer token" : (http.statusCode == 429 ? "Rate limited — wait 60s" : "HTTP \(http.statusCode)")
            )
        }
    }

    /// Fetches Hermes Gateway diagnostics (version, WhatsApp/Telegram status, toolsets, skills, Mac disk).
    public func fetchHermesInfo() async throws -> HermesInfoResponse {
        var req = URLRequest(url: config.hermesInfoURL)
        req.timeoutInterval = 5
        if !config.channelToken.isEmpty {
            req.setValue("Bearer \(config.channelToken)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await ephemeralSession.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw ClaudeBridgeError.serverError(
                statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0,
                message: "Hermes info unavailable"
            )
        }
        return try JSONDecoder().decode(HermesInfoResponse.self, from: data)
    }

    /// Syncs selected local oMLX model profile & TTS mode to Vision Bridge at runtime.
    public func syncRuntimeConfig(ttsMode: String, modelProfile: String) async throws {
        var req = URLRequest(url: config.configAudioURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 5
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !config.channelToken.isEmpty {
            req.setValue("Bearer \(config.channelToken)", forHTTPHeaderField: "Authorization")
        }
        let payload: [String: Any] = [
            "tts_mode": ttsMode,
            "model_profile": modelProfile,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (_, response) = try await ephemeralSession.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw ClaudeBridgeError.serverError(
                statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0,
                message: "Config sync failed"
            )
        }
        print("[Bridge] Synced runtime config: model=\(modelProfile) tts=\(ttsMode)")
    }

    // MARK: - Reconnection

    private func attemptReconnect() {
        guard !isManualDisconnect else { return }
        guard pendingReconnectToken == nil else { return } // Deduplicate parallel failure + close triggers
        guard networkSatisfied else {
            print("[Bridge] Network offline — pausing reconnect until connectivity returns")
            return
        }
        reconnectAttempts += 1
        // Capped exponential backoff via the pure ReconnectBackoff seam (P5-T1):
        // 2s, 4s, 8s, 15s, 30s (never gives up permanently on mobile/elevator drops).
        let delay = backoff.delay(forAttempt: reconnectAttempts)
        if reconnectAttempts == ReconnectBackoff.persistentFailureAttempt {
            onError?("Reconnecting to Vision Bridge... Check host/Tailscale if outside home.")
        }
        print("[Bridge] Reconnecting in \(delay)s (attempt \(reconnectAttempts))")
        let token = UUID()
        pendingReconnectToken = token
        retryScheduler({ [weak self] in
            guard let self else { return }
            // Token re-check replaces DispatchWorkItem cancellation: a cancelled,
            // superseded or manually-disconnected retry no-ops even if the
            // scheduler fires it late.
            guard self.pendingReconnectToken == token, !self.isManualDisconnect else { return }
            self.pendingReconnectToken = nil
            self.connectWebSocket(isRetry: true)
        }, delay)
    }

    private func startPingTimer() {
        pingTimer?.invalidate()
        let generation = sessionGeneration
        pingTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.transport.ping { [weak self] error in
                if let error {
                    print("[Bridge] Ping failed: \(error.localizedDescription)")
                    DispatchQueue.main.async {
                        self?.handleSessionLost(generation: generation, errorDescription: "Connection stalled — reconnecting...")
                    }
                }
            }
        }
    }

    public func resetConversation() {
        conversationId = nil
        sendReset()
    }
}

/// P5-T1 type-name decision (documented): the concrete type stays `ClaudeBridge`
/// so the Session consumer (CaptureSessionViewModel) has zero breakage; this
/// alias is the merge-target name. Full rename to `VisionBridgeClient` happens
/// in P6-T1 (owns the UI/Session consumers).
public typealias VisionBridgeClient = ClaudeBridge

public enum ClaudeBridgeError: LocalizedError {
    case notConnected
    case invalidResponse
    case serverError(statusCode: Int, message: String)

    public var errorDescription: String? {
        switch self {
        case .notConnected:
            return "Not connected to Vision Bridge"
        case .invalidResponse:
            return "Invalid response from server"
        case .serverError(let code, let message):
            return "Server error (\(code)): \(message)"
        }
    }
}

/// Schedules a retry closure after `delay` seconds (P5-T1 design requirement 3:
/// deterministic, injectable clock/scheduler seam). Production: main-queue
/// asyncAfter; tests inject a synchronous fake.
public typealias RetryScheduler = (@escaping () -> Void, TimeInterval) -> Void

fileprivate let mainQueueRetryScheduler: RetryScheduler = { work, delay in
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
}
