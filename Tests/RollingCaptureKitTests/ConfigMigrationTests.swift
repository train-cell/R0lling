import XCTest
@testable import RollingCaptureKit

// P5-T2 config-migration tests (master plan §8: "Red: migration tests
// (παλιά keys, μερικά δεδομένα, δύο φορές), round-trip"). These pin the unified
// settings store contract: migration from the legacy Vision Bridge layout
// (UserDefaults key "VisionBridgeConfig" + Keychain token) into ONE R0lling
// store (namespaced UserDefaults JSON + Keychain-only token), idempotency,
// invalid-URL rejection, and F-KN-1 (no personal handle in Configuration/**).
//
// No real Keychain is touched: every test injects in-memory fakes through the
// storage-protocol seam (P5-T1 handoff item 7). Token values below are
// obviously-fake test constants (R7).

// MARK: - Storage-protocol fakes (no real Keychain / no UserDefaults.standard)

/// In-memory fake for the non-secret settings seam. Records every write so
/// leak tests can scan persisted bytes for token material.
final class FakeSettingsPersisting: CaptureSettingsPersisting {
    private var storage: [String: Data] = [:]
    /// Every set()/removeObject() call in order — scanned for token leaks.
    private(set) var writeLog: [(key: String, data: Data?)] = []

    func data(forKey key: String) -> Data? { storage[key] }

    func set(_ data: Data?, forKey key: String) {
        writeLog.append((key: key, data: data))
        storage[key] = data
    }

    func removeObject(forKey key: String) {
        writeLog.append((key: key, data: nil))
        storage[key] = nil
    }

    /// Seeds the EXACT legacy Vision Bridge layout: JSON of the non-secret
    /// ClaudeConfig fields under the old "VisionBridgeConfig" key. The token
    /// was never part of this payload (CodingKeys excluded it in VB).
    func seedLegacyConfig(_ fields: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: fields)
        set(data, forKey: "VisionBridgeConfig")
    }

    /// Clears the write log so leak scans cover only store writes (test-side
    /// seeding is setup, not store behavior).
    func resetWriteLog() { writeLog = [] }

    func containsTokenLeak(_ needle: String) -> Bool {
        for entry in writeLog {
            guard let data = entry.data else { continue }
            if let text = String(data: data, encoding: .utf8), text.contains(needle) {
                return true
            }
        }
        return false
    }
}

/// In-memory fake for the secret (token) seam — stands in for Keychain.
final class FakeSecretsStoring: CaptureSecretStoring {
    private(set) var token: String = ""
    func save(_ token: String) { self.token = token }
    func load() -> String { token }
    func delete() { token = "" }
}

/// Canonical legacy field set (all non-secret CodingKeys of the VB layout).
private func legacyFields(
    host: String = "127.0.0.1",
    port: Int = 18790,
    useHTTPS: Bool = false,
    modelProfile: String = "qwen4-fast",
    ttsMode: String = "chatterbox",
    frameInterval: Double = 1.0,
    jpegQuality: Double = 0.72,
    pauseThreshold: Double = 1.4,
    useServerSTT: Bool = true,
    sttLocale: String = "el-GR"
) -> [String: Any] {
    return [
        "gatewayHost": host,
        "gatewayPort": port,
        "useHTTPS": useHTTPS,
        "modelProfile": modelProfile,
        "ttsMode": ttsMode,
        "videoFrameInterval": frameInterval,
        "videoJPEGQuality": jpegQuality,
        "speechPauseThreshold": pauseThreshold,
        "useLocalServerSTT": useServerSTT,
        "sttLocale": sttLocale,
    ]
}

// MARK: - Migration tests

final class ConfigMigrationTests: XCTestCase {

    private func makeStore() -> (CaptureConfigStore, FakeSettingsPersisting, FakeSecretsStoring) {
        let persisting = FakeSettingsPersisting()
        let secrets = FakeSecretsStoring()
        return (CaptureConfigStore(persisting: persisting, secrets: secrets), persisting, secrets)
    }

