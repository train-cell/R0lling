import XCTest
@testable import RollingCaptureKit

// P2-T1 characterization tests (master plan §8: "Red: characterization tests
// για τις pure συναρτήσεις που μετακινούνται (URL building, PCM encode, mode
// persistence)"). These pin the behavior of the pure logic moved from
// vision-bridge/ios into RollingCaptureKit, so the move is provably behavior-
// preserving. They run on macOS: no Keychain prompts (ClaudeConfig.load()/
// decode are NOT exercised — they touch TokenKeychain), no network, no audio
// hardware. P2-T3 will extend this target.

// MARK: - Shared little-endian oracle helpers (independent of production code)

private func leUInt16(_ data: Data, _ offset: Int) -> UInt16 {
    UInt16(data[data.startIndex + offset]) | (UInt16(data[data.startIndex + offset + 1]) << 8)
}

private func leUInt32(_ data: Data, _ offset: Int) -> UInt32 {
    UInt32(data[data.startIndex + offset])
        | (UInt32(data[data.startIndex + offset + 1]) << 8)
        | (UInt32(data[data.startIndex + offset + 2]) << 16)
        | (UInt32(data[data.startIndex + offset + 3]) << 24)
}

private func ascii(_ data: Data, _ offset: Int, _ length: Int) -> String {
    let slice = data[data.startIndex + offset ..< data.startIndex + offset + length]
    return String(decoding: slice, as: UTF8.self)
}

// MARK: - CaptureConfig (moved from Models/ClaudeConfig.swift): URL building

final class CaptureConfigCharacterizationTests: XCTestCase {

    /// Pins the R7 redaction applied during the move: the source default
    /// gatewayHost was a personal LAN IP; it is redacted to loopback so the
    /// open-source default points at 127.0.0.1 (fallback URLs in the source
    /// were already loopback). See evidence README for the full rationale.
    func testDefaultConfigPointsAtLoopback() {
        let config = ClaudeConfig()
        XCTAssertEqual(config.gatewayHost, "127.0.0.1")
        XCTAssertEqual(config.baseURL.absoluteString, "http://127.0.0.1:18790")
        XCTAssertEqual(config.wsURL.absoluteString, "ws://127.0.0.1:18790/ws")
    }

    /// Pins every non-secret default of the moved config (feeds P5-T2 migration).
    func testDefaultConfigFieldValues() {
        let config = ClaudeConfig()
        XCTAssertEqual(config.gatewayPort, 18790)
        XCTAssertFalse(config.useHTTPS)
        XCTAssertEqual(config.modelProfile, "qwen4-fast")
        XCTAssertEqual(config.ttsMode, "chatterbox")
        XCTAssertEqual(config.videoFrameInterval, 1.0)
        XCTAssertEqual(config.videoJPEGQuality, 0.72)
        XCTAssertEqual(config.speechPauseThreshold, 1.4)
        XCTAssertEqual(config.channelToken, "")
        XCTAssertTrue(config.useLocalServerSTT)
        XCTAssertEqual(config.sttLocale, "el-GR")
    }

    func testBaseURLAndWsURLBuildFromExplicitHostAndPort() {
        var config = ClaudeConfig()
        config.gatewayHost = "gateway.example.com"
        config.gatewayPort = 8080
        XCTAssertEqual(config.baseURL.absoluteString, "http://gateway.example.com:8080")
        XCTAssertEqual(config.wsURL.absoluteString, "ws://gateway.example.com:8080/ws")
    }

    /// sanitizedHost strips scheme, port and path from a URL-ish host string.
    func testSanitizedHostStripsSchemePortAndPath() {
        var config = ClaudeConfig()
        config.gatewayHost = "http://10.0.0.5:9000/base"
        config.gatewayPort = 18790
        XCTAssertEqual(config.baseURL.absoluteString, "http://10.0.0.5:18790")
        XCTAssertEqual(config.wsURL.absoluteString, "ws://10.0.0.5:18790/ws")
    }

    /// Tailscale MagicDNS hosts auto-enable TLS (effectiveUseTLS rule).
    func testTLSAutoEnabledForTsNetHost() {
        var config = ClaudeConfig()
        config.gatewayHost = "myhost.ts.net"
        config.gatewayPort = 18790
        XCTAssertTrue(config.effectiveUseTLS)
        XCTAssertEqual(config.baseURL.absoluteString, "https://myhost.ts.net:18790")
        XCTAssertEqual(config.wsURL.absoluteString, "wss://myhost.ts.net:18790/ws")
    }

