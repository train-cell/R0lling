import XCTest
@testable import RollingCaptureKit

// P5-T1 testable-transport tests (master plan §8 lines 486-494).
//
// Scope: the network seam extracted from ClaudeBridge so ALL channel-mode logic
// runs against a fake transport (design requirement 1). Wire shapes cross-checked
// against the read-only oracle ~/vision-bridge/bridge/server.py:
//   - inbound WS types: status (:1018,:1049,:1062), transcript (:1156),
//     thinking (:1140,:1168,:1187), reply + optional audio_url (:1193-1196)
//   - outbound WS: chat carries NO "type" field (:1065-1085 — the bridge treats
//     any untyped object as a chat turn), cancel (:1052), reset (:1042)
//   - Bearer auth via Authorization header only (:548-559); upload multipart
//     parts id/text/source/language/image/audio with exact 204 (:898-975)
//   - audio_url is a "/files/<hex>.wav" path (:1356)
// Complements TransportMessageParsingTests.swift (P2-T3: pure Codable wire types);
// this file covers the P5-T1 handoff items 1-6 from the P2-T3 evidence README.
//
// Token fixtures are obviously fake (R7). No live network: the fake transport and
// fake retry scheduler below are the only seams; event-driven callbacks are
// synchronized via waitUntil (ClaudeBridge marshals events to the main queue).

final class TransportTests: XCTestCase {

    // MARK: - Pure inbound parser (handoff item 1)