    // 1. Old-format data present → converted into the unified store, values preserved.
    func testMigrationConvertsLegacyUserDefaultsData() throws {
        let (store, persisting, _) = makeStore()
        try persisting.seedLegacyConfig(legacyFields(
            host: "10.0.0.5", port: 9000, modelProfile: "sage",
            ttsMode: "ios", frameInterval: 2.0, jpegQuality: 0.5,
            pauseThreshold: 1.0, useServerSTT: false, sttLocale: "en-US"
        ))

        let outcome = store.migrateLegacyIfNeeded()
        XCTAssertEqual(outcome, .migrated)

        let loaded = store.load()
        XCTAssertEqual(loaded.gatewayHost, "10.0.0.5")
        XCTAssertEqual(loaded.gatewayPort, 9000)
        XCTAssertEqual(loaded.modelProfile, "sage")
        XCTAssertEqual(loaded.ttsMode, "ios")
        XCTAssertEqual(loaded.videoFrameInterval, 2.0)
        XCTAssertEqual(loaded.videoJPEGQuality, 0.5, accuracy: 0.0001)
        XCTAssertEqual(loaded.speechPauseThreshold, 1.0, accuracy: 0.0001)
        XCTAssertFalse(loaded.useLocalServerSTT)
        XCTAssertEqual(loaded.sttLocale, "en-US")
        // Token was never in the legacy payload → stays empty (Keychain orphan,
        // documented; re-entry via pairing P5-T3 or Settings UI).
        XCTAssertEqual(loaded.channelToken, "")
    }

    // 2. Partial legacy data → missing fields fall back to ClaudeConfig defaults.
    func testMigrationPartialLegacyDataFillsDefaults() throws {
        let (store, persisting, _) = makeStore()
        try persisting.seedLegacyConfig(["gatewayHost": "myhost.ts.net"])

        XCTAssertEqual(store.migrateLegacyIfNeeded(), .migrated)
        let loaded = store.load()
        XCTAssertEqual(loaded.gatewayHost, "myhost.ts.net")
        XCTAssertEqual(loaded.gatewayPort, 18790) // default
        XCTAssertEqual(loaded.modelProfile, "qwen4-fast") // default
        XCTAssertEqual(loaded.ttsMode, "chatterbox") // default
        XCTAssertTrue(loaded.useLocalServerSTT) // default
        XCTAssertEqual(loaded.sttLocale, "el-GR") // default
    }

    // 3. Run-twice idempotency: second run is a no-op even if the legacy key
    //    reappears with different values afterwards (flag wins).
    func testMigrationRunTwiceIsIdempotent() throws {
        let (store, persisting, _) = makeStore()
        try persisting.seedLegacyConfig(legacyFields(host: "10.0.0.5", port: 9000))

        XCTAssertEqual(store.migrateLegacyIfNeeded(), .migrated)
        // Late/re-seeded legacy write with DIFFERENT values must not be picked up.
        try persisting.seedLegacyConfig(legacyFields(host: "192.168.1.99", port: 1234))

        XCTAssertEqual(store.migrateLegacyIfNeeded(), .alreadyMigrated)
        let loaded = store.load()
        XCTAssertEqual(loaded.gatewayHost, "10.0.0.5") // first-run values preserved
        XCTAssertEqual(loaded.gatewayPort, 9000)
    }

    // 4. Legacy key is removed after successful cutover (one store, no stale copy).
    func testMigrationRemovesLegacyKeyAfterCutover() throws {
        let (store, persisting, _) = makeStore()
        try persisting.seedLegacyConfig(legacyFields())

        XCTAssertEqual(store.migrateLegacyIfNeeded(), .migrated)
        XCTAssertNil(persisting.data(forKey: "VisionBridgeConfig"))
    }

    // 5. Corrupt legacy payload → unusable data: defaults, flag set, key cleaned.
    func testMigrationCorruptLegacyPayloadFallsBackToDefaults() throws {
        let (store, persisting, _) = makeStore()
        persisting.set(Data("not-json-at-all".utf8), forKey: "VisionBridgeConfig")

        XCTAssertEqual(store.migrateLegacyIfNeeded(), .nothingToMigrate)
        XCTAssertNil(persisting.data(forKey: "VisionBridgeConfig"))
        let loaded = store.load()
        XCTAssertEqual(loaded.gatewayHost, "127.0.0.1")
        XCTAssertEqual(loaded.gatewayPort, 18790)
    }

    // 6. No legacy data at all → nothingToMigrate, flag marked (second run no-op).
    func testMigrationWithoutLegacyDataMarksComplete() {
        let (store, persisting, _) = makeStore()
        XCTAssertEqual(store.migrateLegacyIfNeeded(), .nothingToMigrate)
        XCTAssertNil(persisting.data(forKey: "VisionBridgeConfig"))
        XCTAssertEqual(store.migrateLegacyIfNeeded(), .alreadyMigrated)
    }