    /// Port 443 auto-enables TLS and the explicit port is omitted from the URL.
    func testTLSAutoEnabledForPort443OmitsExplicitPort() {
        var config = ClaudeConfig()
        config.gatewayHost = "secure.example.com"
        config.gatewayPort = 443
        XCTAssertTrue(config.effectiveUseTLS)
        XCTAssertEqual(config.baseURL.absoluteString, "https://secure.example.com")
        XCTAssertEqual(config.wsURL.absoluteString, "wss://secure.example.com/ws")
    }

    /// Plain HTTP on port 80 omits the explicit port.
    func testPlainHTTPOnPort80OmitsExplicitPort() {
        var config = ClaudeConfig()
        config.gatewayHost = "plain.example.com"
        config.gatewayPort = 80
        XCTAssertFalse(config.effectiveUseTLS)
        XCTAssertEqual(config.baseURL.absoluteString, "http://plain.example.com")
        XCTAssertEqual(config.wsURL.absoluteString, "ws://plain.example.com/ws")
    }

    func testExplicitUseHTTPToggleForcesTLS() {
        var config = ClaudeConfig()
        config.gatewayHost = "h.example.com"
        config.gatewayPort = 18790
        config.useHTTPS = true
        XCTAssertTrue(config.effectiveUseTLS)
        XCTAssertEqual(config.baseURL.absoluteString, "https://h.example.com:18790")
    }

    /// Blank/whitespace host sanitizes to the loopback fallback.
    func testEmptyHostSanitizesToLoopback() {
        var config = ClaudeConfig()
        config.gatewayHost = "   "
        XCTAssertEqual(config.baseURL.absoluteString, "http://127.0.0.1:18790")
    }

    /// All endpoint URLs append the expected paths to baseURL.
    func testEndpointURLsAppendExpectedPaths() {
        let config = ClaudeConfig() // loopback:18790 defaults
        let base = "http://127.0.0.1:18790"
        XCTAssertEqual(config.chatURL.absoluteString, base + "/chat")
        XCTAssertEqual(config.healthURL.absoluteString, base + "/health")
        XCTAssertEqual(config.activityURL.absoluteString, base + "/activity")
        XCTAssertEqual(config.configAudioURL.absoluteString, base + "/config/audio")
        XCTAssertEqual(config.configModelURL.absoluteString, base + "/config/model")
        XCTAssertEqual(config.hermesInfoURL.absoluteString, base + "/hermes/info")
        XCTAssertEqual(config.toolsURL.absoluteString, base + "/tools")
        XCTAssertEqual(config.uploadURL.absoluteString, base + "/upload")
        XCTAssertEqual(config.transcribeURL.absoluteString, base + "/transcribe")
    }
}

// MARK: - WAVEncoder (moved from Services/SpeechManager.swift): PCM encoding

final class WAVEncoderCharacterizationTests: XCTestCase {

    /// Canonical 44-byte RIFF/WAVE header built by hand from the WAV spec
    /// (independent oracle — not a copy of the production encoder).
    private func expectedWAV(sampleRate: UInt32, sampleBytes: [UInt8]) -> Data {
        var data = Data()
        let chunkSize = UInt32(36 + sampleBytes.count)
        let byteRate = sampleRate * 2
        data.append(contentsOf: "RIFF".utf8)
        data.append(contentsOf: [
            UInt8(chunkSize & 0xFF), UInt8((chunkSize >> 8) & 0xFF),
            UInt8((chunkSize >> 16) & 0xFF), UInt8((chunkSize >> 24) & 0xFF),
        ])
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        data.append(contentsOf: [16, 0, 0, 0])            // fmt chunk size
        data.append(contentsOf: [1, 0])                   // audio format: PCM
        data.append(contentsOf: [1, 0])                   // mono
        data.append(contentsOf: [                         // sample rate (LE)
            UInt8(sampleRate & 0xFF), UInt8((sampleRate >> 8) & 0xFF),
            UInt8((sampleRate >> 16) & 0xFF), UInt8((sampleRate >> 24) & 0xFF),
        ])
        data.append(contentsOf: [                         // byte rate (LE)
            UInt8(byteRate & 0xFF), UInt8((byteRate >> 8) & 0xFF),
            UInt8((byteRate >> 16) & 0xFF), UInt8((byteRate >> 24) & 0xFF),
        ])
        data.append(contentsOf: [2, 0])                   // block align
        data.append(contentsOf: [16, 0])                  // bits per sample
        data.append(contentsOf: "data".utf8)
        let dataByteCount = UInt32(sampleBytes.count)
        data.append(contentsOf: [                         // data size (LE)
            UInt8(dataByteCount & 0xFF), UInt8((dataByteCount >> 8) & 0xFF),
            UInt8((dataByteCount >> 16) & 0xFF), UInt8((dataByteCount >> 24) & 0xFF),
        ])
        data.append(contentsOf: sampleBytes)
        return data
    }

