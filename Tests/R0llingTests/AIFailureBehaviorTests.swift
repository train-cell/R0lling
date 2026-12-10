import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import R0lling
import RollingCaptureKit

// P8-T4 (master plan §8): «Καθαρά error states, χωρίς ψευδοδεδομένα».
// Contract: Model missing → error state · timeout → bounded retry policy ·
// καμία εφεύρεση απάντησης (never fabricate an answer).
//
// This file lives in R0llingTests because the seams under test (AIRouter,
// HermesConnector/DirectAPIConnector, AIHTTPClient, OpenAIChatRequestBuilder) are
// in the R0lling module — RollingCaptureKitTests cannot import R0lling
// (Package.swift target deps; plan §4 boundary). The dispatch pinned the file to
// Tests/RollingCaptureKitTests; this is the exact mirror of DEV-11 (P8-T3 added
// Tests/R0llingTests/ModePromptSystemRoleTests.swift for the same mechanical
// necessity, orchestrator-approved). Documented narrow amendment.
//
// Test map (dispatch contract items):
//   (a) model/provider missing → typed error state, honest message, NO fabricated reply
//   (b) timeout → bounded retry policy (attempts + backoff cap; no infinite loop)
//   (c) empty/malformed provider response → typed error, never silent success
//   (d) bridge-down voice path → error state aligned with SpeechPipeline fallback (P4-T2)
//   (e) systemPrompt flows through askAssistant (H-P8T3-2 pinned)

// MARK: - Shared stubs (established AIHTTPClientTests URLProtocol pattern)

private final class P8T4AttemptCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func reset() {
        lock.lock(); value = 0; lock.unlock()
    }

    func advance() {
        lock.lock(); value += 1; lock.unlock()
    }

    func currentValue() -> Int {
        lock.lock(); defer { lock.unlock() }
        return value
    }
}

/// Always fails the request with a transport timeout — drives the retry loop's
/// generic (non-HTTP) failure branch, exactly like a real `URLError.timedOut`.
private final class P8T4AlwaysTimeoutProtocol: URLProtocol {
    static let counter = P8T4AttemptCounter()

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "p8t4-timeout.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.counter.advance()
        client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
    }

    override func stopLoading() {}
}