    func testParseStatusConnected() throws {
        let message = try BridgeMessageParser.parse(#"{"type":"status","status":"connected"}"#)
        XCTAssertEqual(message, .status("connected"))
    }

    /// The bridge also broadcasts status "session_reset" (:1049) and "model:<id>"
    /// (:789,:1062) plus free-form config status strings (:823).
    func testParseStatusVariants() throws {
        XCTAssertEqual(try BridgeMessageParser.parse(#"{"type":"status","status":"session_reset"}"#), .status("session_reset"))
        XCTAssertEqual(try BridgeMessageParser.parse(#"{"type":"status","status":"model:qwen4-fast"}"#), .status("model:qwen4-fast"))
    }

    func testParseTranscript() throws {
        let message = try BridgeMessageParser.parse(#"{"type":"transcript","id":"ws-1","text":"kalimera"}"#)
        XCTAssertEqual(message, .transcript("kalimera"))
    }

    func testParseReplyWithAudioURLPath() throws {
        let message = try BridgeMessageParser.parse(#"{"type":"reply","id":"ws-1","text":"apo se","audio_url":"/files/abc123.wav"}"#)
        XCTAssertEqual(message, .reply(text: "apo se", audioURLPath: "/files/abc123.wav"))
    }

    /// audio_url absent OR empty both normalize to nil (client treats empty as no
    /// audio — VisionBridgeClient.swift:245-249 pre-P5 behavior preserved).
    func testParseReplyAudioURLAbsentOrEmptyNormalizesToNil() throws {
        XCTAssertEqual(try BridgeMessageParser.parse(#"{"type":"reply","id":"x","text":"t"}"#), .reply(text: "t", audioURLPath: nil))
        XCTAssertEqual(try BridgeMessageParser.parse(#"{"type":"reply","id":"x","text":"t","audio_url":""}"#), .reply(text: "t", audioURLPath: nil))
    }

    func testParseThinking() throws {
        let message = try BridgeMessageParser.parse(#"{"type":"thinking","text":"Skeftomai..."}"#)
        XCTAssertEqual(message, .thinking("Skeftomai..."))
    }

    /// Unknown future types are surfaced as .unknown — the client ignores them
    /// safely (previous `default: break`, VisionBridgeClient.swift:257-258).
    func testParseUnknownTypeIsSurfacedNotThrown() throws {
        let message = try BridgeMessageParser.parse(#"{"type":"future_thing","text":"x"}"#)
        XCTAssertEqual(message, .unknown(type: "future_thing"))
    }

    /// Failure path: invalid / truncated JSON -> typed error (contract: no silent
    /// swallow inside the parser; the client decides to ignore).
    func testParseInvalidJSONThrowsTypedError() {
        XCTAssertThrowsError(try BridgeMessageParser.parse("not json")) { error in
            XCTAssertEqual(error as? BridgeMessageParseError, .invalidJSON)
        }
        XCTAssertThrowsError(try BridgeMessageParser.parse(#"{"type":"status","#)) { error in
            XCTAssertEqual(error as? BridgeMessageParseError, .invalidJSON)
        }
        XCTAssertThrowsError(try BridgeMessageParser.parse("")) { error in
            XCTAssertEqual(error as? BridgeMessageParseError, .invalidJSON)
        }
    }

    /// Failure path: valid JSON that is not an object (array/string/number/null).
    func testParseNonObjectJSONThrowsTypedError() {
        for payload in ["[1,2]", "\"str\"", "42", "null", "true"] {
            XCTAssertThrowsError(try BridgeMessageParser.parse(payload)) { error in
                XCTAssertEqual(error as? BridgeMessageParseError, .notAnObject, "payload: \(payload)")
            }
        }
    }

    /// Failure path: object without a usable string "type" (missing or wrong type).
    func testParseMissingTypeThrowsTypedError() {
        XCTAssertThrowsError(try BridgeMessageParser.parse(#"{"status":"connected"}"#)) { error in
            XCTAssertEqual(error as? BridgeMessageParseError, .missingType)
        }
        XCTAssertThrowsError(try BridgeMessageParser.parse(#"{"type":42}"#)) { error in
            XCTAssertEqual(error as? BridgeMessageParseError, .missingType)
        }
    }

    /// Field coercion matches the pre-P5 `as? String ?? ""` behavior (:224,:236,:242,:254):
    /// missing/wrong-typed text fields decode as empty strings, never throw.
    func testParseMissingTextFieldsYieldEmptyStrings() throws {
        XCTAssertEqual(try BridgeMessageParser.parse(#"{"type":"status"}"#), .status(""))
        XCTAssertEqual(try BridgeMessageParser.parse(#"{"type":"transcript"}"#), .transcript(""))
        XCTAssertEqual(try BridgeMessageParser.parse(#"{"type":"reply"}"#), .reply(text: "", audioURLPath: nil))
        XCTAssertEqual(try BridgeMessageParser.parse(#"{"type":"thinking"}"#), .thinking(""))
    }

    /// Parse error descriptions are structural only — they never embed frame
    /// content (R7: no payload/token material in error strings).
    func testParseErrorDescriptionsAreStructural() {
        for error: BridgeMessageParseError in [.invalidJSON, .notAnObject, .missingType] {
            let description = error.errorDescription ?? ""
            XCTAssertFalse(description.isEmpty)
            XCTAssertFalse(description.contains("{"))
        }
    }

    // MARK: - Pure outbound builders (handoff items 2-3)

    /// Chat payload carries NO "type" key — server.py:1065-1085 treats any untyped
    /// WS object as a chat turn. Image is optional base64 (:1076-1083).
    func testChatPayloadShape() {
        let payload = BridgeOutboundMessage.chat(id: "ios-1", text: "geia", source: "iphone", imageBase64: nil)
        XCTAssertEqual(payload["id"] as? String, "ios-1")
        XCTAssertEqual(payload["text"] as? String, "geia")
        XCTAssertEqual(payload["source"] as? String, "iphone")
        XCTAssertNil(payload["type"], "chat payload must NOT carry a type field (server contract)")
        XCTAssertNil(payload["image"])

        let withImage = BridgeOutboundMessage.chat(id: "ios-2", text: "t", source: "rayban", imageBase64: "QUJD")
        XCTAssertEqual(withImage["image"] as? String, "QUJD")
    }

    func testCancelPayloadShape() {
        let payload = BridgeOutboundMessage.cancel(source: "rayban")
        XCTAssertEqual(payload["type"] as? String, "cancel")
        XCTAssertEqual(payload["source"] as? String, "rayban")
        XCTAssertEqual(payload.count, 2)
        let iphone = BridgeOutboundMessage.cancel(source: "iphone")
        XCTAssertEqual(iphone["source"] as? String, "iphone")
    }

    /// Reset includes "source" only when non-nil (VisionBridgeClient.swift:310-317
    /// pre-P5 behavior; server.py:1042-1049 resets all sources when absent).
    func testResetPayloadShape() {
        let withoutSource = BridgeOutboundMessage.reset(source: nil)
        XCTAssertEqual(withoutSource["type"] as? String, "reset")
        XCTAssertNil(withoutSource["source"])
        let withSource = BridgeOutboundMessage.reset(source: "iphone")
        XCTAssertEqual(withSource["type"] as? String, "reset")
        XCTAssertEqual(withSource["source"] as? String, "iphone")
    }

    func testEncodeJSONRoundTrip() throws {
        let payload = BridgeOutboundMessage.chat(id: "ios-9", text: "doku", source: "iphone", imageBase64: nil)
        let jsonString = BridgeOutboundMessage.encodeJSON(payload)
        XCTAssertNotNil(jsonString)
        let decoded = try JSONSerialization.jsonObject(with: Data((jsonString ?? "").utf8)) as? [String: Any]
        XCTAssertEqual(decoded?["id"] as? String, "ios-9")
        XCTAssertEqual(decoded?["text"] as? String, "doku")
    }

    // MARK: - Multipart body builders with injectable boundary (handoff item 4)

    /// Byte-exact pin of the image upload body (VisionBridgeClient.swift:328-348
    /// pre-P5 layout; server.py:919-975 parses parts by name). Expected bytes are
    /// built independently here via string concatenation.
    func testMultipartImageBodyExactBytes() {
        let boundary = "VisionBridge-TEST"
        let body = BridgeMultipartBody.imageBody(
            fields: [("id", "ios-1"), ("text", "perigrafe"), ("source", "iphone")],
            imageData: Data([0xFF, 0xD8, 0xFF]),
            boundary: boundary
        )
        var expected = Data()
        for (key, value) in [("id", "ios-1"), ("text", "perigrafe"), ("source", "iphone")] {
            expected.append("--\(boundary)\r\n".data(using: .utf8)!)
            expected.append("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".data(using: .utf8)!)
            expected.append("\(value)\r\n".data(using: .utf8)!)
        }
        expected.append("--\(boundary)\r\n".data(using: .utf8)!)
        expected.append("Content-Disposition: form-data; name=\"image\"; filename=\"frame.jpg\"\r\n".data(using: .utf8)!)
        expected.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        expected.append(Data([0xFF, 0xD8, 0xFF]))
        expected.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        XCTAssertEqual(body, expected)
    }

    /// Byte-exact pin of the audio upload body WITHOUT image (VisionBridgeClient.swift:366-395
    /// pre-P5 layout). Note the audio part is followed by a bare "\r\n" and the
    /// closing boundary has no leading CRLF.
    func testMultipartAudioBodyExactBytesWithoutImage() {
        let boundary = "VisionBridge-TEST"
        let audio = Data("RIFFfake".utf8)
        let body = BridgeMultipartBody.audioBody(
            fields: [("id", "ios-audio-1"), ("source", "rayban"), ("language", "auto")],
            audioData: audio,
            image: nil,
            boundary: boundary
        )
        var expected = Data()
        for (key, value) in [("id", "ios-audio-1"), ("source", "rayban"), ("language", "auto")] {
            expected.append("--\(boundary)\r\n".data(using: .utf8)!)
            expected.append("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".data(using: .utf8)!)
            expected.append("\(value)\r\n".data(using: .utf8)!)
        }
        expected.append("--\(boundary)\r\n".data(using: .utf8)!)
        expected.append("Content-Disposition: form-data; name=\"audio\"; filename=\"utterance.wav\"\r\n".data(using: .utf8)!)
        expected.append("Content-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        expected.append(audio)
        expected.append("\r\n".data(using: .utf8)!)
        expected.append("--\(boundary)--\r\n".data(using: .utf8)!)
        XCTAssertEqual(body, expected)
    }

    /// Audio body WITH optional image part (VisionBridgeClient.swift:386-392).
    func testMultipartAudioBodyWithImagePart() {
        let boundary = "VisionBridge-TEST"
        let audio = Data("RIFFfake".utf8)
        // UTF-8-safe image payload so the body can be inspected as a String.
        let image = Data("JFIFimg".utf8)
        let body = BridgeMultipartBody.audioBody(
            fields: [("id", "ios-audio-2"), ("source", "rayban"), ("language", "el")],
            audioData: audio,
            image: image,
            boundary: boundary
        )
        let text = String(data: body, encoding: .utf8) ?? ""
        XCTAssertTrue(text.contains("name=\"audio\"; filename=\"utterance.wav\""))
        XCTAssertTrue(text.contains("name=\"image\"; filename=\"frame.jpg\""))
        XCTAssertTrue(text.hasSuffix("\r\n--\(boundary)--\r\n"))
        // Image part sits between the audio part and the closing boundary.
        guard let audioRange = text.range(of: "RIFFfake") else { return XCTFail("audio payload missing") }
        guard let imageRange = text.range(of: "JFIFimg") else { return XCTFail("image payload missing") }
        XCTAssertGreaterThan(text.distance(from: text.startIndex, to: imageRange.lowerBound),
                             text.distance(from: text.startIndex, to: audioRange.upperBound))
    }

    /// Boundary is injectable (handoff item 4: runtime UUID stays at the call site).
    func testMultipartBoundaryIsInjectable() {
        let a = BridgeMultipartBody.imageBody(fields: [("id", "x")], imageData: Data(), boundary: "BOUND-A")
        let b = BridgeMultipartBody.imageBody(fields: [("id", "x")], imageData: Data(), boundary: "BOUND-B")
        XCTAssertNotEqual(a, b)
        XCTAssertTrue(String(data: a, encoding: .utf8)?.contains("--BOUND-A") == true)
        XCTAssertTrue(String(data: b, encoding: .utf8)?.contains("--BOUND-B") == true)
    }

    // MARK: - Reconnect backoff (handoff item 5, design requirement 3)

    /// Pins the production schedule: capped exponential 2s, 4s, 8s, 15s, 30s then
    /// capped forever (VisionBridgeClient.swift:521-523 pre-P5). Jitter policy as
    /// implemented: NONE (deterministic) — P5-T4 may inject jitter behind this seam.
    func testBackoffDefaultSchedulePinsCappedExponential() {
        XCTAssertEqual(ReconnectBackoff.defaultSchedule, [2.0, 4.0, 8.0, 15.0, 30.0])
        let backoff = ReconnectBackoff()
        XCTAssertEqual(backoff.delay(forAttempt: 1), 2.0)
        XCTAssertEqual(backoff.delay(forAttempt: 2), 4.0)
        XCTAssertEqual(backoff.delay(forAttempt: 3), 8.0)
        XCTAssertEqual(backoff.delay(forAttempt: 4), 15.0)
        XCTAssertEqual(backoff.delay(forAttempt: 5), 30.0)
        // Cap: attempts beyond the schedule never give up (mobile/elevator drops).
        XCTAssertEqual(backoff.delay(forAttempt: 6), 30.0)
        XCTAssertEqual(backoff.delay(forAttempt: 100), 30.0)
    }

    /// Attempt 5 is where the client surfaces the user-facing "check host/Tailscale"
    /// hint (VisionBridgeClient.swift:524-526 pre-P5).
    func testBackoffPersistentFailureAttemptIsFive() {
        XCTAssertEqual(ReconnectBackoff.persistentFailureAttempt, 5)
    }

    /// Schedule is injectable (test seam for P5-T4 scenarios).
    func testBackoffCustomSchedule() {
        let backoff = ReconnectBackoff(schedule: [0.5, 1.0])
        XCTAssertEqual(backoff.delay(forAttempt: 1), 0.5)
        XCTAssertEqual(backoff.delay(forAttempt: 2), 1.0)
        XCTAssertEqual(backoff.delay(forAttempt: 3), 1.0)
    }

    /// Total function: non-positive attempts clamp to the first entry (no crash).
    func testBackoffClampsNonPositiveAttempt() {
        let backoff = ReconnectBackoff()
        XCTAssertEqual(backoff.delay(forAttempt: 0), 2.0)
        XCTAssertEqual(backoff.delay(forAttempt: -3), 2.0)
    }

    // MARK: - Transport seam types (design requirements 1, 5)

    /// The connect request carries the Bearer token in HEADERS only — never in the
    /// URL (R7; P2-T3 F3: Foundation percent-decodes URL hosts, so URL strings are
    /// not a safe token carrier).
    func testConnectRequestKeepsTokenOutOfURL() {
        let request = VisionBridgeConnectRequest(
            url: URL(string: "ws://127.0.0.1:18799/ws")!,
            headers: ["Authorization": "Bearer test-token-not-real"]
        )
        XCTAssertFalse(request.url.absoluteString.contains("test-token-not-real"))
        XCTAssertEqual(request.headers["Authorization"], "Bearer test-token-not-real")
    }

    func testTransportErrorNoActiveSessionDescriptionIsTokenFree() {
        let description = VisionBridgeTransportError.noActiveSession.errorDescription ?? ""
        XCTAssertFalse(description.isEmpty)
        XCTAssertFalse(description.contains("test-token-not-real"))
    }

    // MARK: - Channel lifecycle against the fake transport (requirements 1, 4, 5)

    private func makeConfig(token: String = "test-token-not-real") -> ClaudeConfig {
        var config = ClaudeConfig()
        config.gatewayHost = "127.0.0.1"
        config.gatewayPort = 18799
        config.channelToken = token
        return config
    }

    private func decodeJSON(_ text: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }

    /// Connect puts the Bearer token in headers only; the URL stays token-free (R7).
    func testConnectEstablishesSessionWithBearerHeaderAndTokenFreeURL() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)

        bridge.connectWebSocket()

        XCTAssertEqual(fake.connectCalls.count, 1)
        guard fake.connectCalls.count == 1 else { return XCTFail("no connect request reached the transport") }
        let request = fake.connectCalls[0]
        XCTAssertEqual(request.url, URL(string: "ws://127.0.0.1:18799/ws")!)
        XCTAssertEqual(request.headers["Authorization"], "Bearer test-token-not-real")
        XCTAssertFalse(request.url.absoluteString.contains("test-token-not-real"))
    }

    /// Empty token omits the Authorization header entirely (pre-P5 behavior,
    /// VisionBridgeClient.swift:155-157).
    func testEmptyTokenOmitsAuthorizationHeader() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(token: ""), transport: fake, retryScheduler: scheduler.scheduler)

        bridge.connectWebSocket()

        XCTAssertEqual(fake.connectCalls.count, 1)
        guard fake.connectCalls.count == 1 else { return XCTFail("no connect request reached the transport") }
        XCTAssertNil(fake.connectCalls[0].headers["Authorization"])
    }

    func testStatusConnectedMarksConnected() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)
        bridge.connectWebSocket()

        var statuses: [String] = []
        bridge.onStatus = { statuses.append($0) }
        fake.deliver(#"{"type":"status","status":"connected"}"#)

        waitUntil { bridge.isConnected }
        XCTAssertTrue(bridge.isConnected)
        XCTAssertEqual(statuses, ["connected"])
    }

    /// reply.audio_url is a server path; the client resolves it against baseURL
    /// (VisionBridgeClient.swift:245-249 pre-P5; server.py:1356 emits "/files/<hex>.wav").
    func testReplyAudioURLResolvedAgainstBaseURL() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let config = makeConfig()
        let bridge = ClaudeBridge(config: config, transport: fake, retryScheduler: scheduler.scheduler)
        bridge.connectWebSocket()

        var received: (String, String?)?
        let done = expectation(description: "reply")
        bridge.onReply = { text, audioURL in received = (text, audioURL); done.fulfill() }
        fake.deliver(#"{"type":"reply","id":"x","text":"apo se","audio_url":"/files/abc123.wav"}"#)
        waitForExpectations(timeout: 2.0)

        XCTAssertEqual(received?.0, "apo se")
        XCTAssertEqual(received?.1, config.baseURL.absoluteString + "/files/abc123.wav")
    }

    /// Empty transcript text is skipped (pre-P5 `if !spoken.isEmpty`, :236-238).
    /// A canary frame proves the main queue drained before asserting absence.
    func testEmptyTranscriptIgnored() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)
        bridge.connectWebSocket()

        var transcripts: [String] = []
        var statuses: [String] = []
        bridge.onTranscript = { transcripts.append($0) }
        bridge.onStatus = { statuses.append($0) }
        fake.deliver(#"{"type":"transcript","id":"x","text":""}"#)
        fake.deliver(#"{"type":"status","status":"canary"}"#)

        waitUntil { statuses.contains("canary") }
        XCTAssertTrue(transcripts.isEmpty)
    }

    /// Malformed frames are ignored without killing the session (pre-P5 silent
    /// guard-else, :216-218) — now via the typed parser error at the client edge.
    func testInvalidJsonFrameIgnoredSessionSurvives() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)
        bridge.connectWebSocket()

        var statuses: [String] = []
        bridge.onStatus = { statuses.append($0) }
        fake.deliver("garbage{")
        fake.deliver("[1,2]")
        fake.deliver(#"{"status":"no-type"}"#)
        fake.deliver(#"{"type":"status","status":"canary"}"#)

        waitUntil { statuses.contains("canary") }
        XCTAssertEqual(statuses, ["canary"], "malformed frames must not produce status callbacks")
    }

    /// Unknown future types are ignored safely (pre-P5 `default: break`, :257-258).
    func testUnknownMessageTypeIgnoredSafely() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)
        bridge.connectWebSocket()

        var statuses: [String] = []
        bridge.onStatus = { statuses.append($0) }
        fake.deliver(#"{"type":"future_thing","text":"x"}"#)
        fake.deliver(#"{"type":"status","status":"canary"}"#)

        waitUntil { statuses.contains("canary") }
        XCTAssertEqual(statuses, ["canary"])
    }

    /// Disconnect mid-utterance: transcript already delivered, then the session
    /// fails -> disconnected state, onDisconnect + "Connection lost" error, dead
    /// session torn down (no zombie), reconnect scheduled at 2s.
    func testDisconnectMidUtteranceTearsDownSessionAndSchedulesReconnect() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)
        bridge.connectWebSocket()
        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge.isConnected }

        var transcripts: [String] = []
        var disconnectCount = 0
        var errorMessages: [String] = []
        bridge.onTranscript = { transcripts.append($0) }
        bridge.onDisconnect = { disconnectCount += 1 }
        bridge.onError = { errorMessages.append($0) }

        fake.deliver(#"{"type":"transcript","id":"x","text":"enosi logo"}"#)
        fake.deliver(#"{"type":"status","status":"canary"}"#)
        waitUntil { transcripts.count == 1 }

        fake.fail(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "connection lost mid-turn"]))
        // attemptReconnect is the last step of session-lost handling: wait for it.
        waitUntil { !scheduler.delays.isEmpty }

        XCTAssertFalse(bridge.isConnected)
        XCTAssertEqual(transcripts, ["enosi logo"])
        XCTAssertEqual(disconnectCount, 1)
        XCTAssertTrue(errorMessages.contains { $0.contains("Connection lost") }, "got: \(errorMessages)")
        XCTAssertEqual(fake.cancelCalls, 1, "dead session must be torn down (no zombie tasks)")
        XCTAssertEqual(scheduler.delays, [2.0])
    }

    /// Full backoff schedule through the real client path with a fake scheduler:
    /// attempts 1-5 -> 2s, 4s, 8s, 15s, 30s; attempt 5 adds the user hint.
    func testReconnectSchedulePinsThroughFakeScheduler() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)
        bridge.connectWebSocket()
        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge.isConnected }

        var errorMessages: [String] = []
        bridge.onError = { errorMessages.append($0) }

        let expectedDelays: [TimeInterval] = [2.0, 4.0, 8.0, 15.0, 30.0]
        for (index, expectedDelay) in expectedDelays.enumerated() {
            fake.fail(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "drop \(index)"]))
            waitUntil { scheduler.delays.count == index + 1 }
            XCTAssertEqual(scheduler.delays, Array(expectedDelays.prefix(index + 1)))
            scheduler.fireLatestPending() // synchronous reconnect attempt
            XCTAssertEqual(fake.connectCalls.count, index + 2)
        }
        XCTAssertTrue(
            errorMessages.contains { $0.contains("Check host/Tailscale") },
            "attempt-5 user hint must fire, got: \(errorMessages)"
        )
    }

    /// A pending reconnect must not fire after disconnect (cancel semantics).
    func testDisconnectCancelsPendingReconnect() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)
        bridge.connectWebSocket()
        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge.isConnected }

        fake.fail(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "drop"]))
        waitUntil { !scheduler.delays.isEmpty }

        bridge.disconnect()
        XCTAssertEqual(fake.cancelCalls, 2, "session-lost teardown + manual disconnect")

        scheduler.fireLatestPending() // stale retry fires after disconnect
        XCTAssertEqual(fake.connectCalls.count, 1, "cancelled reconnect must not run")
    }

    /// Duplicate connect supersedes the previous session; stale events from the
    /// superseded handler are dropped by the generation guard, and the new session
    /// keeps working.
    func testDuplicateConnectSupersedesStaleSession() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)

        bridge.connectWebSocket() // generation 1
        bridge.connectWebSocket() // generation 2 (duplicate)
        XCTAssertEqual(fake.connectCalls.count, 2)

        var statuses: [String] = []
        bridge.onStatus = { statuses.append($0) }

        // Stale "connected" from the superseded generation must be ignored.
        fake.deliverViaSuperseded(#"{"type":"status","status":"connected"}"#)
        fake.deliver(#"{"type":"status","status":"canary"}"#)
        waitUntil { statuses.contains("canary") }

        XCTAssertFalse(bridge.isConnected, "stale superseded event must not mark connected")
        XCTAssertEqual(statuses, ["canary"])

        // The current session still works.
        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge.isConnected }
        XCTAssertTrue(bridge.isConnected)
    }

    /// Characterization (pre-P5 disconnect(), :164-178): onDisconnect fires on
    /// every disconnect() call; transport.cancel() is idempotent by contract.
    func testDisconnectFiresCallbackEveryTimeAndTransportCancelIsIdempotent() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)
        bridge.connectWebSocket()
        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge.isConnected }

        var disconnectCount = 0
        bridge.onDisconnect = { disconnectCount += 1 }

        bridge.disconnect()
        XCTAssertEqual(disconnectCount, 1)
        XCTAssertFalse(bridge.isConnected)
        XCTAssertEqual(fake.cancelCalls, 1)

        bridge.disconnect() // second manual disconnect
        XCTAssertEqual(disconnectCount, 2)
        XCTAssertEqual(fake.cancelCalls, 2)

        // Sending after disconnect takes the notConnected path.
        var errorMessages: [String] = []
        bridge.onError = { errorMessages.append($0) }
        bridge.sendMessage(text: "geia")
        XCTAssertEqual(errorMessages, ["Not connected to Vision Bridge"])
    }

    /// cancel/reset frames travel through the transport with exact wire shapes;
    /// resetConversation is idempotent (repeated resets, conversationId stays nil).
    func testCancelAndResetPayloadsViaTransport() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)
        bridge.connectWebSocket()

        bridge.sendCancel()
        XCTAssertEqual(fake.sentTexts.count, 1)
        guard fake.sentTexts.count >= 1 else { return XCTFail("no frame sent") }
        let cancelFrame = decodeJSON(fake.sentTexts[0])
        XCTAssertEqual(cancelFrame["type"] as? String, "cancel")
        XCTAssertEqual(cancelFrame["source"] as? String, "rayban")

        bridge.sendReset(source: "iphone")
        XCTAssertEqual(fake.sentTexts.count, 2)
        guard fake.sentTexts.count >= 2 else { return XCTFail("no reset frame sent") }
        let resetFrame = decodeJSON(fake.sentTexts[1])
        XCTAssertEqual(resetFrame["type"] as? String, "reset")
        XCTAssertEqual(resetFrame["source"] as? String, "iphone")

        bridge.resetConversation()
        XCTAssertEqual(fake.sentTexts.count, 3)
        guard fake.sentTexts.count >= 3 else { return XCTFail("no conversation reset frame sent") }
        let reset2 = decodeJSON(fake.sentTexts[2])
        XCTAssertEqual(reset2["type"] as? String, "reset")
        XCTAssertNil(reset2["source"])
        bridge.resetConversation() // idempotent second reset
        XCTAssertEqual(fake.sentTexts.count, 4)
        let reset3 = decodeJSON(fake.sentTexts[3])
        XCTAssertEqual(reset3["type"] as? String, "reset")
        XCTAssertNil(reset3["source"])
    }

    /// Send without a live session fails fast with notConnected; nothing is sent.
    func testSendWhileDisconnectedYieldsNotConnectedError() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)

