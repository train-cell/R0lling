import Foundation
import RollingCaptureKit

// P8-T1 G4 independent probe (R4): black-box execution of the PRODUCTION
// Sources/R0lling/AI/AIRouter.swift routing delegation, compiled from source with
// narrow shims (the established verification/ai_privacy_flow_probe.swift pattern:
// controllable Keychain + recording connector stubs; NO provider request is made).
// The policy module itself links against the REAL built RollingCaptureKit archive.
//
// Proves, outside XCTest:
//   1. no credentials      → routingDecision(.text) == .error(.noTextProviderConfigured)
//                            AND askAssistant throws the typed 7204 error (no fake data).
//   2. Hermes token only   → .hermes AND askAssistant reaches the HERMES connector.
//   3. Direct key only     → .direct (fallback) AND askAssistant reaches DIRECT.
//   4. both present        → .hermes (primary wins).
//   5. voice/vision decisions follow the live bridgeReachable signal.
//
// R7: dummy credential strings only; no real secrets anywhere in this file.

// MARK: - Shims (narrow, documented — same pattern as verification/ai_privacy_flow_probe.swift)

final class FakeKeychain: @unchecked Sendable {
    static let shared = FakeKeychain()
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    func setSecrets(_ secrets: [String: String]) {
        lock.lock(); storage = secrets; lock.unlock()
    }
    func retrieve(_ key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return storage[key]
    }
}

enum KeychainSecretStore {
    static func retrieve(forKey key: String) -> String? { FakeKeychain.shared.retrieve(key) }
    static func store(value: String, forKey key: String) throws { FakeKeychain.shared.setSecrets([key: value]) }
    static func deleteChecked(forKey key: String) throws { _ = key }
}

enum ImageMetadataSanitizer {
    static func encodeForVision(_ data: Data) throws -> Data { data }
}

/// Recording stubs with DISTINCT replies — the reply content proves which connector
/// the policy routed to (no network, no secrets).
final class HermesConnector: AIConnectorProtocol, @unchecked Sendable {
    let providerType: AIProviderType = .hermes
    init(baseURLString: String, authToken: String) {}
    func generateReply(payload: AIRequestPayload) async throws -> AIResponseResult {
        AIResponseResult(reply: "HERMES-STUB-REPLY")
    }
    func describeImage(imageData: Data, question: String?) async throws -> String { "HERMES-DESCRIBE-STUB" }
    func summarizeDay(entries: [JournalEntry]) async throws -> String { "HERMES-SUMMARY-STUB" }
}

final class DirectAPIConnector: AIConnectorProtocol, @unchecked Sendable {
    let providerType: AIProviderType = .directAPI
    init(baseURLString: String, modelName: String, apiKey: String) {}
    func generateReply(payload: AIRequestPayload) async throws -> AIResponseResult {
        AIResponseResult(reply: "DIRECT-STUB-REPLY")
    }
    func describeImage(imageData: Data, question: String?) async throws -> String { "DIRECT-DESCRIBE-STUB" }
    func summarizeDay(entries: [JournalEntry]) async throws -> String { "DIRECT-SUMMARY-STUB" }
}

// MARK: - Probe

@main
struct P8T1RouterProbe {
    static var failures = 0

    static func main() async {
        // Derive from the real settings so the shimmed Keychain answers the exact keys
        // AIRouter reads (dummy values only — R7).
        let defaultSettings = AISettings()
        let hermesKey = defaultSettings.hermesTokenKeychainKey
        let directKey = defaultSettings.directAPIKeyKeychainKey

        // 1. No credentials → typed error decision + thrown typed error (no fake data).
        FakeKeychain.shared.setSecrets([:])
        let router = AIRouter(settings: AISettings())
        check("no-creds text decision",
              await router.routingDecision(for: .text, bridgeReachable: false),
              .error(.noTextProviderConfigured))
        do {
            _ = try await router.askAssistant(prompt: "γεια", contextEntries: [], agentMemory: nil)
            fail("no-creds askAssistant must throw, not fabricate a reply")
        } catch let error as NSError {
            check("no-creds thrown domain", error.domain, AIErrorTaxonomy.directDomain)
            check("no-creds thrown code", error.code, 7204)
            let message = error.localizedDescription
            check("no-creds message is the static reason",
                  message, AIRoutingFailureReason.noTextProviderConfigured.userMessage)
        } catch {
            fail("no-creds askAssistant threw unexpected type: \(error)")
        }

        // 2. Hermes token only → .hermes primary; askAssistant reaches HERMES.
        FakeKeychain.shared.setSecrets([hermesKey: "dummy-hermes-token-not-real"])
        let hermesRouter = AIRouter(settings: AISettings())
        check("hermes-only text decision",
              await hermesRouter.routingDecision(for: .text, bridgeReachable: false), .hermes)
        check("hermes-only askAssistant routes to HERMES",
              (try? await hermesRouter.askAssistant(prompt: "γεια", contextEntries: [], agentMemory: nil))?.reply,
              "HERMES-STUB-REPLY")

        // 3. Direct key only → .direct fallback; askAssistant reaches DIRECT.
        FakeKeychain.shared.setSecrets([directKey: "dummy-direct-key-not-real"])
        let directRouter = AIRouter(settings: AISettings())
        check("direct-only text decision",
              await directRouter.routingDecision(for: .text, bridgeReachable: false), .direct)
        check("direct-only askAssistant routes to DIRECT",
              (try? await directRouter.askAssistant(prompt: "γεια", contextEntries: [], agentMemory: nil))?.reply,
              "DIRECT-STUB-REPLY")

        // 4. Both present → .hermes (primary wins over the fallback).
        FakeKeychain.shared.setSecrets([
            hermesKey: "dummy-hermes-token-not-real",
            directKey: "dummy-direct-key-not-real",
        ])
        let bothRouter = AIRouter(settings: AISettings())
        check("both-present text decision",
              await bothRouter.routingDecision(for: .text, bridgeReachable: false), .hermes)

        // 5. Voice/vision decisions follow the live bridgeReachable signal.
        check("voice+bridge-ok", await bothRouter.routingDecision(for: .voice, bridgeReachable: true), .bridgeVoice)
        check("voice+bridge-down", await bothRouter.routingDecision(for: .voice, bridgeReachable: false),
              .error(.bridgeUnavailable))
        check("vision+bridge-ok", await bothRouter.routingDecision(for: .vision, bridgeReachable: true), .bridgeVision)
        check("vision+bridge-down", await bothRouter.routingDecision(for: .vision, bridgeReachable: false),
              .error(.bridgeUnavailable))

        // 6. Legacy chat-vision path still delegates through the same policy (hermes primary).
        check("askWhatAmISeeing routes to HERMES",
              try? await bothRouter.askWhatAmISeeing(imageData: Data([0xFF, 0xD8]), customQuestion: nil),
              "HERMES-DESCRIBE-STUB")

        print(failures == 0 ? "ROUTER-PROBE: ALL PASS" : "ROUTER-PROBE: \(failures) FAILURES")
        exit(failures == 0 ? 0 : 1)
    }

    static func check<T: Equatable>(_ name: String, _ got: T?, _ want: T?) {
        if let got, got == want {
            print("PASS \(name)")
        } else {
            failures += 1
            print("FAIL \(name): got \(String(describing: got)), want \(String(describing: want))")
        }
    }

    static func fail(_ message: String) {
        failures += 1
        print("FAIL \(message)")
    }
}