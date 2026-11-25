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
public class ClaudeBridge: NSObject, ObservableObject, URLSessionWebSocketDelegate {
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

    private var webSocket: URLSessionWebSocketTask?
    private var urlSession: URLSession?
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
    private var reconnectWorkItem: DispatchWorkItem?

    public init(config: ClaudeConfig) {
        self.config = config
        super.init()
        startNetworkMonitor()
    }

    deinit {
        pathMonitor.cancel()
        pingTimer?.invalidate()
        reconnectWorkItem?.cancel()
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
                    self.reconnectAttempts = 0
                    self.reconnectWorkItem?.cancel()
                    self.reconnectWorkItem = nil
                    // Force fresh socket over the new route (handles Wi-Fi -> 5G Tailscale handover cleanly)
                    self.connectWebSocket(isRetry: false)
                }
            }
        }
        pathMonitor.start(queue: pathMonitorQueue)
    }

    public func ensureConnectedOnForeground() {
        guard !isManualDisconnect else { return }
        if !isConnected {
            reconnectAttempts = 0
            connectWebSocket(isRetry: false)
        } else if let ws = webSocket {
            // Immediately probe socket liveness after background wake
            ws.sendPing { [weak self] error in
                if let error {
                    print("[Bridge] Foreground ping failed: \(error.localizedDescription)")
                    DispatchQueue.main.async {
                        self?.handleDeadSocket(for: ws, reason: "Reconnecting after wake...")
                    }
                }
            }
        }
    }

    public func updateConfig(_ config: ClaudeConfig) {
        self.config = config
    }

    // MARK: - Channel Mode (WebSocket)

    public func connectWebSocket(isRetry: Bool = false) {
        isManualDisconnect = false
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        if !isRetry {
            reconnectAttempts = 0
        }

        // Detach old socket/session BEFORE cancelling so its stale receive/close callbacks are ignored
        pingTimer?.invalidate()
        pingTimer = nil
        let oldSocket = webSocket
        let oldSession = urlSession
        webSocket = nil
        urlSession = nil
        oldSocket?.cancel(with: .goingAway, reason: nil)
        oldSession?.invalidateAndCancel()

        let wsURL = config.wsURL
        print("[Bridge] Connecting WebSocket to \(wsURL.host ?? "?"):\(wsURL.port ?? 0)\(wsURL.path)")

        let session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
        self.urlSession = session
        var request = URLRequest(url: wsURL)
        if !config.channelToken.isEmpty {
            request.setValue("Bearer \(config.channelToken)", forHTTPHeaderField: "Authorization")
        }
        let task = session.webSocketTask(with: request)
        self.webSocket = task
        task.resume()
        receiveMessage(for: task)
    }

    public func disconnect() {
        isManualDisconnect = true
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        pingTimer?.invalidate()
        pingTimer = nil
        let oldSocket = webSocket
        let oldSession = urlSession
        webSocket = nil
        urlSession = nil
        oldSocket?.cancel(with: .goingAway, reason: nil)
        oldSession?.invalidateAndCancel()
        isConnected = false
        onDisconnect?()
    }

    private func receiveMessage(for task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                guard task === self.webSocket else { return }
                switch message {
                case .string(let text):
                    self.handleWebSocketMessage(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        self.handleWebSocketMessage(text)
                    }
                @unknown default:
                    break
                }
                self.receiveMessage(for: task)
            case .failure(let error):
                DispatchQueue.main.async {
                    // Ignore cancellation errors from superseded or manually closed sockets
                    guard task === self.webSocket, !self.isManualDisconnect else { return }
                    print("[Bridge] WebSocket receive error: \(error.localizedDescription)")
                    let wasConnected = self.isConnected
                    self.isConnected = false
                    self.webSocket = nil
                    if wasConnected {
                        self.onDisconnect?()
                    }
                    self.onError?("Connection lost: \(error.localizedDescription)")
                    self.attemptReconnect()
                }
            }
        }
    }

    private func handleWebSocketMessage(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch type {
            case "status":
                let status = json["status"] as? String ?? ""
                print("[Bridge] Status: \(status)")
                if status == "connected" {
                    self.isConnected = true
                    self.reconnectAttempts = 0
                    self.reconnectWorkItem?.cancel()
                    self.reconnectWorkItem = nil
                    self.startPingTimer()
                }
                self.onStatus?(status)

            case "transcript":
                let spoken = json["text"] as? String ?? ""
                if !spoken.isEmpty {
                    self.onTranscript?(spoken)
                }

            case "reply":
                let replyText = json["text"] as? String ?? ""
                let audioUrl = json["audio_url"] as? String
                let fullAudioUrl: String?
                if let audioPath = audioUrl, !audioPath.isEmpty {
                    fullAudioUrl = self.config.baseURL.absoluteString + audioPath
                } else {
                    fullAudioUrl = nil
                }
                print("[Bridge] Reply: \(replyText.prefix(80))...")
                self.onReply?(replyText, fullAudioUrl)

            case "thinking":
                let thinkText = json["text"] as? String ?? ""
                self.onThinking?(thinkText)

            default:
                break
            }
        }
    }

    // MARK: - Send Messages

    public func sendMessage(text: String, image: Data? = nil, source: String = "iphone", onFailure: ((Error) -> Void)? = nil) {
        guard mode == .channel else {
            Task { try? await chatREST(text: text, images: image.map { [$0] } ?? []) }
            return
        }

        guard let ws = webSocket, isConnected else {
            let err = ClaudeBridgeError.notConnected
            onError?(err.localizedDescription)
            onFailure?(err)
            return
        }

        var payload: [String: Any] = [
            "id": "ios-\(Date().timeIntervalSince1970)",
            "text": text,
            "source": source,
        ]
        if let imageData = image {
            payload["image"] = imageData.base64EncodedString()
        }

        guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
              let jsonString = String(data: jsonData, encoding: .utf8) else { return }

        ws.send(.string(jsonString)) { [weak self] error in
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
        let payload: [String: Any] = ["type": "cancel", "source": source]
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let str = String(data: data, encoding: .utf8) {
            webSocket?.send(.string(str)) { _ in }
        }
    }

    public func sendReset(source: String? = nil) {
        var payload: [String: Any] = ["type": "reset"]
        if let source { payload["source"] = source }
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let str = String(data: data, encoding: .utf8) {
            webSocket?.send(.string(str)) { _ in }
        }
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

        var body = Data()
        let fields: [(String, String)] = [
            ("id", "ios-\(Date().timeIntervalSince1970)"),
            ("text", text),
            ("source", source),
        ]
        for (key, value) in fields {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"image\"; filename=\"frame.jpg\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(image)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        request.httpBody = body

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

        var body = Data()
        let fields: [(String, String)] = [
            ("id", "ios-audio-\(Date().timeIntervalSince1970)"),
            ("source", source),
            ("language", language),
        ]
        for (key, value) in fields {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"audio\"; filename=\"utterance.wav\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(audio)
        body.append("\r\n".data(using: .utf8)!)

        if let image {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"image\"; filename=\"frame.jpg\"\r\n".data(using: .utf8)!)
            body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
            body.append(image)
            body.append("\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)

        request.httpBody = body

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

    private func handleDeadSocket(for task: URLSessionWebSocketTask, reason: String?) {
        guard task === self.webSocket, !self.isManualDisconnect else { return }
        pingTimer?.invalidate()
        pingTimer = nil
        let wasConnected = self.isConnected
        self.isConnected = false
        self.webSocket = nil
        task.cancel(with: .abnormalClosure, reason: nil)
        if wasConnected {
            self.onDisconnect?()
        }
        if let reason {
            self.onError?(reason)
        }
        self.attemptReconnect()
    }

    private func attemptReconnect() {
        guard !isManualDisconnect else { return }
        guard reconnectWorkItem == nil else { return } // Deduplicate parallel failure + didCloseWith triggers
        guard networkSatisfied else {
            print("[Bridge] Network offline — pausing reconnect until connectivity returns")
            return
        }
        reconnectAttempts += 1
        // Capped exponential backoff: 2s, 4s, 8s, 15s, 30s (never gives up permanently on mobile/elevator drops)
        let schedule: [Double] = [2.0, 4.0, 8.0, 15.0, 30.0]
        let delay = schedule[min(reconnectAttempts - 1, schedule.count - 1)]
        if reconnectAttempts == 5 {
            onError?("Reconnecting to Vision Bridge... Check host/Tailscale if outside home.")
        }
        print("[Bridge] Reconnecting in \(delay)s (attempt \(reconnectAttempts))")
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isManualDisconnect else { return }
            self.reconnectWorkItem = nil
            self.connectWebSocket(isRetry: true)
        }
        reconnectWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func startPingTimer() {
        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            guard let self, let ws = self.webSocket else { return }
            ws.sendPing { [weak self] error in
                if let error {
                    print("[Bridge] Ping failed: \(error.localizedDescription)")
                    DispatchQueue.main.async {
                        self?.handleDeadSocket(for: ws, reason: "Connection stalled — reconnecting...")
                    }
                }
            }
        }
    }

    // MARK: - URLSessionWebSocketDelegate

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol proto: String?) {
        print("[Bridge] WebSocket opened")
    }

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        print("[Bridge] WebSocket closed: \(closeCode)")
        DispatchQueue.main.async { [weak self] in
            guard let self, webSocketTask === self.webSocket, !self.isManualDisconnect else { return }
            let wasConnected = self.isConnected
            self.isConnected = false
            self.webSocket = nil
            if wasConnected {
                self.onDisconnect?()
            }
            self.attemptReconnect()
        }
    }

    public func resetConversation() {
        conversationId = nil
        sendReset()
    }
}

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