        var errorMessages: [String] = []
        var failureError: Error?
        bridge.onError = { errorMessages.append($0) }
        bridge.sendMessage(text: "geia") { failureError = $0 }

        XCTAssertEqual(errorMessages, ["Not connected to Vision Bridge"])
        guard case ClaudeBridgeError.notConnected? = failureError else {
            return XCTFail("expected notConnected, got \(String(describing: failureError))")
        }
        XCTAssertEqual(fake.sentTexts.count, 0)
    }

    /// Outbound chat frame shape through the transport (no "type" key; base64 image).
    func testSendMessagePayloadShapeViaTransport() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)
        bridge.connectWebSocket()
        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge.isConnected }

        let image = Data([0x01, 0x02, 0x03])
        bridge.sendMessage(text: "geia", image: image, source: "rayban")

        XCTAssertEqual(fake.sentTexts.count, 1)
        guard fake.sentTexts.count == 1 else { return XCTFail("no chat frame sent") }
        let sent = decodeJSON(fake.sentTexts[0])
        XCTAssertEqual(sent["text"] as? String, "geia")
        XCTAssertEqual(sent["source"] as? String, "rayban")
        XCTAssertTrue((sent["id"] as? String)?.hasPrefix("ios-") == true)
        XCTAssertEqual(sent["image"] as? String, image.base64EncodedString())
        XCTAssertNil(sent["type"])
    }

    /// R7 leak sweep: across a full lifecycle (connect, status, reply, send,
    /// session loss, reconnect) the token appears ONLY in the Authorization
    /// header of connect requests — never in URLs, sent frames or callbacks.
    func testTokenNeverLeaksIntoCallbacksOrRequestArtifacts() {
        let token = "test-token-not-real"
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(token: token), transport: fake, retryScheduler: scheduler.scheduler)

        var emitted: [String] = []
        bridge.onStatus = { emitted.append($0) }
        bridge.onTranscript = { emitted.append($0) }
        bridge.onReply = { text, audioURL in emitted.append(text); if let audioURL { emitted.append(audioURL) } }
        bridge.onThinking = { emitted.append($0) }
        bridge.onError = { emitted.append($0) }

        bridge.connectWebSocket()
        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge.isConnected }
        fake.deliver(#"{"type":"transcript","id":"x","text":"geia sou"}"#)
        fake.deliver(#"{"type":"reply","id":"x","text":"kai se","audio_url":"/files/z.wav"}"#)
        fake.deliver(#"{"type":"thinking","text":"skeftomai"}"#)
        bridge.sendMessage(text: "another")
        fake.fail(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "cannot reach 127.0.0.1:18799"]))
        waitUntil { !scheduler.delays.isEmpty }
        scheduler.fireLatestPending()

        // Token appears only in connect-request headers, nowhere else.
        for request in fake.connectCalls {
            XCTAssertFalse(request.url.absoluteString.contains(token))
            XCTAssertEqual(request.headers["Authorization"], "Bearer \(token)")
        }
        for text in fake.sentTexts { XCTAssertFalse(text.contains(token)) }
        for text in emitted { XCTAssertFalse(text.contains(token), "token leaked into callback: \(text)") }
    }

    /// .failure + .closed for the same generation are deduplicated (pre-P5
    /// webSocket===nil guards, :200/:561); a new generation fires again.
    func testSessionLostEventsDeduplicatedPerGeneration() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)
        bridge.connectWebSocket()
        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge.isConnected }

        var disconnectCount = 0
        var errorMessages: [String] = []
        bridge.onDisconnect = { disconnectCount += 1 }
        bridge.onError = { errorMessages.append($0) }

        fake.fail(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "drop"]))
        fake.close() // same generation — must be deduplicated
        waitUntil { !scheduler.delays.isEmpty }

        XCTAssertEqual(disconnectCount, 1)
        XCTAssertEqual(errorMessages.count, 1, "only the .failure event reports an error")

        // New generation: loss fires again.
        scheduler.fireLatestPending()
        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge.isConnected }
        fake.fail(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "drop2"]))
        waitUntil { disconnectCount == 2 }
        XCTAssertEqual(errorMessages.count, 2)
    }

    /// Foreground wake probe: ping through the transport; a failed ping on the
    /// live session triggers session-lost handling ("Reconnecting after wake...").
    func testForegroundProbePingFailureTriggersReconnect() {
        let fake = FakeVisionBridgeTransport()
        let scheduler = FakeRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)
        bridge.connectWebSocket()
        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge.isConnected }

        bridge.ensureConnectedOnForeground() // healthy probe
        XCTAssertEqual(fake.pingCalls, 1)
        XCTAssertTrue(bridge.isConnected)

        var errorMessages: [String] = []
        bridge.onError = { errorMessages.append($0) }
        fake.pingError = NSError(domain: "test", code: 2, userInfo: [NSLocalizedDescriptionKey: "ping timeout"])
        bridge.ensureConnectedOnForeground() // failed probe
        XCTAssertEqual(fake.pingCalls, 2)

        waitUntil { !scheduler.delays.isEmpty }
        XCTAssertFalse(bridge.isConnected)
        XCTAssertTrue(
            errorMessages.contains { $0.contains("Reconnecting after wake") },
            "got: \(errorMessages)"
        )
    }
}
// MARK: - Test doubles