    // 7. Adversarial: legacy JSON containing a channelToken key (never written
    //    by VB's CodingKeys, but defensively checked) must NOT leak into the
    //    unified store or any persisted settings bytes (R7: Keychain only).
    func testLegacyPayloadTokenKeyIsIgnoredAndNeverPersisted() throws {
        let (store, persisting, _) = makeStore()
        var fields = legacyFields(host: "10.0.0.5")
        fields["channelToken"] = "legacy-plaintext-token-DO-NOT-USE"
        try persisting.seedLegacyConfig(fields)
        persisting.resetWriteLog() // seed write is test setup; scan store writes only

        XCTAssertEqual(store.migrateLegacyIfNeeded(), .migrated)
        let loaded = store.load()
        XCTAssertEqual(loaded.channelToken, "") // decoder ignores non-CodingKeys
        XCTAssertFalse(persisting.containsTokenLeak("legacy-plaintext-token"))
    }

    // MARK: - Round-trip + token handling through the seam

    func testRoundTripSaveLoadThroughUnifiedStore() throws {
        let (store, _, secrets) = makeStore()
        var config = ClaudeConfig()
        config.gatewayHost = "gateway.example.com"
        config.gatewayPort = 8080
        config.useHTTPS = true
        config.modelProfile = "sage-fast"
        config.ttsMode = "ios"
        config.videoFrameInterval = 0.5
        config.videoJPEGQuality = 0.9
        config.speechPauseThreshold = 2.0
        config.useLocalServerSTT = false
        config.sttLocale = "en-US"
        config.channelToken = "fake-round-trip-token-abc123"

        try store.save(config)
        let loaded = store.load()

        XCTAssertEqual(loaded.gatewayHost, "gateway.example.com")
        XCTAssertEqual(loaded.gatewayPort, 8080)
        XCTAssertTrue(loaded.useHTTPS)
        XCTAssertEqual(loaded.modelProfile, "sage-fast")
        XCTAssertEqual(loaded.ttsMode, "ios")
        XCTAssertEqual(loaded.videoFrameInterval, 0.5, accuracy: 0.0001)
        XCTAssertEqual(loaded.videoJPEGQuality, 0.9, accuracy: 0.0001)
        XCTAssertEqual(loaded.speechPauseThreshold, 2.0, accuracy: 0.0001)
        XCTAssertFalse(loaded.useLocalServerSTT)
        XCTAssertEqual(loaded.sttLocale, "en-US")
        XCTAssertEqual(loaded.channelToken, "fake-round-trip-token-abc123") // via secrets seam
        XCTAssertEqual(secrets.token, "fake-round-trip-token-abc123")
    }

    // G5 core: token travels ONLY through the secrets seam — never in any
    // settings-persistence write (UserDefaults plaintext ban).
    func testTokenNeverWrittenToSettingsPersistence() throws {
        let (store, persisting, secrets) = makeStore()
        var config = ClaudeConfig()
        config.channelToken = "obviously-fake-test-token-1234567890"
        try store.save(config)

        XCTAssertEqual(secrets.token, "obviously-fake-test-token-1234567890")
        XCTAssertFalse(persisting.containsTokenLeak("obviously-fake-test-token"))
        // Belt-and-braces: scan raw bytes of every recorded write.
        let needle = Data("obviously-fake-test-token".utf8)
        for entry in persisting.writeLog {
            guard let data = entry.data else { continue }
            XCTAssertFalse(data.range(of: needle) != nil, "token bytes in write \(entry.key)")
        }
    }

    // Save normalizes the host (scheme/port/path stripped) before persisting.
    func testSavePersistsNormalizedHost() throws {
        let (store, _, _) = makeStore()
        var config = ClaudeConfig()
        config.gatewayHost = "http://10.0.0.5:9000/base"
        try store.save(config)
        XCTAssertEqual(store.load().gatewayHost, "10.0.0.5")
    }

    func testLoadReturnsDefaultsWhenStoreEmpty() {
        let (store, _, _) = makeStore()
        let loaded = store.load()
        XCTAssertEqual(loaded.gatewayHost, "127.0.0.1")
        XCTAssertEqual(loaded.gatewayPort, 18790)
        XCTAssertEqual(loaded.channelToken, "")
    }

    // MARK: - Invalid URL rejection (contract: "invalid URL rejection")

