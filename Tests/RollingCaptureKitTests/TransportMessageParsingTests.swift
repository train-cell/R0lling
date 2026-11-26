import XCTest
@testable import RollingCaptureKit

// P2-T3 transport message parsing tests (master plan §8: "transport message
// parsing"; independent check: failure paths — invalid JSON, malformed/truncated
// payloads). Scope decision (R9 — read VisionBridgeClient.swift in full first):
// the WebSocket message handler `handleWebSocketMessage` (:215-261), the send
// payload builders (:278-285, :302-317) and the multipart builders (:328-348,
// :366-395) are PRIVATE and entangled with URLSession/WebSocket instance state —
// they cannot be exercised without a live network stack and are recorded as P5-T1
// testable-transport handoff items (evidence README, file:line refs).
//
// What IS pure and pinned here — the wire types the transport decodes/encodes:
//   - HermesInfoResponse (Codable, :5-19) — fetchHermesInfo() decode target (:467)
//   - ChatResponse / ToolCallResult / AnyCodable (Models/ChatModels.swift) —
//     chatREST() decode target (:422); gateway-mode wire format
//   - HealthResponse — checkHealth() decode target (:431)
//   - ClaudeBridgeError (:578-593) — the error mapper for every failure path
//   - ClaudeBridge.ConnectionMode (:28-31) — channel/gateway raw values
// All JSON fixtures below are local test data; no network, no server.

final class TransportMessageParsingTests: XCTestCase {

    // MARK: - HermesInfoResponse (Codable wire type)

    func testHermesInfoResponseDecodesFullPayload() throws {
        let json = """
        {"ok":true,"hermes_reachable":true,"version":"1.2.3","gateway_state":"running",
         "platforms":{"whatsapp":"connected","telegram":"disconnected"},
         "disk_free_gb":12.5,"disk_used_pct":63.2,"jobs_count":3,
         "toolsets":["web","files"],"toolsets_count":2,"skills_count":42,
         "active_profile":"default","active_model":"qwen4-35b-a3b"}
        """
        let info = try JSONDecoder().decode(HermesInfoResponse.self, from: Data(json.utf8))
        XCTAssertTrue(info.ok)
        XCTAssertEqual(info.hermes_reachable, true)
        XCTAssertEqual(info.version, "1.2.3")
        XCTAssertEqual(info.gateway_state, "running")
        XCTAssertEqual(info.platforms?["whatsapp"], "connected")
        XCTAssertEqual(info.disk_free_gb, 12.5)
        XCTAssertEqual(info.disk_used_pct, 63.2)
        XCTAssertEqual(info.jobs_count, 3)
        XCTAssertEqual(info.toolsets, ["web", "files"])
        XCTAssertEqual(info.toolsets_count, 2)
        XCTAssertEqual(info.skills_count, 42)
        XCTAssertEqual(info.active_profile, "default")
        XCTAssertEqual(info.active_model, "qwen4-35b-a3b")
    }

