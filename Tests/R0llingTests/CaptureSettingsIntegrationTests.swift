import XCTest
@testable import R0lling
import RollingCaptureKit

// P6-T2 settings-consolidation integration tests (master plan §8: "Red: settings
// persistence tests. Green."). These pin the merged SettingsView capture-settings
// contract end-to-end through the ONE unified store (CaptureConfigStore, P5-T2):
// every contract setting round-trips (gateway host/port/token, STT/TTS mode,
// frame interval/quality, pause threshold, model profile, TLS), invalid values are
// rejected and never persisted, defaults are sane, and the channel token travels
// ONLY through the secrets seam (R7 — settings bytes are scanned for leaks).
//
// The form-validation seam under test (`CaptureSettingsForm`, internal to the R0lling
// module) is what SettingsView calls before/while saving; ranges mirror the Vision
// Bridge oracle sliders (SettingsView.swift 0.5–5.0 / 0.1–1.0 / 0.6–3.0). Gateway
// host/port rejection is pinned at the store level (strict `save(_:)` throws); the
// form helper covers the fields the store does NOT validate.
//
// No real Keychain / UserDefaults.standard for the store tests: in-memory fakes via
// the public storage-protocol seam (P5-T1 handoff item 7 pattern, cf.
// ConfigMigrationTests.swift). Token values are obviously-fake test constants (R7).

// MARK: - Storage-protocol fakes (no real Keychain / no UserDefaults.standard)

/// In-memory fake for the non-secret settings seam; keeps every persisted byte
/// so leak scans can prove the token never reaches plain-text storage.
final class FakeCaptureSettingsPersisting: CaptureSettingsPersisting {
    private var storage: [String: Data] = [:]

    func data(forKey key: String) -> Data? { storage[key] }
    func set(_ data: Data?, forKey key: String) { storage[key] = data }
    func removeObject(forKey key: String) { storage[key] = nil }

    /// All persisted settings bytes as text — scanned for token material (R7).
    func allPersistedText() -> String {
        storage.values.compactMap { String(data: $0, encoding: .utf8) }.joined(separator: "\n")
    }
}

/// In-memory fake for the secret (token) seam — stands in for Keychain.
final class FakeCaptureSecrets: CaptureSecretStoring {
    private var token = ""
    func save(_ token: String) { self.token = token }
    func load() -> String { token }
    func delete() { token = "" }
}

// MARK: - Integration tests

@MainActor
final class CaptureSettingsIntegrationTests: XCTestCase {

    private var persisting: FakeCaptureSettingsPersisting!
    private var secrets: FakeCaptureSecrets!
    private var store: CaptureConfigStore!

    override func setUp() {
        super.setUp()
        persisting = FakeCaptureSettingsPersisting()
        secrets = FakeCaptureSecrets()
        store = CaptureConfigStore(persisting: persisting, secrets: secrets)
        Self.clearModeManagerPersistence()
    }

    override func tearDown() {
        persisting = nil
        secrets = nil
        store = nil
        Self.clearModeManagerPersistence()
        super.tearDown()
    }

    // MARK: Defaults sane (contract: "defaults sane")

    func testFreshStoreDefaultsAreSane() {
        let config = store.load()
        XCTAssertEqual(config.gatewayHost, "127.0.0.1")
        XCTAssertEqual(config.gatewayPort, 18790)
        XCTAssertFalse(config.useHTTPS)
        XCTAssertEqual(config.modelProfile, "qwen4-fast")
        XCTAssertEqual(config.ttsMode, "chatterbox")
        XCTAssertEqual(config.videoFrameInterval, 1.0, accuracy: 0.0001)
        XCTAssertEqual(config.videoJPEGQuality, 0.72, accuracy: 0.0001)
        XCTAssertEqual(config.speechPauseThreshold, 1.4, accuracy: 0.0001)
        XCTAssertTrue(config.useLocalServerSTT)
        XCTAssertEqual(config.sttLocale, "el-GR")
        XCTAssertEqual(config.channelToken, "")
    }

    // MARK: Round-trip — every contract setting persists through the ONE store

    func testGatewayHostPortRoundTripThroughStore() throws {
        var config = ClaudeConfig()
        config.gatewayHost = "192.168.1.50"
        config.gatewayPort = 8443
        try store.save(config)

        let loaded = store.load()
        XCTAssertEqual(loaded.gatewayHost, "192.168.1.50")
        XCTAssertEqual(loaded.gatewayPort, 8443)
    }

    func testSTTSettingsRoundTrip() throws {
        var config = ClaudeConfig()
        config.useLocalServerSTT = false
        config.sttLocale = "en-US"
        try store.save(config)

        let loaded = store.load()
        XCTAssertFalse(loaded.useLocalServerSTT)
        XCTAssertEqual(loaded.sttLocale, "en-US")
    }