    func testEncodePCM16MonoWritesCanonicalRIFFHeader() {
        let samples: [Int16] = [0, 1, -1, 32767, -32768]
        let wav = WAVEncoder.encodePCM16Mono(samples: samples, sampleRate: 16000)

        XCTAssertEqual(wav.count, 44 + samples.count * 2)
        XCTAssertEqual(ascii(wav, 0, 4), "RIFF")
        XCTAssertEqual(leUInt32(wav, 4), 36 + UInt32(samples.count * 2))
        XCTAssertEqual(ascii(wav, 8, 4), "WAVE")
        XCTAssertEqual(ascii(wav, 12, 4), "fmt ")
        XCTAssertEqual(leUInt32(wav, 16), 16)
        XCTAssertEqual(leUInt16(wav, 20), 1)   // PCM
        XCTAssertEqual(leUInt16(wav, 22), 1)   // mono
        XCTAssertEqual(leUInt32(wav, 24), 16000)
        XCTAssertEqual(leUInt32(wav, 28), 32000) // byte rate = rate * 2
        XCTAssertEqual(leUInt16(wav, 32), 2)
        XCTAssertEqual(leUInt16(wav, 34), 16)
        XCTAssertEqual(ascii(wav, 36, 4), "data")
        XCTAssertEqual(leUInt32(wav, 40), UInt32(samples.count * 2))
    }

    /// Samples are appended verbatim as little-endian Int16 after the header.
    func testEncodePCM16MonoEncodesSamplesLittleEndian() {
        let samples: [Int16] = [0, 1, -1, 32767, -32768]
        let wav = WAVEncoder.encodePCM16Mono(samples: samples, sampleRate: 16000)
        let expectedPayload: [UInt8] = [
            0x00, 0x00, //      0
            0x01, 0x00, //      1
            0xFF, 0xFF, //     -1
            0xFF, 0x7F, //  32767
            0x00, 0x80, // -32768
        ]
        XCTAssertEqual(wav, expectedWAV(sampleRate: 16000, sampleBytes: expectedPayload))
    }

    func testEncodePCM16MonoEmptySamplesProduces44ByteHeader() {
        let wav = WAVEncoder.encodePCM16Mono(samples: [], sampleRate: 16000)
        XCTAssertEqual(wav.count, 44)
        XCTAssertEqual(leUInt32(wav, 4), 36)
        XCTAssertEqual(leUInt32(wav, 40), 0)
        XCTAssertEqual(wav, expectedWAV(sampleRate: 16000, sampleBytes: []))
    }

    func testEncodePCM16MonoHonorsCustomSampleRate() {
        let wav = WAVEncoder.encodePCM16Mono(samples: [42], sampleRate: 44100)
        XCTAssertEqual(leUInt32(wav, 24), 44100)
        XCTAssertEqual(leUInt32(wav, 28), 88200)
    }
}

// MARK: - ModeManager (moved from Models/ModeManager.swift): persistence

final class ModeManagerPersistenceTests: XCTestCase {

    /// ModeManager persists through UserDefaults.standard with these keys
    /// (hardcoded in the source; a pure move cannot inject a suite, so tests
    /// clean up explicitly — see evidence README deviations).
    private static let modeKeys = [
        "VisionClaude_CustomModes",
        "VisionClaude_HiddenBuiltInModes",
        "VisionClaude_ActiveModeId",
    ]