    func testStrictSaveThrowsOnInvalidGateway() throws {
        let (store, _, _) = makeStore()

        var badPortZero = ClaudeConfig(); badPortZero.gatewayPort = 0
        XCTAssertThrowsError(try store.save(badPortZero)) { error in
            guard case CaptureConfigStoreError.invalidGateway = error else {
                return XCTFail("expected invalidGateway, got \(error)")
            }
        }

        var badPortHigh = ClaudeConfig(); badPortHigh.gatewayPort = 70000
        XCTAssertThrowsError(try store.save(badPortHigh))

        var badPortNegative = ClaudeConfig(); badPortNegative.gatewayPort = -1
        XCTAssertThrowsError(try store.save(badPortNegative))

        var badHost = ClaudeConfig(); badHost.gatewayHost = "bad host"
        XCTAssertThrowsError(try store.save(badHost))

        var controlHost = ClaudeConfig(); controlHost.gatewayHost = "hos\tt"
        XCTAssertThrowsError(try store.save(controlHost))

        // Nothing persisted after rejections: store still reads back defaults.
        let loaded = store.load()
        XCTAssertEqual(loaded.gatewayHost, "127.0.0.1")
        XCTAssertEqual(loaded.gatewayPort, 18790)
    }

    // Best-effort path (ClaudeConfig.save() backstop) substitutes defaults for
    // invalid fields instead of throwing — the store never holds an invalid URL.
    func testBestEffortSaveSubstitutesDefaultsForInvalidGateway() {
        let (store, _, _) = makeStore()
        var config = ClaudeConfig()
        config.gatewayHost = "bad host"
        config.gatewayPort = 99999
        store.saveBestEffort(config)

        let loaded = store.load()
        XCTAssertEqual(loaded.gatewayHost, "127.0.0.1")
        XCTAssertEqual(loaded.gatewayPort, 18790)
    }

    // Migration rejects invalid stored values per-field (independent fallback).
    func testMigrationRejectsInvalidPortAndHostPerField() throws {
        let (store, persisting, _) = makeStore()
        try persisting.seedLegacyConfig(legacyFields(host: "bad host", port: 0))

        XCTAssertEqual(store.migrateLegacyIfNeeded(), .migrated)
        let loaded = store.load()
        XCTAssertEqual(loaded.gatewayHost, "127.0.0.1") // rejected → default
        XCTAssertEqual(loaded.gatewayPort, 18790) // rejected → default

        // Valid host + invalid port: host preserved, port defaulted.
        let (store2, persisting2, _) = makeStore()
        try persisting2.seedLegacyConfig(legacyFields(host: "10.0.0.5", port: 70000))
        XCTAssertEqual(store2.migrateLegacyIfNeeded(), .migrated)
        let loaded2 = store2.load()
        XCTAssertEqual(loaded2.gatewayHost, "10.0.0.5")
        XCTAssertEqual(loaded2.gatewayPort, 18790)
    }

    // Non-loopback policy stays consistent with the existing characterization
    // tests (10.0.0.5 / gateway.example.com / myhost.ts.net remain valid).
    func testMigrationPreservesNonLoopbackHosts() throws {
        let (store, persisting, _) = makeStore()
        try persisting.seedLegacyConfig(legacyFields(host: "gateway.example.com", port: 8080))
        XCTAssertEqual(store.migrateLegacyIfNeeded(), .migrated)
        let loaded = store.load()
        XCTAssertEqual(loaded.gatewayHost, "gateway.example.com")
        XCTAssertEqual(loaded.gatewayPort, 8080)
    }

    // MARK: - Gateway policy probe table (G4d: malformed inputs → rejected)