    func testTTSModeRoundTrip() throws {
        var config = ClaudeConfig()
        config.ttsMode = "ios"
        try store.save(config)
        XCTAssertEqual(store.load().ttsMode, "ios")
    }

    func testFrameIntervalAndQualityRoundTrip() throws {
        var config = ClaudeConfig()
        config.videoFrameInterval = 2.5
        config.videoJPEGQuality = 0.9
        try store.save(config)

        let loaded = store.load()
        XCTAssertEqual(loaded.videoFrameInterval, 2.5, accuracy: 0.0001)
        XCTAssertEqual(loaded.videoJPEGQuality, 0.9, accuracy: 0.0001)
    }

    func testPauseThresholdRoundTrip() throws {
        var config = ClaudeConfig()
        config.speechPauseThreshold = 2.0
        try store.save(config)
        XCTAssertEqual(store.load().speechPauseThreshold, 2.0, accuracy: 0.0001)
    }

    func testModelProfileRoundTrip() throws {
        var config = ClaudeConfig()
        config.modelProfile = "sage"
        try store.save(config)
        XCTAssertEqual(store.load().modelProfile, "sage")
    }

    func testTLSSettingRoundTrip() throws {
        var config = ClaudeConfig()
        config.useHTTPS = true
        try store.save(config)
        XCTAssertTrue(store.load().useHTTPS)
    }

    // MARK: Token isolation (R7 — Keychain-only via the secrets seam)

    func testTokenRoundTripsOnlyThroughSecretsSeam() throws {
        let fakeToken = "fake-test-token-do-not-leak"
        var config = ClaudeConfig()
        config.channelToken = fakeToken
        try store.save(config)

        // Token comes back through load() …
        XCTAssertEqual(store.load().channelToken, fakeToken)
        // … but NEVER in the plain-text settings bytes.
        XCTAssertFalse(
            persisting.allPersistedText().contains(fakeToken),
            "The channel token must never reach UserDefaults settings bytes (R7)."
        )
    }

    // MARK: Invalid values rejected — store level (gateway)

    func testInvalidGatewayRejectedAndNotPersisted() throws {
        // Seed a known-good config first.
        var seeded = ClaudeConfig()
        seeded.gatewayHost = "10.0.0.9"
        seeded.gatewayPort = 18790
        try store.save(seeded)

        // Out-of-range port → strict save throws; nothing changes.
        var badPort = seeded
        badPort.gatewayPort = 0
        XCTAssertThrowsError(try store.save(badPort))
        var tooBig = seeded
        tooBig.gatewayPort = 70000
        XCTAssertThrowsError(try store.save(tooBig))

        // Malformed host (interior whitespace) → throws.
        var badHost = seeded
        badHost.gatewayHost = "bad host!"
        XCTAssertThrowsError(try store.save(badHost))

        // The store still holds the seeded values (rejection = no partial write).
        let loaded = store.load()
        XCTAssertEqual(loaded.gatewayHost, "10.0.0.9")
        XCTAssertEqual(loaded.gatewayPort, 18790)
    }

    // MARK: Invalid values rejected — form-validation seam (new contract fields)

    func testFormValidationRejectsOutOfRangeFrameValues() {
        var config = ClaudeConfig()
        config.videoFrameInterval = 0.4 // below oracle slider min 0.5
        XCTAssertNotNil(CaptureSettingsForm.validationError(for: config))
        config.videoFrameInterval = 5.1 // above oracle slider max 5.0
        XCTAssertNotNil(CaptureSettingsForm.validationError(for: config))

        config.videoFrameInterval = 1.0
        config.videoJPEGQuality = 0.05 // below oracle slider min 0.1
        XCTAssertNotNil(CaptureSettingsForm.validationError(for: config))
        config.videoJPEGQuality = 1.5 // above oracle slider max 1.0
        XCTAssertNotNil(CaptureSettingsForm.validationError(for: config))

        config.videoJPEGQuality = 0.72
        config.speechPauseThreshold = 0.5 // below oracle slider min 0.6
        XCTAssertNotNil(CaptureSettingsForm.validationError(for: config))
        config.speechPauseThreshold = 3.5 // above oracle slider max 3.0
        XCTAssertNotNil(CaptureSettingsForm.validationError(for: config))
    }

    func testFormValidationRejectsUnknownEnumValues() {
        var config = ClaudeConfig()
        config.sttLocale = "fr-FR" // not el-GR / en-US
        XCTAssertNotNil(CaptureSettingsForm.validationError(for: config))

        config.sttLocale = "el-GR"
        config.ttsMode = "google" // not chatterbox / ios
        XCTAssertNotNil(CaptureSettingsForm.validationError(for: config))

        config.ttsMode = "chatterbox"
        config.modelProfile = "gpt-4" // not a VisionModelOption id
        XCTAssertNotNil(CaptureSettingsForm.validationError(for: config))
    }

