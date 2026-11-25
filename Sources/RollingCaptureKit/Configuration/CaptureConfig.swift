import Foundation
import Security

private enum TokenKeychain {
    private static let service = "com.johnak.visionbridge"
    private static let account = "channelToken"

    static func save(_ token: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        guard !token.isEmpty, let data = token.data(using: .utf8) else { return }
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }

    static func load() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data,
              let token = String(data: data, encoding: .utf8) else {
            return ""
        }
        return token
    }
}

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
        channelToken = TokenKeychain.load()
    }

    private var sanitizedHost: String {
        let trimmed = gatewayHost.trimmingCharacters(in: .whitespacesAndNewlines)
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

    // MARK: - Persistence (Non-secret settings in UserDefaults, Bearer token in Keychain)

    private static let storageKey = "VisionBridgeConfig"

    public func save() {
        TokenKeychain.save(channelToken)
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    public static func load() -> ClaudeConfig {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              var config = try? JSONDecoder().decode(ClaudeConfig.self, from: data) else {
            var fallback = ClaudeConfig()
            fallback.channelToken = TokenKeychain.load()
            return fallback
        }
        config.channelToken = TokenKeychain.load()
        return config
    }
}