    func testGatewayPolicyProbeTable() {
        // (host, port, expectedValid, expectedHostIfValid)
        let cases: [(String, Int, Bool, String?)] = [
            ("", 18790, true, "127.0.0.1"),            // empty → loopback fallback (pinned: testEmptyHostSanitizesToLoopback)
            ("   ", 18790, true, "127.0.0.1"),         // whitespace-only → loopback fallback
            ("127.0.0.1", 18790, true, "127.0.0.1"),   // loopback default
            ("gateway.example.com", 8080, true, "gateway.example.com"), // non-loopback DNS (characterization parity)
            ("10.0.0.5", 18790, true, "10.0.0.5"),     // non-loopback IP (characterization parity)
            ("myhost.ts.net", 18790, true, "myhost.ts.net"), // Tailscale host (characterization parity)
            ("http://10.0.0.5:9000/base", 18790, true, "10.0.0.5"), // scheme/port/path stripped (characterization parity)
            ("10.0.0.5:9000", 18790, true, "10.0.0.5"), // host:port stripped
            ("ftp://host.example.com", 18790, true, "host.example.com"), // arbitrary scheme normalized away
            ("host\n", 18790, true, "host"),           // trailing newline trimmed (safe whitespace)
            ("bad host", 18790, false, nil),           // interior space → malformed
            ("hos\tt", 18790, false, nil),             // interior control char → malformed
            ("host", 0, false, nil),                   // port out of range (low)
            ("host", -1, false, nil),                  // port out of range (negative)
            ("host", 65536, false, nil),               // port out of range (high)
            ("host", 1, true, "host"),                 // port boundary low (valid)
            ("host", 65535, true, "host"),             // port boundary high (valid)
            ("[::1]", 8080, false, nil),               // IPv6 literal unsupported by policy (documented limitation)
        ]
        for (host, port, expectedValid, expectedHost) in cases {
            let result = CaptureGatewayPolicy.validate(host: host, port: port)
            switch result {
            case .valid(let validHost, let validPort):
                XCTAssertTrue(expectedValid, "expected rejection for host=\(host.debugDescription) port=\(port)")
                XCTAssertEqual(validHost, expectedHost)
                XCTAssertEqual(validPort, port)
            case .invalid:
                XCTAssertFalse(expectedValid, "unexpected rejection for host=\(host.debugDescription) port=\(port)")
            }
        }
    }

    // MARK: - F-KN-1: personal handle ban + neutral service rename

    func testFKN1NoPersonalHandleInConfigurationSources() throws {
        // #filePath resolves at compile time to the test source location;
        // derive the package root and scan every Configuration/** source file.
        let testFile = URL(fileURLWithPath: #filePath)
        let packageRoot = testFile
            .deletingLastPathComponent() // RollingCaptureKitTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // package root
        let configDir = packageRoot
            .appendingPathComponent("Sources/RollingCaptureKit/Configuration")

        let files = try FileManager.default.contentsOfDirectory(
            at: configDir, includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty, "Configuration sources not found at \(configDir.path)")

        // The banned personal handle is assembled at runtime from Unicode
        // escapes: this test file must itself pass the P13-T4 leak-gate grep
        // (zero hits across Sources/ + Tests/) while still DETECTING the
        // literal in any Configuration source. Do not "simplify" to a literal.
        let bannedHandle = "\u{006A}\u{006F}\u{0068}\u{006E}\u{0061}\u{006B}"
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(
                text.lowercased().contains(bannedHandle),
                "F-KN-1 violation: personal handle found in \(file.lastPathComponent)"
            )
        }
    }

    func testFKN1KeychainServiceRenamedToNeutralName() {
        // F-KN-1: neutral service matching the merged bundle id com.personal.r0lling.
        XCTAssertEqual(KeychainCaptureSecretStore.serviceName, "com.personal.r0lling.capture")
        XCTAssertEqual(KeychainCaptureSecretStore.accountName, "channelToken")
    }

    // MARK: - ClaudeConfig delegation (consumers get the ONE store)

    func testClaudeConfigLoadAndSaveDelegateToUnifiedStore() {
        let persisting = FakeSettingsPersisting()
        let secrets = FakeSecretsStoring()
        CaptureConfigStore.testOverride = CaptureConfigStore(persisting: persisting, secrets: secrets)
        defer { CaptureConfigStore.testOverride = nil }

        var config = ClaudeConfig()
        config.gatewayHost = "10.0.0.5"
        config.gatewayPort = 9000
        config.channelToken = "fake-delegation-token"
        config.save()

        XCTAssertEqual(secrets.token, "fake-delegation-token") // token → secrets seam
        XCTAssertFalse(persisting.containsTokenLeak("fake-delegation-token"))

        let loaded = ClaudeConfig.load()
        XCTAssertEqual(loaded.gatewayHost, "10.0.0.5")
        XCTAssertEqual(loaded.gatewayPort, 9000)
        XCTAssertEqual(loaded.channelToken, "fake-delegation-token")

        // The legacy key is never written by the new store.
        XCTAssertNil(persisting.data(forKey: "VisionBridgeConfig"))
    }
}