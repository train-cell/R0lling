import XCTest
@testable import RollingCaptureKit

// P5-T3 pairing tests (master plan §8: "Ασφαλές pairing χωρίς token leaks").
//
// Scope: the `visionbridge://pair` parsing sink + handler in Transport/**.
// Contract: `visionbridge://pair?host=…&port=…&token=…` (+ manual entry through
// the P5-T2 store seams); the token NEVER appears in logs or error messages.
//
// Threat-model mapping (docs/MERGE_THREAT_MODEL.md §5):
// - F-KN-2 (Foundation percent-decodes URL hosts, %70air → pair): the parser
//   normalizes by DECODED value only, never by raw host spelling; double-encoded
//   spellings (%2570air) and userinfo/subdomain tricks are rejected.
// - F-KN-4 (token-in-URL pairing design): strict host allowlist (loopback +
//   RFC1918 + link-local + CGNAT + Tailscale .ts.net/.tailnet — the Hermes
//   cleartext-allowlist precedent), token stored ONLY via the P5-T2 secrets
//   seam, rejection reasons are static UI-safe strings that never interpolate
//   any URL component.
//
// Oracle (read-only, R10): vision-bridge/ios/ClaudeVision/ClaudeVisionApp.swift
// posts .visionBridgePairingURL for scheme visionbridge + host pair; the Mac
// status page (bridge/status.html:341) always builds host+port+token (+optional
// https=1), so the strict "all three required" policy matches the real producer.

// MARK: - Fixtures

/// Obviously-fake test tokens (R7 — never a real credential).
private enum PairingTestToken {
    static let dummy = "DUMMY-PAIRING-TOKEN-NOT-REAL-9f3a"
    static let second = "DUMMY-SECOND-TOKEN-NOT-REAL-77bc"
}

private func pairingURL(_ query: String) -> URL {
    URL(string: "visionbridge://pair?\(query)")!
}

/// Injectable fake for the P5-T2 `CaptureSecretStoring` seam (no real Keychain).
private final class FakePairingSecretStore: CaptureSecretStoring {
    /// Every value passed to save(), in order (leak-sweep evidence).
    private(set) var savedTokens: [String] = []
    private var token: String = ""

    func save(_ token: String) {
        savedTokens.append(token)
        self.token = token
    }

    func load() -> String { token }

    func delete() {
        token = ""
        savedTokens = []
    }
}

/// Injectable fake for the P5-T2 `CaptureSettingsPersisting` seam.
private final class FakePairingPersisting: CaptureSettingsPersisting {
    private(set) var storage: [String: Data] = [:]

    func data(forKey key: String) -> Data? { storage[key] }
    func set(_ data: Data?, forKey key: String) { storage[key] = data }
    func removeObject(forKey key: String) { storage[key] = nil }
}

private func makePairingStore() -> (CaptureConfigStore, FakePairingSecretStore, FakePairingPersisting) {
    let secrets = FakePairingSecretStore()
    let persisting = FakePairingPersisting()
    return (CaptureConfigStore(persisting: persisting, secrets: secrets), secrets, persisting)
}

// MARK: - Parser tests

final class VisionBridgePairingParserTests: XCTestCase {

    func testValidPairingURLParses() throws {
        let url = pairingURL("host=127.0.0.1&port=18799&token=\(PairingTestToken.dummy)")
        guard case .success(let request) = VisionBridgePairingParser.parse(url) else {
            return XCTFail("valid pairing URL must parse")
        }
        XCTAssertEqual(request.host, "127.0.0.1")
        XCTAssertEqual(request.port, 18799)
        XCTAssertEqual(request.token, PairingTestToken.dummy)
        XCTAssertFalse(request.useHTTPS)
    }

    func testValidTailscaleHostAndHTTPSFlag() throws {
        let url = pairingURL("host=my-mac.ts.net&port=443&token=\(PairingTestToken.dummy)&https=1")
        guard case .success(let request) = VisionBridgePairingParser.parse(url) else {
            return XCTFail("Tailscale host must parse")
        }
        XCTAssertEqual(request.host, "my-mac.ts.net")
        XCTAssertEqual(request.port, 443)
        XCTAssertTrue(request.useHTTPS)
    }