    func testFormValidationAcceptsOracleBoundaryValues() {
        var config = ClaudeConfig()
        config.videoFrameInterval = 0.5
        config.videoJPEGQuality = 1.0
        config.speechPauseThreshold = 3.0
        XCTAssertNil(CaptureSettingsForm.validationError(for: config))

        config.videoFrameInterval = 5.0
        config.videoJPEGQuality = 0.1
        config.speechPauseThreshold = 0.6
        XCTAssertNil(CaptureSettingsForm.validationError(for: config))

        config.sttLocale = "en-US"
        config.ttsMode = "ios"
        config.modelProfile = "daisyrose-fast"
        XCTAssertNil(CaptureSettingsForm.validationError(for: config))
    }

    // MARK: TLS toggle parity (oracle serverSection binding behaviour)

    func testTLSToggleMovesDefaultPortTo443AndBack() {
        // Enabling TLS on the default port moves to 443.
        let on = CaptureSettingsForm.tlsToggle(useHTTPS: false, port: 18790, turningOn: true)
        XCTAssertTrue(on.useHTTPS)
        XCTAssertEqual(on.port, 443)

        // Disabling TLS on 443 moves back to the default port.
        let off = CaptureSettingsForm.tlsToggle(useHTTPS: true, port: 443, turningOn: false)
        XCTAssertFalse(off.useHTTPS)
        XCTAssertEqual(off.port, 18790)

        // Non-default ports are never swapped.
        let kept = CaptureSettingsForm.tlsToggle(useHTTPS: false, port: 8080, turningOn: true)
        XCTAssertTrue(kept.useHTTPS)
        XCTAssertEqual(kept.port, 8080)
    }

    func testEffectiveTLSMirrorsConfigRule() {
        // Explicit flag, port 443, or *.ts.net host all imply effective TLS.
        XCTAssertTrue(CaptureSettingsForm.effectiveTLS(useHTTPS: true, port: 8080, host: "gateway.local"))
        XCTAssertTrue(CaptureSettingsForm.effectiveTLS(useHTTPS: false, port: 443, host: "gateway.local"))
        XCTAssertTrue(CaptureSettingsForm.effectiveTLS(useHTTPS: false, port: 18790, host: "macbook.ts.net"))
        XCTAssertFalse(CaptureSettingsForm.effectiveTLS(useHTTPS: false, port: 18790, host: "gateway.local"))
    }

    // MARK: Mode visibility persistence (the setting exposed by the Modes section)

    // Hermetic cleanup mirrors CaptureAssistantViewTests: ModeManager persists to
    // UserDefaults.standard ("VisionClaude_*" private statics, mirrored as literals;
    // a rename surfaces here as an initial-state failure, never silently).
    private static let modePersistenceKeys = [
        "VisionClaude_CustomModes",
        "VisionClaude_HiddenBuiltInModes",
        "VisionClaude_ActiveModeId",
    ]

    private static func clearModeManagerPersistence() {
        let defaults = UserDefaults.standard
        for key in modePersistenceKeys {
            defaults.removeObject(forKey: key)
        }
    }

    func testBuiltInModeVisibilityPersistsAcrossManagers() {
        let first = ModeManager()
        XCTAssertTrue(first.isBuiltInModeVisible("general"))

        first.toggleBuiltInModeVisibility(id: "general")
        XCTAssertFalse(first.isBuiltInModeVisible("general"))
        XCTAssertTrue(first.isBuiltInModeVisible("vault"), "Other modes stay visible.")

        // A fresh manager (e.g. the assistant session's) loads the persisted state.
        let second = ModeManager()
        XCTAssertFalse(second.isBuiltInModeVisible("general"))
        XCTAssertTrue(second.hiddenBuiltInModeIds.contains("general"))
    }

    func testAllBuiltInModesCanBeHiddenAndRestored() {
        let manager = ModeManager()
        for mode in VisionMode.builtInModes {
            XCTAssertTrue(manager.isBuiltInModeVisible(mode.id))
        }
        for mode in VisionMode.builtInModes {
            manager.toggleBuiltInModeVisibility(id: mode.id)
        }
        XCTAssertTrue(manager.visibleModes.isEmpty)

        for mode in VisionMode.builtInModes {
            manager.toggleBuiltInModeVisibility(id: mode.id)
        }
        XCTAssertEqual(manager.visibleModes.count, VisionMode.builtInModes.count)
    }
}