    /// Only `ok` is required; every other field decodes to nil when absent.
    func testHermesInfoResponseMinimalPayloadYieldsNilOptionals() throws {
        let info = try JSONDecoder().decode(HermesInfoResponse.self, from: Data(#"{"ok":false}"#.utf8))
        XCTAssertFalse(info.ok)
        XCTAssertNil(info.hermes_reachable)
        XCTAssertNil(info.version)
        XCTAssertNil(info.gateway_state)
        XCTAssertNil(info.platforms)
        XCTAssertNil(info.disk_free_gb)
        XCTAssertNil(info.jobs_count)
        XCTAssertNil(info.toolsets)
        XCTAssertNil(info.active_model)
    }

    /// Failure path: missing required `ok` → keyNotFound (not a silent default).
    func testHermesInfoResponseMissingOkThrowsKeyNotFound() {
        XCTAssertThrowsError(try JSONDecoder().decode(HermesInfoResponse.self, from: Data("{}".utf8))) { error in
            guard case DecodingError.keyNotFound = error else {
                return XCTFail("expected keyNotFound, got \(error)")
            }
        }
    }

    /// Failure path: wrong type for `ok` → typeMismatch (strict Codable).
    func testHermesInfoResponseWrongTypeForOkThrowsTypeMismatch() {
        XCTAssertThrowsError(try JSONDecoder().decode(HermesInfoResponse.self, from: Data(#"{"ok":"yes"}"#.utf8))) { error in
            guard case DecodingError.typeMismatch = error else {
                return XCTFail("expected typeMismatch, got \(error)")
            }
        }
    }

    /// Failure path: invalid JSON and truncated JSON both throw (no partial decode).
    func testHermesInfoResponseInvalidAndTruncatedJsonThrow() {
        XCTAssertThrowsError(try JSONDecoder().decode(HermesInfoResponse.self, from: Data("not json".utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(HermesInfoResponse.self, from: Data(#"{"ok":true,"#.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(HermesInfoResponse.self, from: Data()))
    }

    // MARK: - ChatResponse (gateway-mode REST wire format, chatREST decode target)

    /// Failure path: missing required `conversation_id` → keyNotFound.
    func testChatResponseMissingConversationIdThrows() {
        let json = #"{"text":"hi","tool_calls":[]}"#
        XCTAssertThrowsError(try JSONDecoder().decode(ChatResponse.self, from: Data(json.utf8))) { error in
            guard case DecodingError.keyNotFound = error else {
                return XCTFail("expected keyNotFound, got \(error)")
            }
        }
    }

    /// Failure path: missing required `text` → keyNotFound.
    func testChatResponseMissingTextThrows() {
        let json = #"{"tool_calls":[],"conversation_id":"c1"}"#
        XCTAssertThrowsError(try JSONDecoder().decode(ChatResponse.self, from: Data(json.utf8)))
    }

    /// Empty tool_calls array decodes to an empty list (valid server response).
    func testChatResponseEmptyToolCallsDecodes() throws {
        let json = #"{"text":"ok","tool_calls":[],"conversation_id":"c9"}"#
        let response = try JSONDecoder().decode(ChatResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.text, "ok")
        XCTAssertEqual(response.conversation_id, "c9")
        XCTAssertTrue(response.tool_calls.isEmpty)
    }

    /// Failure path: invalid and truncated payloads throw (contract: no partial decode).
    func testChatResponseInvalidAndTruncatedJsonThrow() {
        XCTAssertThrowsError(try JSONDecoder().decode(ChatResponse.self, from: Data("garbage".utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(ChatResponse.self, from: Data(#"{"text":"hi""#.utf8)))
    }

    /// ToolCallResult with an explicit JSON null result decodes as NSNull
    /// (AnyCodable decodeNil branch, ChatModels.swift:46-49) — not a throw.
    func testToolCallResultNullResultDecodesAsNSNull() throws {
        let json = #"{"text":"t","tool_calls":[{"name":"vault","result":null}],"conversation_id":"c"}"#
        let response = try JSONDecoder().decode(ChatResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.tool_calls.count, 1)
        XCTAssertEqual(response.tool_calls.first?.name, "vault")
        XCTAssertTrue(response.tool_calls.first?.result.value is NSNull)
    }

    // MARK: - HealthResponse (checkHealth decode target)

    /// Failure path: wrong type for required `status` → typeMismatch.
    func testHealthResponseWrongTypeForStatusThrows() {
        XCTAssertThrowsError(try JSONDecoder().decode(HealthResponse.self, from: Data(#"{"status":42}"#.utf8))) { error in
            guard case DecodingError.typeMismatch = error else {
                return XCTFail("expected typeMismatch, got \(error)")
            }
        }
    }

    // MARK: - ClaudeBridgeError (error mapper for every transport failure path)

    /// Pins all three error cases and their user-facing descriptions
    /// (VisionBridgeClient.swift:578-593): notConnected / invalidResponse / serverError.
    func testClaudeBridgeErrorDescriptionsPinAllCases() {
        XCTAssertEqual(ClaudeBridgeError.notConnected.errorDescription, "Not connected to Vision Bridge")
        XCTAssertEqual(ClaudeBridgeError.invalidResponse.errorDescription, "Invalid response from server")
        XCTAssertEqual(
            ClaudeBridgeError.serverError(statusCode: 401, message: "Invalid Bearer token").errorDescription,
            "Server error (401): Invalid Bearer token"
        )
        XCTAssertEqual(
            ClaudeBridgeError.serverError(statusCode: 0, message: "Upload failed").errorDescription,
            "Server error (0): Upload failed"
        )
    }

    /// LocalizedError conformance: localizedDescription surfaces the mapped message
    /// (this is what onError callbacks and onFailure handlers deliver to the UI).
    func testClaudeBridgeErrorLocalizedDescriptionMatchesMapping() {
        let error: Error = ClaudeBridgeError.serverError(statusCode: 429, message: "Rate limited — wait 60s")
        XCTAssertEqual(error.localizedDescription, "Server error (429): Rate limited — wait 60s")
    }

    // MARK: - ConnectionMode (channel/gateway raw values)

    /// Raw values are the mode switch contract: .channel = WebSocket path,
    /// .gateway = legacy REST fallback (VisionBridgeClient.swift:28-31).
    func testConnectionModeRawValuesAndRoundTrip() {
        XCTAssertEqual(ClaudeBridge.ConnectionMode.channel.rawValue, "channel")
        XCTAssertEqual(ClaudeBridge.ConnectionMode.gateway.rawValue, "gateway")
        XCTAssertEqual(ClaudeBridge.ConnectionMode(rawValue: "channel"), .channel)
        XCTAssertEqual(ClaudeBridge.ConnectionMode(rawValue: "gateway"), .gateway)
        XCTAssertNil(ClaudeBridge.ConnectionMode(rawValue: "websocket"))
    }
}