    func testAllowedPrivateRangesParse() throws {
        for host in ["192.168.1.5", "10.0.0.7", "172.16.5.4", "169.254.10.2", "100.100.0.1"] {
            let url = pairingURL("host=\(host)&port=18799&token=\(PairingTestToken.dummy)")
            guard case .success = VisionBridgePairingParser.parse(url) else {
                return XCTFail("allowed host \(host) must parse")
            }
        }
    }

    func testRFC1918BoundaryOutsideRangeRejected() throws {
        // 172.32.x is OUTSIDE 172.16.0.0/12 — must be rejected.
        let url = pairingURL("host=172.32.0.1&port=18799&token=\(PairingTestToken.dummy)")
        guard case .failure = VisionBridgePairingParser.parse(url) else {
            return XCTFail("172.32.0.1 is outside RFC1918 and must be rejected")
        }
    }

    func testMissingTokenFails() throws {
        let url = pairingURL("host=127.0.0.1&port=18799")
        guard case .failure(let reason) = VisionBridgePairingParser.parse(url) else {
            return XCTFail("missing token must fail")
        }
        XCTAssertFalse(reason.isEmpty)
    }

    func testEmptyTokenFails() throws {
        let url = pairingURL("host=127.0.0.1&port=18799&token=")
        guard case .failure = VisionBridgePairingParser.parse(url) else {
            return XCTFail("empty token must fail")
        }
    }

    func testMissingHostFails() throws {
        let url = pairingURL("port=18799&token=\(PairingTestToken.dummy)")
        guard case .failure = VisionBridgePairingParser.parse(url) else {
            return XCTFail("missing host must fail")
        }
    }

    func testMissingPortFails() throws {
        let url = pairingURL("host=127.0.0.1&token=\(PairingTestToken.dummy)")
        guard case .failure = VisionBridgePairingParser.parse(url) else {
            return XCTFail("missing port must fail")
        }
    }

    func testInvalidPortFails() throws {
        for port in ["abc", "0", "70000", "-1", ""] {
            let url = pairingURL("host=127.0.0.1&port=\(port)&token=\(PairingTestToken.dummy)")
            guard case .failure = VisionBridgePairingParser.parse(url) else {
                return XCTFail("port '\(port)' must be rejected")
            }
        }
    }

    func testNonPairingSchemeOrHostFails() throws {
        // Wrong scheme.
        guard case .failure = VisionBridgePairingParser.parse(URL(string: "https://pair?host=127.0.0.1&port=18799&token=x")!) else {
            return XCTFail("wrong scheme must fail")
        }
        // Wrong host (no `pair` host at all).
        guard case .failure = VisionBridgePairingParser.parse(URL(string: "visionbridge://other?host=127.0.0.1&port=18799&token=x")!) else {
            return XCTFail("wrong host must fail")
        }
        // Bare scheme, no host.
        guard case .failure = VisionBridgePairingParser.parse(URL(string: "visionbridge://")!) else {
            return XCTFail("bare scheme must fail")
        }
    }

    func testMalformedQueryFailsGracefully() throws {
        // Empty query string: no parameters at all → failure, never a crash.
        guard case .failure = VisionBridgePairingParser.parse(URL(string: "visionbridge://pair")!) else {
            return XCTFail("empty query must fail")
        }
    }

    // MARK: F-KN-2 — percent-encoded host spellings

    func testPercentEncodedHostIsNormalizedByDecodedValue() throws {
        // F-KN-2: Foundation decodes %70air → "pair" BEFORE the sink sees it.
        // The parser normalizes by decoded value (consistent with the pinned
        // CaptureURLRoute behavior), so this must parse exactly like the literal.
        let url = URL(string: "visionbridge://%70air?host=127.0.0.1&port=18799&token=\(PairingTestToken.dummy)")!
        guard case .success = VisionBridgePairingParser.parse(url) else {
            return XCTFail("%70air decodes to pair and must parse like the literal spelling")
        }
    }

    func testDoubleEncodedHostIsRejected() throws {
        // %2570air decodes to "%70air" ≠ "pair" — raw-spelling tricks must not
        // sneak through; the decoded value is what gets checked.
        let url = URL(string: "visionbridge://%2570air?host=127.0.0.1&port=18799&token=\(PairingTestToken.dummy)")!
        guard case .failure = VisionBridgePairingParser.parse(url) else {
            return XCTFail("double-encoded host must be rejected")
        }
    }

