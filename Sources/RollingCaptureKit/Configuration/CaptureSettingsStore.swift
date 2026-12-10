import Foundation
import Security

// P5-T2 unified configuration store (master plan §8: "Ένα settings store
// αντί για δύο"). Replaces the two-store Vision Bridge layout (UserDefaults
// key "VisionBridgeConfig" + Keychain service with a personal handle) with ONE
// R0lling store following the app's existing settings pattern (single
// namespaced UserDefaults JSON key — cf. "r0lling.ai.settings" — plus
// Keychain-only secrets, cf. KeychainSecretStore).
//
// Storage seams (P5-T1 handoff item 7): token + settings access go through
// protocols so every path is testable on macOS without a real Keychain.
//
// F-KN-1 (threat model §5): the legacy Keychain service name carried a
// personal handle and is banned from this open-source tree (P13-T4 leak gate
// re-scans). The new service is neutral ("com.personal.r0lling.capture",
// matching bundle id com.personal.r0lling). The legacy Keychain item is NOT
// migrated: (a) the banned literal may not appear anywhere in Sources/Tests/,
// including migration code; (b) Vision Bridge is a separate app with its own
// Keychain access group, so cross-app reads were never possible — the old item
// is orphaned by design and may remain until OS cleanup (P13-T4 rescan).
// Token re-entry paths: pairing (P5-T3) or the Settings UI.

// MARK: - Storage seams

/// Non-secret settings persistence (UserDefaults in production; injectable fake in tests).
public protocol CaptureSettingsPersisting {
    func data(forKey key: String) -> Data?
    func set(_ data: Data?, forKey key: String)
    func removeObject(forKey key: String)
}

/// Secret persistence (Keychain in production; injectable fake in tests).
/// The channel token lives ONLY behind this seam — never in settings bytes.
public protocol CaptureSecretStoring {
    func save(_ token: String)
    func load() -> String
    func delete()
}

// MARK: - Production implementations

/// UserDefaults-backed settings persistence. `suiteName` allows isolated
/// suites (tests/previews); nil falls back to `.standard`.
final class UserDefaultsCaptureSettingsPersisting: CaptureSettingsPersisting {
    private let defaults: UserDefaults

    init(suiteName: String? = nil) {
        if let suiteName, let suite = UserDefaults(suiteName: suiteName) {
            defaults = suite
        } else {
            defaults = .standard
        }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func data(forKey key: String) -> Data? { defaults.data(forKey: key) }
    func set(_ data: Data?, forKey key: String) { defaults.set(data, forKey: key) }
    func removeObject(forKey key: String) { defaults.removeObject(forKey: key) }
}

/// Keychain-backed secret store. F-KN-1: neutral service name (no personal
/// handle); account name unchanged from the legacy layout.
final class KeychainCaptureSecretStore: CaptureSecretStoring {
    static let serviceName = "com.personal.r0lling.capture"
    static let accountName = "channelToken"

    private static func query() -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: accountName,
        ]
    }

    /// Saves the token; an empty token deletes the item (legacy semantics).
    func save(_ token: String) {
        SecItemDelete(Self.query() as CFDictionary)
        guard !token.isEmpty, let data = token.data(using: .utf8) else { return }
        var attrs = Self.query()
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }

    func load() -> String {
        var query = Self.query()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data,
              let token = String(data: data, encoding: .utf8) else {
            return ""
        }
        return token
    }

    func delete() {
        SecItemDelete(Self.query() as CFDictionary)
    }
}

// MARK: - Gateway validation (invalid URL rejection contract)

/// Outcome of gateway host/port validation. The reason string is UI-safe:
/// it must never contain the token or any secret material.
public enum CaptureGatewayValidation: Equatable {
    case valid(host: String, port: Int)
    case invalid(reason: String)
}

/// Policy for capture-gateway values. Consistent with the pinned URL-building
/// characterization tests: scheme/port/path are stripped from URL-ish host
/// strings, non-loopback hosts remain valid, empty/whitespace hosts fall back
/// to loopback. Rejections: out-of-range ports, malformed hostnames (interior
/// whitespace/control characters/unsupported spellings). IPv6 literals are a
/// documented unsupported limitation (no existing test pins them; the default
/// is IPv4 loopback).
public enum CaptureGatewayPolicy {
    public static let defaultHost = "127.0.0.1"
    public static let defaultPort = 18790

