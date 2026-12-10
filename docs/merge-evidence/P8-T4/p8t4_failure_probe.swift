import Foundation
import R0lling
import RollingCaptureKit

// P8-T4 G4 independent probe (R4): black-box failure injection against the
// PRODUCTION AI stack — real AIRouter/HermesConnector/DirectAPIConnector/
// AIHTTPClient from the built archive (public API only), real KeychainSecretStore
// with unique probe keys, mock provider on 127.0.0.1:18804 (R14 disposable,
// dummy token only; live :18790 NEVER contacted).
//
// Phases:
//   router        — no-provider typed 7204 (honest message, no fabricated reply);
//                   voice/vision bridge-down typed decisions; DirectAPIConnector
//                   empty-model typed 7009 BEFORE any network.
//   mock          — H-P8T3-2 wiring E2E (mode prompt in the system role of the
//                   captured WIRE body, user text clean); empty-content/malformed
//                   → typed 7107 (never silent success); flaky503 → bounded 3
//                   attempts + typed 7102; dead port → typed 7106.
//   timeout       — slow provider (21s > hermes 20s timeout) → bounded retries →
//                   typed 7106 (~62s; no infinite loop, no fabricated answer).
//   signal <port> — live HTTP reachability → routingDecision(.voice) (bridge lifecycle).
//
// R7: dummy credentials only ("p8t4-dummy-token-not-real"); probe Keychain keys
// are unique (p8t4.probe.*) and deleted at the end — the user's real keys are
// never read, written or deleted.

@main
struct P8T4FailureProbe {
    static var failures = 0

    static let mockBase = "http://127.0.0.1:18804/v1"
    static let mockControl = "http://127.0.0.1:18804/__control"
    static let mockState = "http://127.0.0.1:18804/__state"
    static let capturedBodyPath = "/tmp/p8t4-captured-body.json"
    static let probeHermesKey = "p8t4.probe.hermes"
    static let probeDirectKey = "p8t4.probe.direct"
    static let dummyToken = "p8t4-dummy-token-not-real"