    // MARK: Hostile authority shapes

    func testUserinfoHostSpoofRejected() throws {
        // visionbridge://pair@evil.com/… — the REAL host is evil.com.
        let url = URL(string: "visionbridge://pair@evil.com/?host=127.0.0.1&port=18799&token=\(PairingTestToken.dummy)")!
        guard case .failure = VisionBridgePairingParser.parse(url) else {
            return XCTFail("pair@evil.com userinfo trick must be rejected")
        }
    }

    func testCredentialsBeforeRealHostRejected() throws {
        // visionbridge://u:p@pair?… — decoded host IS "pair", but userinfo is
        // present: rejected explicitly (defense in depth, F-KN-4).
        let url = URL(string: "visionbridge://u:p@pair?host=127.0.0.1&port=18799&token=\(PairingTestToken.dummy)")!
        guard case .failure = VisionBridgePairingParser.parse(url) else {
            return XCTFail("userinfo credentials must be rejected even when host is pair")
        }
    }

    func testSubdomainSpoofRejected() throws {
        let url = URL(string: "visionbridge://pair.evil.com?host=127.0.0.1&port=18799&token=\(PairingTestToken.dummy)")!
        guard case .failure = VisionBridgePairingParser.parse(url) else {
            return XCTFail("pair.evil.com subdomain spoof must be rejected")
        }
    }

    func testUnicodeHostRejected() throws {
        // Percent-encoded unicode (deterministic URL construction): queryItems
        // decodes it back to the unicode host, which the character policy rejects.
        let url = pairingURL("host=%CF%80%CE%B1%CF%81%CE%AC%CE%B4%CE%B5%CE%B9%CE%B3%CE%BC%CE%B1.com&port=18799&token=\(PairingTestToken.dummy)")
        guard case .failure = VisionBridgePairingParser.parse(url) else {
            return XCTFail("unicode gateway host must be rejected")
        }
    }

    func testPercentResidueInGatewayHostRejected() throws {
        // host=127.0.0.1%25 → decoded value still contains "%" (double-encoding
        // residue): rejected by the character policy, never normalized away.
        let url = pairingURL("host=127.0.0.1%25&port=18799&token=\(PairingTestToken.dummy)")
        guard case .failure = VisionBridgePairingParser.parse(url) else {
            return XCTFail("percent residue in gateway host must be rejected")
        }
    }

    func testCaseInsensitiveSchemeAndHost() throws {
        let url = URL(string: "VISIONBRIDGE://PAIR?host=127.0.0.1&port=18799&token=\(PairingTestToken.dummy)")!
        guard case .success = VisionBridgePairingParser.parse(url) else {
            return XCTFail("scheme/host case must match CaptureURLRoute's case-insensitive routing")
        }
    }

    // MARK: F-KN-4 — token never in failure reasons

    func testFailureReasonsNeverContainToken() throws {
        let hostileURLs: [URL] = [
            pairingURL("host=127.0.0.1&port=18799"), // missing token
            pairingURL("host=evil.com&port=18799&token=\(PairingTestToken.dummy)"), // disallowed host
            pairingURL("host=127.0.0.1&port=abc&token=\(PairingTestToken.dummy)"), // bad port
            URL(string: "visionbridge://pair@evil.com/?host=127.0.0.1&port=18799&token=\(PairingTestToken.dummy)")!,
            URL(string: "visionbridge://u:p@pair?host=127.0.0.1&port=18799&token=\(PairingTestToken.dummy)")!,
            URL(string: "visionbridge://pair.evil.com?host=127.0.0.1&port=18799&token=\(PairingTestToken.dummy)")!,
            URL(string: "visionbridge://%2570air?host=127.0.0.1&port=18799&token=\(PairingTestToken.dummy)")!,
            pairingURL("host=127.0.0.1&port=18799&token="), // empty token
        ]
        for url in hostileURLs {
            guard case .failure(let reason) = VisionBridgePairingParser.parse(url) else {
                continue // success cases are covered by their own tests
            }
            XCTAssertFalse(reason.contains(PairingTestToken.dummy), "reason must never contain the token")
            XCTAssertFalse(reason.contains("evil.com"), "reasons stay static — no user input interpolated")
            XCTAssertFalse(reason.contains("127.0.0.1"), "reasons stay static — no user input interpolated")
        }
    }
}