    override func setUp() {
        super.setUp()
        Self.modeKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    override func tearDown() {
        Self.modeKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        super.tearDown()
    }

    @MainActor
    func testModeManagerPersistsCustomModeActiveAndHiddenRoundTrip() throws {
        let manager = ModeManager()
        XCTAssertEqual(manager.allModes, VisionMode.builtInModes)
        XCTAssertEqual(manager.activeMode.id, "general")
        XCTAssertEqual(manager.visibleModes.count, 6)

        manager.addCustomMode(name: "Test", icon: "star.fill", color: "#123456", prompt: "test prompt", quickActions: ["go"])
        XCTAssertEqual(manager.allModes.count, 7)
        let custom = try XCTUnwrap(manager.allModes.last)
        XCTAssertFalse(custom.isBuiltIn)

        let stored = try XCTUnwrap(UserDefaults.standard.data(forKey: "VisionClaude_CustomModes"))
        let decoded = try JSONDecoder().decode([VisionMode].self, from: stored)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded.first?.name, "Test")

        manager.setActiveMode(custom)
        XCTAssertEqual(manager.activeMode.id, custom.id)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "VisionClaude_ActiveModeId"), custom.id)

        manager.toggleBuiltInModeVisibility(id: "vault")
        XCTAssertTrue(manager.hiddenBuiltInModeIds.contains("vault"))
        XCTAssertFalse(manager.isBuiltInModeVisible("vault"))
        XCTAssertEqual(manager.visibleModes.count, 6) // 7 modes minus 1 hidden

        // A fresh instance reloads custom modes, active selection and hidden IDs.
        let reloaded = ModeManager()
        XCTAssertEqual(reloaded.allModes.count, 7)
        XCTAssertEqual(reloaded.activeMode.id, custom.id)
        XCTAssertEqual(reloaded.hiddenBuiltInModeIds, ["vault"])
        XCTAssertFalse(reloaded.isBuiltInModeVisible("vault"))
        XCTAssertEqual(reloaded.visibleModes.count, 6)
    }

    @MainActor
    func testModeManagerDeleteCustomModeFallsBackToGeneral() throws {
        let manager = ModeManager()
        manager.addCustomMode(name: "Temp", icon: "star", color: "#000000", prompt: "p", quickActions: [])
        let customId = try XCTUnwrap(manager.allModes.last?.id)
        manager.setActiveMode(try XCTUnwrap(manager.allModes.last))
        XCTAssertEqual(manager.activeMode.id, customId)

        manager.deleteCustomMode(id: customId)
        XCTAssertEqual(manager.activeMode.id, "general")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "VisionClaude_ActiveModeId"), "general")
        XCTAssertEqual(manager.allModes.count, 6)

        let stored = try XCTUnwrap(UserDefaults.standard.data(forKey: "VisionClaude_CustomModes"))
        let decoded = try JSONDecoder().decode([VisionMode].self, from: stored)
        XCTAssertEqual(decoded.count, 0)

        let reloaded = ModeManager()
        XCTAssertEqual(reloaded.allModes.count, 6)
        XCTAssertEqual(reloaded.activeMode.id, "general")
    }
}

// MARK: - ChatModels (moved from Models/ChatModels.swift): Codable round-trips

final class ChatModelsCharacterizationTests: XCTestCase {

