import Foundation

// P5-T1 — STUB PHASE (RED-B): pure inbound message parser declarations.
// Real parsing lands in the GREEN step.

/// One decoded WebSocket frame from the bridge (oracle: vision-bridge/bridge/server.py
/// — status :1018/:1049/:1062, transcript :1156, thinking :1140/:1168/:1187,
/// reply + optional audio_url :1193-1196).
public enum BridgeInboundMessage: Equatable {
    case status(String)
    case transcript(String)
    /// `audioURLPath` is the raw server path (e.g. "/files/<hex>.wav", server.py:1356),
    /// nil when absent or empty; the client resolves it against its base URL.
    case reply(text: String, audioURLPath: String?)
    case thinking(String)
    /// Any other `type` string — surfaced, never thrown (safe handling).
    case unknown(type: String)
}

/// Typed parse failures. Descriptions are structural only — they never embed
/// frame content (R7).
public enum BridgeMessageParseError: Error, LocalizedError, Equatable {
    case invalidJSON
    case notAnObject
    case missingType

    public var errorDescription: String? {
        switch self {
        case .invalidJSON: return "Malformed JSON frame"
        case .notAnObject: return "Frame is not a JSON object"
        case .missingType: return "Frame has no message type"
        }
    }
}

public enum BridgeMessageParser {
    /// Pure decode of one bridge WS frame (no URLSession/Network deps).
    ///
    /// Field coercion matches the pre-P5 client behavior (`as? String ?? ""`,
    /// VisionBridgeClient.swift:224/:236/:242/:254): missing or wrong-typed text
    /// fields decode as empty strings; only structural problems throw. Empty or
    /// absent `audio_url` normalizes to nil (client treated empty as "no audio",
    /// :245-249). Unknown `type` strings are surfaced as `.unknown` — the client
    /// ignores them safely (previous `default: break`, :257-258).
    public static func parse(_ text: String) throws -> BridgeInboundMessage {
        let object: Any
        do {
            // .allowFragments so top-level scalars/arrays parse and land in the
            // notAnObject branch below — invalidJSON then means strictly
            // "could not parse", notAnObject "parsed, wrong shape".
            object = try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.allowFragments])
        } catch {
            throw BridgeMessageParseError.invalidJSON
        }
        guard let json = object as? [String: Any] else {
            throw BridgeMessageParseError.notAnObject
        }
        guard let type = json["type"] as? String else {
            throw BridgeMessageParseError.missingType
        }
        switch type {
        case "status":
            return .status(json["status"] as? String ?? "")
        case "transcript":
            return .transcript(json["text"] as? String ?? "")
        case "reply":
            let audioPath = json["audio_url"] as? String
            return .reply(text: json["text"] as? String ?? "",
                          audioURLPath: (audioPath?.isEmpty == false) ? audioPath : nil)
        case "thinking":
            return .thinking(json["text"] as? String ?? "")
        default:
            return .unknown(type: type)
        }
    }
}