/// Always answers with a fixed HTTP status (default 503) — drives the retryable /
/// fail-fast status branches. Counts every request so attempt bounds are observable.
private final class P8T4FixedStatusProtocol: URLProtocol {
    static let counter = P8T4AttemptCounter()
    static var statusCode = 503

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "p8t4-status.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.counter.advance()
        guard let url = request.url,
              let response = HTTPURLResponse(
                url: url,
                statusCode: Self.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: nil
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Records the last payload a connector received — proves what the router put on
/// the wire contract (systemPrompt wiring, H-P8T3-2) without any network.
private final class P8T4PayloadCapturingConnector: AIConnectorProtocol, @unchecked Sendable {
    let providerType: AIProviderType = .hermes

    private let lock = NSLock()
    private var recordedPayload: AIRequestPayload?

    var lastPayload: AIRequestPayload? {
        lock.lock(); defer { lock.unlock() }
        return recordedPayload
    }

    func generateReply(payload: AIRequestPayload) async throws -> AIResponseResult {
        lock.lock(); recordedPayload = payload; lock.unlock()
        return AIResponseResult(reply: "P8T4-STUB-REPLY")
    }

    func describeImage(imageData: Data, question: String?) async throws -> String { "P8T4-STUB-DESCRIBE" }

    func summarizeDay(entries: [JournalEntry]) async throws -> String { "P8T4-STUB-SUMMARY" }
}

/// Server-STT fakes for the P4-T2 fallback-contract alignment tests.
private struct P8T4ThrowingSTTClient: ServerSTTTranscribing {
    func transcribe(wavData: Data, language: String) async throws -> ServerSTTResult {
        throw URLError(.notConnectedToInternet)
    }
}

private struct P8T4EmptyTranscriptSTTClient: ServerSTTTranscribing {
    func transcribe(wavData: Data, language: String) async throws -> ServerSTTResult {
        ServerSTTResult(text: "   ", engine: "fake")
    }
}

// MARK: - (a) Model/provider missing → typed error state, no fabricated reply

final class AIFailureBehaviorMissingProviderTests: XCTestCase {

    /// Unique Keychain keys no test ever stores → deterministic "no provider"
    /// availability signals (Keychain retrieve of a missing item is nil in both
    /// the real-Keychain and the UserDefaults-fallback test modes).
    private func routerWithoutProviders() -> AIRouter {
        let settings = AISettings(
            directAPIKeyKeychainKey: "p8t4.absent.direct",
            hermesTokenKeychainKey: "p8t4.absent.hermes"
        )
        return AIRouter(settings: settings)
    }

    func testAskAssistantWithoutAnyProviderThrowsTypedNoProviderError() async {
        let router = routerWithoutProviders()
        do {
            _ = try await router.askAssistant(prompt: "γεια", contextEntries: [], agentMemory: nil)
            XCTFail("A missing provider must throw a typed error, never fabricate a reply")
        } catch let error as NSError {
            XCTAssertEqual(error.domain, AIErrorTaxonomy.directDomain)
            // P8-T1 handoff item 1: the router's local 7204 is promoted into the taxonomy.
            XCTAssertEqual(error.code, AIErrorTaxonomy.routerNoProviderConfigured)
            XCTAssertEqual(error.code, 7204)
            // Honest UI-visible message: the static, secret-free policy reason
            // (AppState renders localizedDescription — read-only evidence AppState.swift:795-797).
            XCTAssertEqual(
                error.localizedDescription,
                AIRoutingFailureReason.noTextProviderConfigured.userMessage
            )
            XCTAssertTrue(AIErrorTaxonomy.isTypedAIError(error))
        } catch {
            XCTFail("Expected a typed NSError, received \(error)")
        }
    }

    func testTextRoutingDecisionWithoutProvidersIsTypedErrorNotFabrication() async {
        let router = routerWithoutProviders()
        let decision = await router.routingDecision(for: .text, bridgeReachable: false)
        XCTAssertEqual(decision, .error(.noTextProviderConfigured))
    }

    func testHermesConnectorWithEmptyTokenThrowsTypedErrorBeforeNetwork() async {
        let connector = HermesConnector(baseURLString: "https://hermes-p8t4.test/v1", authToken: "   ")
        do {
            _ = try await connector.generateReply(payload: AIRequestPayload(prompt: "γεια"))
            XCTFail("An empty Hermes token must throw, not reach the network")
        } catch let error as NSError {
            XCTAssertEqual(error.domain, AIErrorTaxonomy.hermesDomain)
            XCTAssertEqual(error.code, AIErrorTaxonomy.hermesEmptyToken) // 7104 (R3-012 pin)
        } catch {
            XCTFail("Expected a typed NSError, received \(error)")
        }
    }

    func testDirectConnectorWithEmptyKeyThrowsTypedErrorBeforeNetwork() async {
        let connector = DirectAPIConnector(
            baseURLString: "https://direct-p8t4.test/v1",
            modelName: "gpt-4o-mini",
            apiKey: ""
        )
        do {
            _ = try await connector.generateReply(payload: AIRequestPayload(prompt: "γεια"))
            XCTFail("An empty Direct API key must throw, not reach the network")
        } catch let error as NSError {
            XCTAssertEqual(error.domain, AIErrorTaxonomy.directDomain)
            XCTAssertEqual(error.code, AIErrorTaxonomy.directEmptyKey) // 7004 (R3-012 pin)
        } catch {
            XCTFail("Expected a typed NSError, received \(error)")
        }
    }

    /// NEW P8-T4 guard: a missing model name is a configuration error state, not
    /// a `"model": ""` round-trip to the provider (same class as the R3-012
    /// empty-key guard). The URL passes endpoint validation on purpose — the
    /// guard must fire BEFORE any network activity.
    func testDirectConnectorWithEmptyModelThrowsTypedErrorBeforeNetwork() async {
        let connector = DirectAPIConnector(
            baseURLString: "https://direct-p8t4.test/v1",
            modelName: "   ",
            apiKey: "p8t4-dummy-key-not-real"
        )
        do {
            _ = try await connector.generateReply(payload: AIRequestPayload(prompt: "γεια"))
            XCTFail("A missing model name must throw a typed error, not send an empty-model request")
        } catch let error as NSError {
            XCTAssertEqual(error.domain, AIErrorTaxonomy.directDomain)
            XCTAssertEqual(error.code, AIErrorTaxonomy.directEmptyModel) // NEW 7009
            XCTAssertEqual(error.code, 7009)
        } catch {
            XCTFail("Expected a typed NSError, received \(error)")
        }
    }
}

// MARK: - (b) timeout → bounded retry policy (attempts + backoff cap; no infinite loop)

final class AIFailureBehaviorRetryPolicyTests: XCTestCase {

    func testRetryPolicyProductionIsBounded() {
        let policy = AIRetryPolicy.production
        XCTAssertEqual(policy.maxRetryCount, 2)
        // Bounded by construction: initial attempt + maxRetryCount retries. No infinite loop.
        XCTAssertEqual(policy.totalAttempts, 3)
        XCTAssertTrue(policy.canRetry(attempt: 0))
        XCTAssertTrue(policy.canRetry(attempt: 1))
        XCTAssertFalse(policy.canRetry(attempt: 2), "the attempt bound must end the retry loop")
        XCTAssertFalse(policy.canRetry(attempt: 99))
    }

    func testRetryPolicyBackoffIsCappedExponential() {
        let policy = AIRetryPolicy.production
        // Aligned with the transport backoff SHAPE (ReconnectBackoff, P5-T1):
        // deterministic capped-exponential schedule — shorter than the WS reconnect
        // schedule because a request retry budget must not stall the UI for minutes.
        XCTAssertEqual(policy.delaySeconds(beforeRetryOfAttempt: 0), 0.4, accuracy: 0.0001)
        XCTAssertEqual(policy.delaySeconds(beforeRetryOfAttempt: 1), 0.8, accuracy: 0.0001)
        // Total function + cap (ReconnectBackoff pattern): out-of-range attempts clamp.
        XCTAssertEqual(
            policy.delaySeconds(beforeRetryOfAttempt: 99),
            policy.delaySeconds(beforeRetryOfAttempt: 1),
            accuracy: 0.0001
        )
        XCTAssertEqual(
            policy.delaySeconds(beforeRetryOfAttempt: -5),
            policy.delaySeconds(beforeRetryOfAttempt: 0),
            accuracy: 0.0001
        )
    }

    func testRetryPolicyRetryableStatuses() {
        let policy = AIRetryPolicy.production
        for status in [408, 425, 429, 500, 502, 503, 504] {
            XCTAssertTrue(policy.shouldRetry(httpStatus: status, attempt: 0), "status \(status) must be retryable")
        }
        for status in [400, 401, 403, 404, 422] {
            XCTAssertFalse(policy.shouldRetry(httpStatus: status, attempt: 0), "status \(status) must fail fast")
        }
        XCTAssertFalse(policy.shouldRetry(httpStatus: 503, attempt: 2), "the attempt bound wins over retryability")
        // Transport-level failures (timeout, connection refused) retry within the bound.
        XCTAssertTrue(policy.shouldRetry(httpStatus: nil, attempt: 1))
        XCTAssertFalse(policy.shouldRetry(httpStatus: nil, attempt: 2))
    }

    func testHTTPTimeoutConstantsAreDocumentedBounds() {
        // The per-request timeout bounds are part of the failure contract:
        // Direct 30s, Hermes 20s (AIHTTPClient). Pinned so a silent change is caught.
        XCTAssertEqual(AIHTTPClient.defaultTimeoutSeconds, 30.0)
        XCTAssertEqual(AIHTTPClient.hermesTimeoutSeconds, 20.0)
    }

    private func makeConfig() -> AIHTTPClient.RequestConfig {
        AIHTTPClient.RequestConfig(
            url: URL(string: "https://p8t4-timeout.test/v1/chat/completions")!,
            bearerToken: "p8t4-dummy-token-not-real",
            body: Data("{}".utf8),
            timeout: 5,
            errorDomain: AIErrorTaxonomy.directDomain,
            httpRejectedCode: AIErrorTaxonomy.directHTTPRejected,
            responseTooLargeCode: AIErrorTaxonomy.directResponseTooLarge,
            transportCode: AIErrorTaxonomy.directTransport,
            retryExhaustedCode: AIErrorTaxonomy.directRetryExhausted,
            httpRejectedMessagePrefix: "Rejected",
            transportMessage: "Transport failed"
        )
    }

    /// Same config but the URL host matches P8T4FixedStatusProtocol.canInit.
    private func makeStatusConfig() -> AIHTTPClient.RequestConfig {
        AIHTTPClient.RequestConfig(
            url: URL(string: "https://p8t4-status.test/v1/chat/completions")!,
            bearerToken: "p8t4-dummy-token-not-real",
            body: Data("{}".utf8),
            timeout: 5,
            errorDomain: AIErrorTaxonomy.directDomain,
            httpRejectedCode: AIErrorTaxonomy.directHTTPRejected,
            responseTooLargeCode: AIErrorTaxonomy.directResponseTooLarge,
            transportCode: AIErrorTaxonomy.directTransport,
            retryExhaustedCode: AIErrorTaxonomy.directRetryExhausted,
            httpRejectedMessagePrefix: "Rejected",
            transportMessage: "Transport failed"
        )
    }

    /// Timeout → bounded retries through the PRODUCTION loop → typed retryExhausted.
    /// Never silent success, never an infinite loop.
    func testPostJSONTimeoutRetriesBoundedThenThrowsTypedRetryExhausted() async {
        P8T4AlwaysTimeoutProtocol.counter.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [P8T4AlwaysTimeoutProtocol.self]
        let loader = BoundedURLSessionDataLoader(configuration: configuration)
        defer { loader.invalidate() }

        do {
            _ = try await AIHTTPClient.postJSON(makeConfig(), using: loader)
            XCTFail("A timed-out request must not silently succeed")
        } catch let error as NSError {
            XCTAssertEqual(error.domain, AIErrorTaxonomy.directDomain)
            XCTAssertEqual(error.code, AIErrorTaxonomy.directRetryExhausted) // 7006
            XCTAssertEqual(
                P8T4AlwaysTimeoutProtocol.counter.currentValue(), 3,
                "bounded: exactly maxRetryCount+1 attempts, then the typed error"
            )
        } catch {
            XCTFail("Expected a typed NSError, received \(error)")
        }
    }

    /// Retryable 503 → retries to the attempt bound, then the typed HTTP rejection
    /// (existing production behavior pinned: the final attempt throws httpRejected).
    func testPostJSONRetryableStatusRetriesToAttemptBoundThenThrowsTypedRejection() async {
        P8T4FixedStatusProtocol.statusCode = 503
        P8T4FixedStatusProtocol.counter.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [P8T4FixedStatusProtocol.self]
        let loader = BoundedURLSessionDataLoader(configuration: configuration)
        defer { loader.invalidate() }

        do {
            _ = try await AIHTTPClient.postJSON(makeStatusConfig(), using: loader)
            XCTFail("A permanently failing endpoint must not silently succeed")
        } catch let error as NSError {
            XCTAssertEqual(error.domain, AIErrorTaxonomy.directDomain)
            XCTAssertEqual(error.code, AIErrorTaxonomy.directHTTPRejected) // 7002
            XCTAssertEqual(
                P8T4FixedStatusProtocol.counter.currentValue(), 3,
                "bounded: exactly maxRetryCount+1 requests"
            )
        } catch {
            XCTFail("Expected a typed NSError, received \(error)")
        }
    }

    /// Non-retryable status (400) → fail fast: exactly ONE request, no retry storm.
    func testPostJSONNonRetryableStatusFailsFastWithoutRetry() async {
        P8T4FixedStatusProtocol.statusCode = 400
        P8T4FixedStatusProtocol.counter.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [P8T4FixedStatusProtocol.self]
        let loader = BoundedURLSessionDataLoader(configuration: configuration)
        defer { loader.invalidate() }

        do {
            _ = try await AIHTTPClient.postJSON(makeStatusConfig(), using: loader)
            XCTFail("A 400 rejection must not silently succeed")
        } catch let error as NSError {
            XCTAssertEqual(error.code, AIErrorTaxonomy.directHTTPRejected) // 7002
            XCTAssertEqual(
                P8T4FixedStatusProtocol.counter.currentValue(), 1,
                "a permanent rejection must fail fast — no retries"
            )
        } catch {
            XCTFail("Expected a typed NSError, received \(error)")
        }
    }
}

// MARK: - (c) empty/malformed provider response → typed error, never silent success

final class AIFailureBehaviorMalformedResponseTests: XCTestCase {

    private let neverAppears = "P8T4-SHOULD-NEVER-APPEAR"

    private func parse(_ data: Data) throws -> AIResponseResult {
        try OpenAIChatRequestBuilder.parseChatCompletionResponse(
            data: data,
            fallbackReply: neverAppears,
            referencedEntryIDs: [],
            invalidResponseDomain: AIErrorTaxonomy.hermesDomain,
            invalidResponseCode: AIErrorTaxonomy.hermesInvalidResponse
        )
    }

    private func assertTypedInvalid(_ data: Data, _ label: String) {
        do {
            let result = try parse(data)
            XCTFail("\(label): must throw a typed error, never return silently (got \(result.reply))")
        } catch let error as NSError {
            XCTAssertEqual(error.domain, AIErrorTaxonomy.hermesDomain)
            XCTAssertEqual(error.code, AIErrorTaxonomy.hermesInvalidResponse) // 7107
            XCTAssertFalse(
                error.localizedDescription.contains(neverAppears),
                "\(label): the dead fallbackReply parameter must never surface"
            )
        } catch {
            XCTFail("\(label): Expected a typed NSError, received \(error)")
        }
    }

    func testParseRejectsEmptyContentAsTypedError() {
        assertTypedInvalid(Data(#"{"choices":[{"message":{"content":"   "}}]}"#.utf8), "empty content")
    }

    func testParseRejectsMissingContentFieldAsTypedError() {
        assertTypedInvalid(Data(#"{"choices":[{"message":{}}]}"#.utf8), "missing content")
    }

    func testParseRejectsMissingChoicesAsTypedError() {
        assertTypedInvalid(Data(#"{"usage":{"total_tokens":1}}"#.utf8), "missing choices")
    }

    func testParseRejectsMalformedJSONAsTypedError() {
        assertTypedInvalid(Data("not-json-at-all".utf8), "malformed JSON")
    }

    /// Positive control: a valid response still parses (reply + tokens).
    func testParseAcceptsValidResponseWithTokens() throws {
        let data = Data(#"{"choices":[{"message":{"content":"Γεια σου!"}}],"usage":{"total_tokens":42}}"#.utf8)
        let result = try parse(data)
        XCTAssertEqual(result.reply, "Γεια σου!")
        XCTAssertEqual(result.tokensUsed, 42)
    }
}

// MARK: - (d) bridge-down voice path → error state aligned with P4-T2 fallback contract

final class AIFailureBehaviorVoiceBridgeDownTests: XCTestCase {

    func testVoiceRoutingWithBridgeDownIsTypedErrorNotFabrication() async {
        let router = AIRouter(settings: AISettings())
        let decision = await router.routingDecision(for: .voice, bridgeReachable: false)
        XCTAssertEqual(decision, .error(.bridgeUnavailable))
        if case .error(let reason) = decision {
            // Honest message: names the bridge requirement (static, secret-free).
            XCTAssertEqual(reason.userMessage, AIRoutingFailureReason.bridgeUnavailable.userMessage)
            XCTAssertTrue(reason.userMessage.contains("Bridge"))
        } else {
            XCTFail("bridge-down voice must be a typed error decision")
        }
        // Vision follows the same contract (same reason, no fabricated analysis route).
        let vision = await router.routingDecision(for: .vision, bridgeReachable: false)
        XCTAssertEqual(vision, .error(.bridgeUnavailable))
    }

    /// P4-T2 alignment: a server-STT transport failure (bridge down) classifies as
    /// `.fallbackRequired` — the Apple on-device STT fallback signal — NEVER a
    /// fabricated transcript. The runtime fallback stays owned by SpeechManager.
    func testServerSTTTransportFailureClassifiesAsFallbackRequired() async {
        let outcome = await ServerSTTPipeline.classify(
            wavData: Data([0x01, 0x02]),
            language: "el-GR",
            timeout: 2,
            client: P8T4ThrowingSTTClient()
        )
        guard case .fallbackRequired(.transportFailed) = outcome else {
            XCTFail("bridge-down STT must classify as fallbackRequired, got \(outcome)")
            return
        }
    }

    func testServerSTTEmptyTranscriptClassifiesAsFallbackRequired() async {
        let outcome = await ServerSTTPipeline.classify(
            wavData: Data([0x01, 0x02]),
            language: "el-GR",
            timeout: 2,
            client: P8T4EmptyTranscriptSTTClient()
        )
        guard case .fallbackRequired(.emptyTranscript) = outcome else {
            XCTFail("an empty transcript must classify as fallbackRequired, got \(outcome)")
            return
        }
    }

    func testServerSTTUnconfiguredClientIsFallbackNotFabrication() async {
        let outcome = await ServerSTTPipeline.classify(
            wavData: Data([0x01, 0x02]),
            language: "auto",
            timeout: 2,
            client: nil
        )
        guard case .fallbackRequired(.transportFailed) = outcome else {
            XCTFail("an unconfigured STT client must classify as fallbackRequired, got \(outcome)")
            return
        }
    }
}

// MARK: - (e) systemPrompt flows through askAssistant (H-P8T3-2 pinned)

final class AIFailureBehaviorSystemPromptWiringTests: XCTestCase {

    func testAskAssistantPassesModeSystemPromptToPayload() async throws {
        let connector = P8T4PayloadCapturingConnector()
        let router = AIRouter(settings: AISettings(), connectorOverrideForTesting: connector)

        _ = try await router.askAssistant(
            prompt: "μετάφρασε αυτό",
            contextEntries: [],
            agentMemory: nil,
            mode: .translate
        )

        // H-P8T3-2: the mode's system prompt rides AIRequestPayload.systemPrompt →
        // builder system role (P8-T3 seam). The wire-level proof is in G4.
        XCTAssertEqual(connector.lastPayload?.systemPrompt, ModePromptBuilder.systemPrompt(for: .translate))
        XCTAssertEqual(connector.lastPayload?.systemPrompt, "Greek <-> English translation")
        // User text is untouched (no "[Mode: …]" pollution — P8-T3 guard contract).
        XCTAssertEqual(connector.lastPayload?.prompt, "μετάφρασε αυτό")
    }

    func testAskAssistantWithoutModeLeavesSystemPromptNil() async throws {
        let connector = P8T4PayloadCapturingConnector()
        let router = AIRouter(settings: AISettings(), connectorOverrideForTesting: connector)

        _ = try await router.askAssistant(prompt: "γεια", contextEntries: [], agentMemory: nil)

        // nil systemPrompt → the connector's `?? defaultSystemPrompt` preserves the
        // default persona (P8-T3 empty-prompt semantics; AppState call sites unchanged).
        XCTAssertNil(connector.lastPayload?.systemPrompt)
    }

    func testAskAssistantWithModeStillHonorsContextAndMemorySettings() async throws {
        let connector = P8T4PayloadCapturingConnector()
        var settings = AISettings()
        settings.includeJournalInChat = false // OFF-by-default (P8-T2 contract) stays intact
        let router = AIRouter(settings: settings, connectorOverrideForTesting: connector)

        _ = try await router.askAssistant(
            prompt: "τι λέει το ημερολόγιο;",
            contextEntries: [JournalEntry(content: "μνήμη")],
            agentMemory: nil,
            mode: .general
        )

        XCTAssertEqual(connector.lastPayload?.systemPrompt, ModePromptBuilder.systemPrompt(for: .general))
        XCTAssertEqual(connector.lastPayload?.contextEntries.count, 0, "journal OFF-by-default must not regress")
    }
}