    private static let minPort = 1
    private static let maxPort = 65535

    public static func validate(host: String, port: Int) -> CaptureGatewayValidation {
        guard port >= minPort, port <= maxPort else {
            return .invalid(reason: "Gateway port must be between \(minPort) and \(maxPort).")
        }
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .valid(host: defaultHost, port: port)
        }
        let sanitized = ClaudeConfig.sanitizedHostString(from: trimmed)
        guard isSupportedHostname(sanitized) else {
            return .invalid(reason: "Gateway host is not a valid hostname or IP address.")
        }
        return .valid(host: sanitized, port: port)
    }

    /// Host-only validation (port forced to a known-valid value). Used by the
    /// migration for per-field fallback.
    static func validatedHost(_ raw: String) -> String {
        if case .valid(let host, _) = validate(host: raw, port: defaultPort) { return host }
        return defaultHost
    }

    /// Port-only validation (host forced to a known-valid value).
    static func validatedPort(_ raw: Int) -> Int {
        if case .valid(_, let port) = validate(host: defaultHost, port: raw) { return port }
        return defaultPort
    }

    private static func isSupportedHostname(_ candidate: String) -> Bool {
        guard !candidate.isEmpty else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        guard candidate.rangeOfCharacter(from: allowed.inverted) == nil else { return false }
        if candidate.hasPrefix(".") || candidate.hasSuffix(".") || candidate.hasPrefix("-") || candidate.hasSuffix("-") {
            return false
        }
        if candidate.contains("..") { return false }
        return true
    }
}

// MARK: - Store errors & migration outcome

public enum CaptureConfigStoreError: Error, LocalizedError {
    /// Gateway host/port rejected by `CaptureGatewayPolicy`. The reason is
    /// UI-safe and never contains the token.
    case invalidGateway(reason: String)

    public var errorDescription: String? {
        switch self {
        case .invalidGateway(let reason): return reason
        }
    }
}

/// Result of one `migrateLegacyIfNeeded()` pass. Carries no config data (and
/// therefore no token) so it is safe to log/display.
public enum CaptureConfigMigrationOutcome: Equatable {
    /// Legacy Vision Bridge payload found and converted into the unified store.
    case migrated
    /// Migration flag present — no-op (idempotent second run).
    case alreadyMigrated
    /// No legacy payload (or corrupt/unusable); flag marked complete.
    case nothingToMigrate
}

// MARK: - Unified store

/// ONE settings store for capture configuration (master plan §8 P5-T2).
///
/// Layout (matches R0lling's existing settings pattern):
/// - non-secret fields: JSON under `r0lling.capture.settings` (UserDefaults)
/// - channel token: Keychain only, via `CaptureSecretStoring`
///
/// Migration from the legacy layout (UserDefaults key "VisionBridgeConfig") is
/// idempotent: a flag marks the pass complete; a second run is a no-op even if
/// the legacy key reappears. The legacy token was never part of the UserDefaults
/// payload (CodingKeys excluded it) and its old Keychain item is orphaned by the
/// F-KN-1 rename — see file header.
public struct CaptureConfigStore {
    /// Namespaced non-secret settings key (cf. "r0lling.ai.settings").
    public static let settingsDefaultsKey = "r0lling.capture.settings"
    /// Marks a completed migration pass (idempotency flag).
    static let migrationFlagKey = "r0lling.capture.migrated.v1"
    /// Legacy Vision Bridge UserDefaults key (migration source only).
    static let legacySettingsDefaultsKey = "VisionBridgeConfig"

    /// Test-only override seam (internal). Production code paths use
    /// `CaptureConfigStore()` defaults; tests inject fakes. Never set in app code.
    static var testOverride: CaptureConfigStore?

    private let persisting: any CaptureSettingsPersisting
    private let secrets: any CaptureSecretStoring

    /// Injectable seams (tests/previews pass fakes).
    public init(persisting: any CaptureSettingsPersisting, secrets: any CaptureSecretStoring) {
        self.persisting = persisting
        self.secrets = secrets
    }