    func testChatRequestEncodesSnakeCaseFields() throws {
        let request = ChatRequest(text: "hi", images: ["abc"], conversation_id: "c1")
        let data = try JSONEncoder().encode(request)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["text"] as? String, "hi")
        XCTAssertEqual(json["images"] as? [String], ["abc"])
        XCTAssertEqual(json["conversation_id"] as? String, "c1")
    }

    /// nil optionals are omitted by JSONEncoder (synthesized encodeIfPresent).
    func testChatRequestOmitsNilConversationID() throws {
        let request = ChatRequest(text: "hi", images: [], conversation_id: nil)
        let data = try JSONEncoder().encode(request)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(json["conversation_id"])
    }

    func testChatResponseDecodesToolCallsAndConversationID() throws {
        let json = """
        {"text":"reply","tool_calls":[{"name":"vault","result":{"k":1}}],"conversation_id":"c2"}
        """
        let response = try JSONDecoder().decode(ChatResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.text, "reply")
        XCTAssertEqual(response.conversation_id, "c2")
        XCTAssertEqual(response.tool_calls.count, 1)
        XCTAssertEqual(response.tool_calls.first?.name, "vault")
        let result = response.tool_calls.first?.result.value as? [String: Any]
        XCTAssertEqual(result?["k"] as? Int, 1)
    }

    func testHealthResponseDecodesFullAndMinimalPayloads() throws {
        let full = #"{"status":"ok","uptime":12.5,"mode":"channel","clients":2,"tts":true}"#
        let fullResponse = try JSONDecoder().decode(HealthResponse.self, from: Data(full.utf8))
        XCTAssertEqual(fullResponse.status, "ok")
        XCTAssertEqual(fullResponse.uptime, 12.5)
        XCTAssertEqual(fullResponse.mode, "channel")
        XCTAssertEqual(fullResponse.clients, 2)
        XCTAssertEqual(fullResponse.tts, true)

        let minimal = #"{"status":"ok"}"#
        let minimalResponse = try JSONDecoder().decode(HealthResponse.self, from: Data(minimal.utf8))
        XCTAssertEqual(minimalResponse.status, "ok")
        XCTAssertNil(minimalResponse.uptime)
        XCTAssertNil(minimalResponse.mode)
        XCTAssertNil(minimalResponse.clients)
        XCTAssertNil(minimalResponse.tts)
    }

    func testAnyCodableDecodesNestedScalarsArraysAndNull() throws {
        let json = #"[1, 2.5, "s", true, null, {"a":[1]}]"#
        let values = try JSONDecoder().decode([AnyCodable].self, from: Data(json.utf8)).map { $0.value }
        XCTAssertEqual(values.count, 6)
        XCTAssertEqual(values[0] as? Int, 1)
        XCTAssertEqual(values[1] as? Double, 2.5)
        XCTAssertEqual(values[2] as? String, "s")
        XCTAssertEqual(values[3] as? Bool, true)
        XCTAssertTrue(values[4] is NSNull)
        let dict = try XCTUnwrap(values[5] as? [String: Any])
        let nested = try XCTUnwrap(dict["a"] as? [Any])
        XCTAssertEqual(nested.first as? Int, 1)
    }

    func testTranscriptMessageDefaultsAndUniqueIDs() {
        let first = TranscriptMessage(role: .user, text: "x")
        let second = TranscriptMessage(role: .assistant, text: "y", toolCalls: [])
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first.role, .user)
        XCTAssertEqual(second.role, .assistant)
        XCTAssertTrue(first.toolCalls.isEmpty)
        XCTAssertLessThan(abs(first.timestamp.timeIntervalSinceNow), 5)
    }
}

// MARK: - VisionMode (moved from Models/VisionMode.swift): catalog + Codable

final class VisionModeCharacterizationTests: XCTestCase {

    func testVisionModeCodableRoundTripAndBuiltInCatalog() throws {
        let data = try JSONEncoder().encode(VisionMode.general)
        let decoded = try JSONDecoder().decode(VisionMode.self, from: data)
        XCTAssertEqual(decoded, VisionMode.general) // Equatable pins identity by id
        XCTAssertEqual(decoded.quickActions, VisionMode.general.quickActions)

        let ids = VisionMode.builtInModes.map { $0.id }
        XCTAssertEqual(ids, ["general", "vault", "code_screen", "translate", "web_research", "qr_scanner"])
        XCTAssertTrue(VisionMode.builtInModes.allSatisfy { $0.isBuiltIn })
        XCTAssertEqual(VisionMode.general.name, "Cyclops")
    }
}

// MARK: - FrameSource (moved from Services/FrameSource.swift): pure enums

final class FrameSourceEnumTests: XCTestCase {

    func testFrameSourceTypePinsRawValuesAndIcons() {
        XCTAssertEqual(FrameSourceType.iPhone.rawValue, "iPhone Camera")
        XCTAssertEqual(FrameSourceType.rayBan.rawValue, "Meta Ray-Ban")
        XCTAssertEqual(FrameSourceType.iPhone.icon, "camera.fill")
        XCTAssertEqual(FrameSourceType.rayBan.icon, "eyeglasses")
        XCTAssertEqual(FrameSourceType.allCases.count, 2)
    }

    func testFrameSourceStatusPinsLabelsAndConnectedLogic() {
        XCTAssertEqual(FrameSourceStatus.disconnected.label, "Disconnected")
        XCTAssertEqual(FrameSourceStatus.connecting.label, "Connecting...")
        XCTAssertEqual(FrameSourceStatus.connected.label, "Connected")
        XCTAssertEqual(FrameSourceStatus.error("boom").label, "Error: boom")
        XCTAssertFalse(FrameSourceStatus.disconnected.isConnected)
        XCTAssertFalse(FrameSourceStatus.connecting.isConnected)
        XCTAssertTrue(FrameSourceStatus.connected.isConnected)
        XCTAssertFalse(FrameSourceStatus.error("boom").isConnected)
    }
}