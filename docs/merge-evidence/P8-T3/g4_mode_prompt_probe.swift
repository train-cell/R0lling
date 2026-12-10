// P8-T3 G4 independent check — APP-SIDE black-box probe (R4: no unit-test trust).
//
// Compiles the REAL production sources (Modes/VisionMode, Modes/ModePromptBuilder,
// Transport/BridgeOutbound, AI/AIConnectorProtocol, AI/AIHTTPClient,
// AI/AIErrorTaxonomy, AI/OutboundPIIRedactor, AI/OpenAIChatRequestBuilder) with
// probe-local stubs for JournalEntry/AIProviderType (same pattern as
// verification/ai_request_size_probe.swift) and inspects the SERIALIZED artifacts:
//
//   1. The WS chat frame the app sends for a turn (BridgeOutboundMessage.chat with
//      sanitized user text) — must contain NO "[Mode:" pollution.
//   2. The OpenAI-compatible request body built through the REAL builder seam with a
//      mode-aware payload — messages[0] must be role "system" carrying the mode prompt;
//      the user message must equal the clean user text.
//
// Run: see g4-independent.log (swiftc source-closure compile + execute).
import Foundation

// MARK: - Probe-local stubs (ai_request_size_probe.swift pattern — the real
// JournalEntry lives in Core/Models.swift which drags unrelated deps into the closure)

public enum AIProviderType: Sendable {
    case directAPI
    case hermes
}

public struct JournalEntry: Sendable {
    public let id: UUID
    public let timestamp: Date
    public let content: String
    public var locationName: String?

    public init(timestamp: Date = Date(), content: String, locationName: String? = nil) {
        self.id = UUID()
        self.timestamp = timestamp
        self.content = content
        self.locationName = locationName
    }

    public var formattedTime: String {
        ISO8601DateFormatter().string(from: timestamp)
    }
}

// MARK: - Probe

@main
struct ModePromptBlackBoxProbe {
    static func main() throws {
        // A polluted caller input — the exact historical VisionClaude form. The probe
        // proves the production guard neutralizes it before anything is serialized.
        let pollutedInput = "[Mode: Code]\nΕξήγησε αυτό το error"
        let userText = ModePromptBuilder.sanitizedUserText(pollutedInput)

        // 1) WS chat frame (what CaptureSessionViewModel sends for a turn).
        let frame = BridgeOutboundMessage.chat(
            id: "ios-g4probe", text: userText, source: "iphone", imageBase64: nil)
        let frameJSON = try XCTUnwrapBridge(BridgeOutboundMessage.encodeJSON(frame))
        print("WS_FRAME=\(frameJSON)")
        guard !frameJSON.contains("[Mode:") else {
            fatalError("FAIL: WS frame carries mode-prefix pollution")
        }
        guard frameJSON.contains("Εξήγησε αυτό το error") else {
            fatalError("FAIL: WS frame lost the user text")
        }

        // 2) OpenAI-compatible body through the REAL builder seam (mode-aware payload).
        let mode = VisionMode.codeScreen
        guard let modePrompt = ModePromptBuilder.systemPrompt(for: mode) else {
            fatalError("FAIL: built-in mode must yield a system prompt")
        }
        let payload = AIRequestPayload(
            prompt: userText,
            systemPrompt: modePrompt)
        let messages = OpenAIChatRequestBuilder.buildMessages(
            payload: payload,
            defaultSystemPrompt: "DEFAULT PERSONA",
            memoryHeader: "Μνήμη:")
        let body = try OpenAIChatRequestBuilder.buildRequestBody(
            model: "qwen4-fast", messages: messages, temperature: 0.2)
        let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        let serializedMessages = json?["messages"] as? [[String: Any]]
        guard let first = serializedMessages?.first,
              let last = serializedMessages?.last else {
            fatalError("FAIL: request body has no messages")
        }

        guard first["role"] as? String == "system",
              let systemContent = first["content"] as? String else {
            fatalError("FAIL: messages[0] is not a system message")
        }
        guard systemContent.contains("Code & terminal screen analysis") else {
            fatalError("FAIL: mode prompt missing from system role (got: \(systemContent))")
        }
        guard !systemContent.contains("[Mode:") else {
            fatalError("FAIL: system content carries pollution")
        }

        guard last["role"] as? String == "user",
              let userContent = last["content"] as? String else {
            fatalError("FAIL: last message is not user")
        }
        guard userContent == "Εξήγησε αυτό το error" else {
            fatalError("FAIL: user content mismatch (got: \(userContent))")
        }
        guard !userContent.contains("[Mode:") else {
            fatalError("FAIL: user content carries mode-prefix pollution")
        }

        print("SYSTEM_ROLE_CONTENT=\(systemContent)")
        print("USER_ROLE_CONTENT=\(userContent)")
        print("PROBE_RESULT=PASS")
    }

    private static func XCTUnwrapBridge(_ value: String?) -> String {
        guard let value else { fatalError("FAIL: frame serialization failed") }
        return value
    }
}