    static func main() async {
        let args = CommandLine.arguments
        guard args.count >= 2 else {
            print("usage: p8t4-failure-probe <router|mock|timeout|signal <port>>")
            exit(2)
        }
        defer { cleanupProbeKeys() }
        switch args[1] {
        case "router":
            await routerPhase()
        case "mock":
            await mockPhase()
        case "timeout":
            await timeoutPhase()
        case "signal":
            guard args.count >= 3, let port = Int(args[2]) else { exit(2) }
            await signalPhase(port: port)
        default:
            exit(2)
        }
        print(failures == 0 ? "PROBE: ALL PASS" : "PROBE: \(failures) FAILURES")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: - Phases

    static func routerPhase() async {
        // Deterministic "no provider": unique keys, ensured absent (real Keychain;
        // retrieve of a missing item is nil — same determinism as the unit tests).
        try? KeychainSecretStore.deleteChecked(forKey: probeHermesKey)
        try? KeychainSecretStore.deleteChecked(forKey: probeDirectKey)
        var settings = AISettings()
        settings.hermesTokenKeychainKey = probeHermesKey
        settings.directAPIKeyKeychainKey = probeDirectKey

        // 1. No provider → typed 7204, honest static message, NO fabricated reply.
        let router = AIRouter(settings: settings)
        do {
            _ = try await router.askAssistant(prompt: "γεια", contextEntries: [], agentMemory: nil)
            fail("no-provider askAssistant must throw, never fabricate a reply")
        } catch let error as NSError {
            check("no-provider domain", error.domain, AIErrorTaxonomy.directDomain)
            check("no-provider code (promoted 7204)", error.code, 7204)
            check("no-provider honest message", error.localizedDescription,
                  AIRoutingFailureReason.noTextProviderConfigured.userMessage)
        } catch {
            fail("no-provider unexpected error type: \(error)")
        }

        // 2. Bridge-down voice/vision → typed error decisions (P4-T2 alignment:
        //    the runtime Apple-STT fallback stays owned by SpeechManager).
        check("voice bridge-down decision",
              await router.routingDecision(for: .voice, bridgeReachable: false),
              .error(.bridgeUnavailable))
        check("vision bridge-down decision",
              await router.routingDecision(for: .vision, bridgeReachable: false),
              .error(.bridgeUnavailable))

        // 3. DirectAPIConnector empty model → typed 7009 BEFORE any network
        //    (the URL is deliberately valid-looking; the guard must fire first).
        let direct = DirectAPIConnector(
            baseURLString: "https://direct-p8t4.test/v1",
            modelName: "   ",
            apiKey: dummyToken
        )
        do {
            _ = try await direct.generateReply(payload: AIRequestPayload(prompt: "γεια"))
            fail("empty-model must throw, not send an empty-model request")
        } catch let error as NSError {
            check("empty-model domain", error.domain, AIErrorTaxonomy.directDomain)
            check("empty-model code (new 7009)", error.code, 7009)
        } catch {
            fail("empty-model unexpected error type: \(error)")
        }
    }

    static func mockPhase() async {
        // --- H-P8T3-2 wiring E2E: the mode prompt rides the system role of the
        // --- WIRE body through production AIRouter → HermesConnector → HTTP.
        try? KeychainSecretStore.store(value: dummyToken, forKey: probeHermesKey)
        var settings = AISettings()
        settings.hermesBaseURL = mockBase
        settings.hermesTokenKeychainKey = probeHermesKey
        settings.directAPIKeyKeychainKey = probeDirectKey // absent → hermes primary
        await control(mode: "ok", reset: true)
        let router = AIRouter(settings: settings)
        do {
            let result = try await router.askAssistant(
                prompt: "μετάφρασε αυτό", contextEntries: [], agentMemory: nil, mode: .translate
            )
            check("wiring reply from mock", result.reply, "P8T4-MOCK-REPLY")
        } catch {
            fail("wiring askAssistant threw: \(error)")
        }
        verifyCapturedWireBody()

        let hermes = HermesConnector(baseURLString: mockBase, authToken: dummyToken)

        // --- empty content → typed 7107, never silent success.
        await control(mode: "empty-content", reset: true)
        do {
            let result = try await hermes.generateReply(payload: AIRequestPayload(prompt: "γεια"))
            fail("empty content must throw typed error, not return silently (got \(result.reply))")
        } catch let error as NSError {
            check("empty-content domain", error.domain, AIErrorTaxonomy.hermesDomain)
            check("empty-content code", error.code, 7107)
        } catch {
            fail("empty-content unexpected error: \(error)")
        }

        // --- malformed JSON → typed 7107.
        await control(mode: "malformed", reset: true)
        do {
            let result = try await hermes.generateReply(payload: AIRequestPayload(prompt: "γεια"))
            fail("malformed response must throw typed error (got \(result.reply))")
        } catch let error as NSError {
            check("malformed code", error.code, 7107)
        } catch {
            fail("malformed unexpected error: \(error)")
        }

        // --- flaky 503 → bounded retries: exactly 3 requests, then typed 7102.
        await control(mode: "flaky503", reset: true)
        do {
            let result = try await hermes.generateReply(payload: AIRequestPayload(prompt: "γεια"))
            fail("503 endpoint must not silently succeed (got \(result.reply))")
        } catch let error as NSError {
            check("503 code", error.code, 7102)
        } catch {
            fail("503 unexpected error: \(error)")
        }
        let count = await mockCount()
        check("503 bounded attempts (server-observed)", count, 3)

        // --- dead port → typed 7106 (connection refused; bounded, then retryExhausted).
        let dead = HermesConnector(baseURLString: "http://127.0.0.1:9/v1", authToken: dummyToken)
        do {
            let result = try await dead.generateReply(payload: AIRequestPayload(prompt: "γεια"))
            fail("dead port must throw (got \(result.reply))")
        } catch let error as NSError {
            check("dead-port domain", error.domain, AIErrorTaxonomy.hermesDomain)
            check("dead-port code (retryExhausted)", error.code, 7106)
        } catch {
            fail("dead-port unexpected error: \(error)")
        }
    }

    static func timeoutPhase() async {
        // Slow provider sleeps 21s > hermes 20s timeout → each attempt times out;
        // bounded retries (3 attempts + 0.4/0.8s backoff ≈ 61s) → typed 7106.
        await control(mode: "slow", reset: true, slowSeconds: 21)
        let hermes = HermesConnector(baseURLString: mockBase, authToken: dummyToken)
        let start = Date()
        do {
            let result = try await hermes.generateReply(payload: AIRequestPayload(prompt: "γεια"))
            fail("timed-out provider must not silently succeed (got \(result.reply))")
        } catch let error as NSError {
            check("timeout domain", error.domain, AIErrorTaxonomy.hermesDomain)
            check("timeout code (retryExhausted)", error.code, 7106)
        } catch {
            fail("timeout unexpected error: \(error)")
        }
        let elapsed = Date().timeIntervalSince(start)
        print("timeout phase elapsed: \(String(format: "%.1f", elapsed))s (expect >= 60: 3 x 20s timeout + backoff)")
        check("timeout bounded wall time", elapsed >= 60, true)
        let count = await mockCount()
        check("timeout attempts reached server", count >= 1, true)
    }

    static func signalPhase(port: Int) async {
        // Derive bridgeReachable from a live HTTP probe (bridge /health needs no auth).
        var reachable = false
        if let url = URL(string: "http://127.0.0.1:\(port)/health") {
            var request = URLRequest(url: url)
            request.timeoutInterval = 2
            if let (_, response) = try? await URLSession.shared.data(for: request),
               (response as? HTTPURLResponse)?.statusCode == 200 {
                reachable = true
            }
        }
        print("signal port=\(port) reachable=\(reachable)")
        let router = AIRouter(settings: AISettings())
        let decision = await router.routingDecision(for: .voice, bridgeReachable: reachable)
        if reachable {
            check("bridge UP voice decision", decision, .bridgeVoice)
        } else {
            check("bridge DOWN voice decision", decision, .error(.bridgeUnavailable))
            if case .error(let reason) = decision {
                print("bridge-down user message: \(reason.userMessage)")
            }
        }
    }

    // MARK: - Wire-body verification (H-P8T3-2)

    static func verifyCapturedWireBody() {
        guard let bodyData = try? Data(contentsOf: URL(fileURLWithPath: capturedBodyPath)),
              let json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any],
              let messages = json["messages"] as? [[String: Any]],
              let first = messages.first,
              let role = first["role"] as? String,
              let systemContent = first["content"] as? String else {
            fail("could not read/parse captured wire body")
            return
        }
        check("wire first role is system", role, "system")
        check("wire system prompt is the mode prompt (H-P8T3-2)",
              systemContent.contains("Greek <-> English translation"), true)
        let userText = (messages.last?["content"] as? String) ?? ""
        check("wire user text has no [Mode: pollution", userText.contains("[Mode:"), false)
        check("wire user text present", userText.contains("μετάφρασε αυτό"), true)
    }

    // MARK: - Mock control helpers

    static func control(mode: String, reset: Bool, slowSeconds: Double? = nil) async {
        var payload: [String: Any] = ["mode": mode, "reset": reset]
        if let slowSeconds { payload["slow_seconds"] = slowSeconds }
        var request = URLRequest(url: URL(string: mockControl)!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        _ = try? await URLSession.shared.data(for: request)
    }

    static func mockCount() async -> Int {
        guard let (data, _) = try? await URLSession.shared.data(from: URL(string: mockState)!),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let count = json["count"] as? Int else { return -1 }
        return count
    }

    static func cleanupProbeKeys() {
        try? KeychainSecretStore.deleteChecked(forKey: probeHermesKey)
        try? KeychainSecretStore.deleteChecked(forKey: probeDirectKey)
    }

    // MARK: - Check helpers (P8-T1 probe pattern)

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