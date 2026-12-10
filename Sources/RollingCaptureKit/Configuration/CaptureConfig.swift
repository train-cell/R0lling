import Foundation

// P5-T2: the legacy TokenKeychain (Keychain service carrying a personal handle
// — F-KN-1 finding) is REMOVED. Token + settings persistence now live in
// the unified CaptureConfigStore (CaptureSettingsStore.swift): neutral Keychain
// service "com.personal.r0lling.capture", namespaced UserDefaults JSON key, and
// injectable storage seams. The old Keychain item is orphaned by the rename
// (Vision Bridge is a separate app with its own access group — cross-app reads
// were never possible; see the store file header).

public struct VisionModelOption: Identifiable, Hashable {
    public let id: String
    public let label: String
    public let detail: String

    public static let all: [VisionModelOption] = [
        VisionModelOption(id: "qwen4-fast", label: "Qwen4 35B Fast", detail: "No thinking · already loaded · ~1.5s"),
        VisionModelOption(id: "qwen4", label: "Qwen4 35B Deep (1M)", detail: "Hermes default · deep reasoning"),
        VisionModelOption(id: "sage-fast", label: "Sage A1.5 Q8 Fast", detail: "80 tok/s VLM · no thinking"),
        VisionModelOption(id: "sage", label: "Sage A1.5 Q8 Think", detail: "80 tok/s VLM · with reasoning"),
        VisionModelOption(id: "daisyrose-fast", label: "DaisyRose 27B Fast", detail: "22.6 GiB · fits beside Qwen4"),
    ]
}

public struct ClaudeConfig: Codable {
    public var gatewayHost: String = "127.0.0.1"
    public var gatewayPort: Int = 18790
    public var useHTTPS: Bool = false
    public var modelProfile: String = "qwen4-fast"
    public var ttsMode: String = "chatterbox" // "chatterbox" | "ios"
    public var videoFrameInterval: TimeInterval = 1.0
    public var videoJPEGQuality: Double = 0.72
    public var speechPauseThreshold: TimeInterval = 1.4
    public var channelToken: String = ""
    public var useLocalServerSTT: Bool = true
    public var sttLocale: String = "el-GR"

    enum CodingKeys: String, CodingKey {
        case gatewayHost, gatewayPort, useHTTPS, modelProfile, ttsMode
        case videoFrameInterval, videoJPEGQuality, speechPauseThreshold
        case useLocalServerSTT, sttLocale
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        gatewayHost = try c.decodeIfPresent(String.self, forKey: .gatewayHost) ?? "127.0.0.1"
        gatewayPort = try c.decodeIfPresent(Int.self, forKey: .gatewayPort) ?? 18790
        useHTTPS = try c.decodeIfPresent(Bool.self, forKey: .useHTTPS) ?? false
        modelProfile = try c.decodeIfPresent(String.self, forKey: .modelProfile) ?? "qwen4-fast"
        ttsMode = try c.decodeIfPresent(String.self, forKey: .ttsMode) ?? "chatterbox"
        videoFrameInterval = try c.decodeIfPresent(TimeInterval.self, forKey: .videoFrameInterval) ?? 1.0
        videoJPEGQuality = try c.decodeIfPresent(Double.self, forKey: .videoJPEGQuality) ?? 0.72
        speechPauseThreshold = try c.decodeIfPresent(TimeInterval.self, forKey: .speechPauseThreshold) ?? 1.4
        useLocalServerSTT = try c.decodeIfPresent(Bool.self, forKey: .useLocalServerSTT) ?? true
        sttLocale = try c.decodeIfPresent(String.self, forKey: .sttLocale) ?? "el-GR"
        // P5-T2: decoding is pure — the token is injected by the store's
        // load path (secrets seam), never read from Keychain during decode.
        channelToken = ""
    }

    private var sanitizedHost: String {
        Self.sanitizedHostString(from: gatewayHost)
    }

    /// P5-T2 refactor (behavior-preserving): host sanitization extracted so the
    /// gateway policy can reuse the exact pinned logic. Strips scheme, port and
    /// path from a URL-ish host string; falls back to loopback.
    static func sanitizedHostString(from rawHost: String) -> String {
        let trimmed = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "127.0.0.1" }
        let candidate = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        if let comps = URLComponents(string: candidate), let host = comps.host, !host.isEmpty {
            return host
        }
        let cleaned = trimmed
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "ws://", with: "")
            .replacingOccurrences(of: "wss://", with: "")
            .split(separator: "/").first.map(String.init) ?? trimmed
        let hostOnly = cleaned.split(separator: ":").first.map(String.init) ?? cleaned
        return hostOnly.isEmpty ? "127.0.0.1" : hostOnly
    }

    /// Automatically enables TLS for Tailscale MagicDNS (*.ts.net), port 443, or explicit toggle.
    public var effectiveUseTLS: Bool {
        useHTTPS || gatewayPort == 443 || sanitizedHost.lowercased().hasSuffix(".ts.net")
    }

    public var baseURL: URL {
        var comps = URLComponents()
        let tls = effectiveUseTLS
        comps.scheme = tls ? "https" : "http"
        comps.host = sanitizedHost
        if !(tls && gatewayPort == 443) && !(!tls && gatewayPort == 80) {
            comps.port = gatewayPort
        }
        return comps.url ?? URL(string: "http://127.0.0.1:18790")!
    }

    public var wsURL: URL {
        var comps = URLComponents()
        let tls = effectiveUseTLS
        comps.scheme = tls ? "wss" : "ws"
        comps.host = sanitizedHost
        if !(tls && gatewayPort == 443) && !(!tls && gatewayPort == 80) {
            comps.port = gatewayPort
        }
        comps.path = "/ws"
        return comps.url ?? URL(string: "ws://127.0.0.1:18790/ws")!
    }

    public var chatURL: URL { baseURL.appendingPathComponent("chat") }
    public var healthURL: URL { baseURL.appendingPathComponent("health") }
    public var activityURL: URL { baseURL.appendingPathComponent("activity") }
    public var configAudioURL: URL { baseURL.appendingPathComponent("config").appendingPathComponent("audio") }
    public var configModelURL: URL { baseURL.appendingPathComponent("config").appendingPathComponent("model") }
    public var hermesInfoURL: URL { baseURL.appendingPathComponent("hermes").appendingPathComponent("info") }
    public var toolsURL: URL { baseURL.appendingPathComponent("tools") }
    public var uploadURL: URL { baseURL.appendingPathComponent("upload") }
    public var transcribeURL: URL { baseURL.appendingPathComponent("transcribe") }

    // MARK: - Persistence (P5-T2: unified store — non-secret settings in the
    // namespaced UserDefaults key, Bearer token Keychain-only via the secrets
    // seam; legacy "VisionBridgeConfig" key is migrated once, idempotently)

    public func save() {
        // Best-effort backstop (cannot throw; consumers call this from didSet):
        // invalid gateway fields fall back to defaults inside the store.
        CaptureConfigStore.shared.saveBestEffort(self)
    }

    public static func load() -> ClaudeConfig {
        CaptureConfigStore.shared.load()
    }
}
