import Foundation

public struct ChatRequest: Encodable {
    public let text: String
    public let images: [String] // base64 JPEG strings
    public let conversation_id: String?
}

public struct ChatResponse: Decodable {
    public let text: String
    public let tool_calls: [ToolCallResult]
    public let conversation_id: String
}

public struct ToolCallResult: Decodable {
    public let name: String
    public let result: AnyCodable
}

public struct HealthResponse: Decodable {
    public let status: String
    public let uptime: Double?       // gateway mode
    public let mode: String?         // channel mode
    public let clients: Int?         // channel mode
    public let tts: Bool?            // channel mode
}

// Wrapper for decoding arbitrary JSON values
public struct AnyCodable: Decodable {
    public let value: Any

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let dict = try? container.decode([String: AnyCodable].self) {
            value = dict.mapValues { $0.value }
        } else if let array = try? container.decode([AnyCodable].self) {
            value = array.map { $0.value }
        } else if let string = try? container.decode(String.self) {
            value = string
        } else if let int = try? container.decode(Int.self) {
            value = int
        } else if let double = try? container.decode(Double.self) {
            value = double
        } else if let bool = try? container.decode(Bool.self) {
            value = bool
        } else if container.decodeNil() {
            value = NSNull()
        } else {
            value = NSNull()
        }
    }
}

public struct TranscriptMessage: Identifiable {
    public let id = UUID()
    public let role: Role
    public let text: String
    public let timestamp: Date
    public let toolCalls: [ToolCallResult]

    public enum Role {
        case user
        case assistant
    }

    public init(role: Role, text: String, toolCalls: [ToolCallResult] = []) {
        self.role = role
        self.text = text
        self.timestamp = Date()
        self.toolCalls = toolCalls
    }
}