/// Fake transport implementing the VisionBridgeTransport contract: connect
/// supersedes (stale handlers are parked for stale-event tests), cancel is
/// idempotent, send/ping are total (noActiveSession error without a session).
final class FakeVisionBridgeTransport: VisionBridgeTransport {
    private(set) var connectCalls: [VisionBridgeConnectRequest] = []
    private(set) var cancelCalls = 0
    private(set) var sentTexts: [String] = []
    private(set) var pingCalls = 0
    private(set) var sessionActive = false
    var pingError: Error?

    private var currentHandler: ((VisionBridgeTransportEvent) -> Void)?
    /// Handlers parked by superseding connects — tests deliver stale events through these.
    private(set) var supersededHandlers: [(VisionBridgeTransportEvent) -> Void] = []

    func connect(request: VisionBridgeConnectRequest, handler: @escaping (VisionBridgeTransportEvent) -> Void) {
        connectCalls.append(request)
        if let old = currentHandler { supersededHandlers.append(old) }
        currentHandler = handler
        sessionActive = true
    }

    func send(text: String, completion: @escaping (Error?) -> Void) {
        guard sessionActive else { completion(VisionBridgeTransportError.noActiveSession); return }
        sentTexts.append(text)
        completion(nil)
    }

    func ping(completion: @escaping (Error?) -> Void) {
        pingCalls += 1
        guard sessionActive else { completion(VisionBridgeTransportError.noActiveSession); return }
        if let pingError { completion(pingError); return }
        completion(nil)
    }

    func cancel() {
        cancelCalls += 1
        sessionActive = false
        currentHandler = nil
    }

    // Test drivers
    func deliver(_ text: String) { currentHandler?(.message(text)) }
    func fail(_ error: Error) { currentHandler?(.failure(error)) }
    func close() { currentHandler?(.closed) }
    func deliverViaSuperseded(_ text: String) { supersededHandlers.first?(.message(text)) }
}

/// Fake retry scheduler: captures (work, delay) pairs; tests fire synchronously.
final class FakeRetryScheduler {
    private(set) var delays: [TimeInterval] = []
    private var pending: [() -> Void] = []

    var scheduler: (@escaping () -> Void, TimeInterval) -> Void {
        { [weak self] work, delay in
            self?.delays.append(delay)
            self?.pending.append(work)
        }
    }

    func fireLatestPending() {
        guard !pending.isEmpty else { return }
        pending.removeLast()()
    }
}

/// Polls `condition` while spinning the current runloop. ClaudeBridge marshals
/// transport events to the main queue, so event-driven assertions must wait;
/// this works whether the test runs on the main thread (spins it) or on a
/// background thread (main executes concurrently).
fileprivate func waitUntil(timeout: TimeInterval = 2.0, _ condition: @escaping () -> Bool) {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}