    /// Production store: UserDefaults.standard + neutral-service Keychain
    /// (F-KN-1 rename; the internal implementations are referenced here in the
    /// body, which keeps them out of the public API surface).
    public init() {
        self.init(persisting: UserDefaultsCaptureSettingsPersisting(), secrets: KeychainCaptureSecretStore())
    }

    /// Store used by `ClaudeConfig.load()/save()` so existing consumers
    /// (VisionBridgeClient, CaptureSessionViewModel) get the unified store
    /// without source changes.
    static var shared: CaptureConfigStore { testOverride ?? CaptureConfigStore() }

    /// Loads the unified config (running the flag-guarded migration first) and
    /// injects the token from the secrets seam.
    public func load() -> ClaudeConfig {
        migrateLegacyIfNeeded()
        return loadStored()
    }

    /// Strict save: validates the gateway and throws on invalid values.
    /// Persists the normalized host; the token goes to the secrets seam only.
    public func save(_ config: ClaudeConfig) throws {
        switch CaptureGatewayPolicy.validate(host: config.gatewayHost, port: config.gatewayPort) {
        case .valid(let host, let port):
            var stored = config
            stored.gatewayHost = host
            stored.gatewayPort = port
            persistStored(stored)
        case .invalid(let reason):
            throw CaptureConfigStoreError.invalidGateway(reason: reason)
        }
    }

    /// Best-effort save (backstop for `ClaudeConfig.save()`, which cannot
    /// throw): invalid gateway fields are replaced with defaults so the store
    /// never holds an invalid URL. The UI path validates up front and uses
    /// `save(_:)` to surface errors.
    public func saveBestEffort(_ config: ClaudeConfig) {
        var stored = config
        stored.gatewayHost = CaptureGatewayPolicy.validatedHost(config.gatewayHost)
        stored.gatewayPort = CaptureGatewayPolicy.validatedPort(config.gatewayPort)
        persistStored(stored)
    }

    /// Idempotent migration from the legacy Vision Bridge layout.
    @discardableResult
    public func migrateLegacyIfNeeded() -> CaptureConfigMigrationOutcome {
        guard persisting.data(forKey: Self.migrationFlagKey) == nil else {
            return .alreadyMigrated
        }
        guard let legacyData = persisting.data(forKey: Self.legacySettingsDefaultsKey),
              var legacy = try? JSONDecoder().decode(ClaudeConfig.self, from: legacyData) else {
            // No (usable) legacy payload: mark the pass complete and clean up
            // any garbage under the legacy key.
            persisting.set(Data("1".utf8), forKey: Self.migrationFlagKey)
            persisting.removeObject(forKey: Self.legacySettingsDefaultsKey)
            return .nothingToMigrate
        }

        // Per-field validation: a rejected field falls back to its default
        // independently (valid host + invalid port keeps the host).
        legacy.gatewayHost = CaptureGatewayPolicy.validatedHost(legacy.gatewayHost)
        legacy.gatewayPort = CaptureGatewayPolicy.validatedPort(legacy.gatewayPort)
        // The token never lives in UserDefaults (CodingKeys exclude it); the
        // old Keychain item is orphaned by the F-KN-1 rename (file header).
        // Migration deliberately does NOT touch the secrets seam.
        legacy.channelToken = ""

        if let data = try? JSONEncoder().encode(legacy) {
            persisting.set(data, forKey: Self.settingsDefaultsKey)
        }
        persisting.set(Data("1".utf8), forKey: Self.migrationFlagKey)
        persisting.removeObject(forKey: Self.legacySettingsDefaultsKey)
        return .migrated
    }

    private func loadStored() -> ClaudeConfig {
        guard let data = persisting.data(forKey: Self.settingsDefaultsKey),
              var config = try? JSONDecoder().decode(ClaudeConfig.self, from: data) else {
            var fallback = ClaudeConfig()
            fallback.channelToken = secrets.load()
            return fallback
        }
        config.channelToken = secrets.load()
        return config
    }

    private func persistStored(_ config: ClaudeConfig) {
        // Token → secrets seam ONLY (Keychain in production). The UserDefaults
        // payload excludes channelToken via ClaudeConfig.CodingKeys, so the
        // token can never reach plain-text settings storage.
        secrets.save(config.channelToken)
        if let data = try? JSONEncoder().encode(config) {
            persisting.set(data, forKey: Self.settingsDefaultsKey)
        }
    }
}