// MARK: - Host policy tests

final class VisionBridgePairingHostPolicyTests: XCTestCase {

    func testAllowedHosts() throws {
        for host in ["127.0.0.1", "127.8.8.8", "localhost.ts.net", "machine.tailnet",
                     "10.1.2.3", "172.16.0.1", "172.31.255.254", "192.168.0.1",
                     "169.254.1.1", "100.64.0.1", "100.127.255.254"] {
            XCTAssertTrue(VisionBridgePairingHostPolicy.isAllowed(host), "\(host) must be allowed")
        }
    }

    func testRejectedHosts() throws {
        for host in ["evil.com", "8.8.8.8", "172.32.0.1", "11.0.0.1", "192.169.0.1",
                     "ts.net", ".ts.net", "evil-ts.net", "ts.net.evil.com",
                     "::1", "fe80::1", "", "local host", "host_name", "127.0.0.1%",
                     "010.1.1.1", "127.000.000.001"] {
            XCTAssertFalse(VisionBridgePairingHostPolicy.isAllowed(host), "\(host) must be rejected")
        }
    }

    func testIPv6UnsupportedByDesign() throws {
        // P5-T2's CaptureGatewayPolicy documents IPv6 literals as an unsupported
        // limitation; the pairing policy matches it (zero divergence between the
        // pairing sink and the store's gateway validation).
        XCTAssertFalse(VisionBridgePairingHostPolicy.isAllowed("::1"))
    }
}

// MARK: - Handler tests (seam-based, no real Keychain)

final class VisionBridgePairingHandlerTests: XCTestCase {

    func testValidURLStoresTokenViaSecretsSeam() throws {
        let (store, secrets, persisting) = makePairingStore()
        let handler = VisionBridgePairingHandler(store: store)
        let url = pairingURL("host=127.0.0.1&port=18799&token=\(PairingTestToken.dummy)")

        let outcome = handler.handle(url)

        XCTAssertEqual(outcome, .paired(host: "127.0.0.1", port: 18799))
        XCTAssertEqual(secrets.savedTokens, [PairingTestToken.dummy])
        let loaded = store.load()
        XCTAssertEqual(loaded.channelToken, PairingTestToken.dummy)
        XCTAssertEqual(loaded.gatewayHost, "127.0.0.1")
        XCTAssertEqual(loaded.gatewayPort, 18799)
        // Token must NOT be in the plain-text settings payload (CodingKeys exclude it).
        let settingsData = persisting.storage["r0lling.capture.settings"] ?? Data()
        XCTAssertFalse(String(data: settingsData, encoding: .utf8)?.contains(PairingTestToken.dummy) ?? false,
                       "settings bytes must never contain the token")
    }

    func testRejectedURLWritesNothing() throws {
        let (store, secrets, persisting) = makePairingStore()
        let handler = VisionBridgePairingHandler(store: store)
        let url = pairingURL("host=evil.com&port=18799&token=\(PairingTestToken.dummy)")

        let outcome = handler.handle(url)

        guard case .rejected(let reason) = outcome else {
            return XCTFail("disallowed host must be rejected")
        }
        XCTAssertFalse(reason.contains(PairingTestToken.dummy))
        XCTAssertTrue(secrets.savedTokens.isEmpty, "rejection must not touch the secrets seam")
        XCTAssertTrue(persisting.storage["r0lling.capture.settings"] == nil,
                      "rejection must not write settings")
        XCTAssertEqual(store.load().channelToken, "")
    }

    func testIdempotentRePairing() throws {
        let (store, secrets, _) = makePairingStore()
        let handler = VisionBridgePairingHandler(store: store)
        let url = pairingURL("host=127.0.0.1&port=18799&token=\(PairingTestToken.dummy)")

        let first = handler.handle(url)
        let second = handler.handle(url)

        XCTAssertEqual(first, second)
        XCTAssertEqual(store.load().channelToken, PairingTestToken.dummy)
        // Both passes stored the same token; no divergence between runs.
        XCTAssertEqual(secrets.savedTokens, [PairingTestToken.dummy, PairingTestToken.dummy])
    }

