import Foundation

// P5-T1 — pure outbound payload builders (handoff items 2-3 from P2-T3).
// Wire shapes cross-checked against the read-only oracle
// ~/vision-bridge/bridge/server.py.

/// Outbound WS payloads. Chat carries NO "type" field — server.py:1065-1085
/// treats any untyped WS object as a chat turn; cancel (:1052) and reset
/// (:1042-1049) are typed. `set_model` (:1059) exists server-side only — the
/// iOS client switches profiles via REST /config/* instead (documented in G4).
public enum BridgeOutboundMessage {
    /// Chat turn payload (server.py:1065-1085). Image, when present, is base64
    /// (:1076-1083). Deliberately has no "type" key.
    public static func chat(id: String, text: String, source: String, imageBase64: String?) -> [String: Any] {
        var payload: [String: Any] = [
            "id": id,
            "text": text,
            "source": source,
        ]
        if let imageBase64 {
            payload["image"] = imageBase64
        }
        return payload
    }

    /// Barge-in cancel for one source (server.py:1052-1057).
    public static func cancel(source: String) -> [String: Any] {
        ["type": "cancel", "source": source]
    }

    /// Session reset. "source" is included only when non-nil; the server resets
    /// ALL sources when absent (server.py:1042-1049).
    public static func reset(source: String?) -> [String: Any] {
        var payload: [String: Any] = ["type": "reset"]
        if let source { payload["source"] = source }
        return payload
    }

    /// Serializes a payload to a JSON text frame; nil when serialization fails
    /// (cannot happen for String-only payloads, but the seam is total).
    public static func encodeJSON(_ payload: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let jsonString = String(data: data, encoding: .utf8) else { return nil }
        return jsonString
    }
}