    func testRePairingWithNewTokenReplacesOld() throws {
        let (store, secrets, _) = makePairingStore()
        let handler = VisionBridgePairingHandler(store: store)

        _ = handler.handle(pairingURL("host=127.0.0.1&port=18799&token=\(PairingTestToken.dummy)"))
        _ = handler.handle(pairingURL("host=127.0.0.1&port=18799&token=\(PairingTestToken.second)"))

        XCTAssertEqual(store.load().channelToken, PairingTestToken.second)
        XCTAssertEqual(secrets.savedTokens.last, PairingTestToken.second)
    }

    func testObserverPathAppliesPairingURL() throws {
        // The production wiring path: CaptureLifecycle posts .visionBridgePairingURL;
        // the handler observes the SAME notification (no edits outside owned paths).
        let (store, secrets, _) = makePairingStore()
        let handler = VisionBridgePairingHandler(store: store)
        let observer = handler.startObserving()
        defer { handler.stopObserving(observer) }

        let url = pairingURL("host=192.168.1.5&port=18799&token=\(PairingTestToken.dummy)")
        NotificationCenter.default.post(name: .visionBridgePairingURL, object: url)

        XCTAssertEqual(store.load().channelToken, PairingTestToken.dummy)
        XCTAssertEqual(store.load().gatewayHost, "192.168.1.5")
        XCTAssertEqual(secrets.savedTokens, [PairingTestToken.dummy])
    }

    func testOutcomeDescriptionsNeverContainToken() throws {
        let paired = VisionBridgePairingOutcome.paired(host: "127.0.0.1", port: 18799)
        XCTAssertFalse(String(describing: paired).contains(PairingTestToken.dummy))
        let rejected = VisionBridgePairingOutcome.rejected(reason: "static reason")
        XCTAssertFalse(String(describing: rejected).contains(PairingTestToken.dummy))
    }
}

// MARK: - Manual entry path (P5-T2 seam verification, read-only contract)

final class PairingManualEntrySeamTests: XCTestCase {
    // SettingsView.swift (P5-T2, NOT owned — verified read-only at lines 443-461):
    // the token SecureField path does `var config = captureStore.load()` (which
    // preserves the stored token), overwrites channelToken ONLY when the field is
    // non-empty, then `try captureStore.save(config)`. These tests pin the SAME
    // seam semantics the UI relies on, so a SettingsView edit would be a handoff,
    // not a requirement.

    func testManualEntryWritesTokenThroughSecretsSeam() throws {
        let (store, secrets, persisting) = makePairingStore()

        // Simulate the SettingsView save path: load (preserves stored token),
        // set field value, strict save.
        var config = store.load()
        config.channelToken = PairingTestToken.dummy
        try store.save(config)

        XCTAssertEqual(store.load().channelToken, PairingTestToken.dummy)
        XCTAssertEqual(secrets.savedTokens, [PairingTestToken.dummy])
        let settingsData = persisting.storage["r0lling.capture.settings"] ?? Data()
        XCTAssertFalse(String(data: settingsData, encoding: .utf8)?.contains(PairingTestToken.dummy) ?? false)
    }

    func testEmptyFieldPreservesStoredToken() throws {
        let (store, secrets, _) = makePairingStore()

        var config = store.load()
        config.channelToken = PairingTestToken.dummy
        try store.save(config)

        // Second pass with an EMPTY field: SettingsView keeps the stored token
        // (load-then-modify), so saving preserves it.
        var second = store.load()
        XCTAssertEqual(second.channelToken, PairingTestToken.dummy) // loaded from seam
        _ = second // field empty → no overwrite in the UI path
        try store.save(second)

        XCTAssertEqual(store.load().channelToken, PairingTestToken.dummy)
        XCTAssertEqual(secrets.savedTokens, [PairingTestToken.dummy, PairingTestToken.dummy])
    }

    func testManualEntryRejectsInvalidGatewayWithoutPersisting() throws {
        let (store, secrets, persisting) = makePairingStore()

        var config = store.load()
        config.channelToken = PairingTestToken.dummy
        config.gatewayPort = 99999 // invalid → strict save must throw

        XCTAssertThrowsError(try store.save(config))
        XCTAssertTrue(secrets.savedTokens.isEmpty, "invalid gateway must not reach the secrets seam")
        XCTAssertTrue(persisting.storage["r0lling.capture.settings"] == nil)
    }
}