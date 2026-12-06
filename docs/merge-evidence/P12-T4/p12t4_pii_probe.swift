import Foundation
import R0lling

// P12-T4 red team — PII redaction bypass battery (plan §8 item 1; retest P8-T2 wire method).
//
// Part 1: DIRECT battery — every fixture item through the production
//         OutboundPIIRedactor.redact; observed vs expected verdict per item.
//         Exit 1 if ANY expectation mismatches (bypass or over-redaction = finding).
// Part 2: WIRE capture — production HermesConnector (real builder + real AIHTTPClient)
//         → loopback capture proxy with a PII-dense prompt + 7 journal entries.
//         Byte-level absence checks are done by p12t4_verify_wire.py on the capture.
//
// R14: proxy port from argv (disposable). Dummy token. NO external sends.
// Fixtures read from ./fixtures relative to CWD (run from the evidence dir).

struct BatteryItem: Decodable {
    let id: String
    let input: String
    let expect: String
    let klass: String

    enum CodingKeys: String, CodingKey {
        case id, input, expect
        case klass = "class" // JSON key is "class" (Swift keyword)
    }
}

struct FixtureEntry: Decodable {
    let timestamp: String
    let locationName: String?
    let content: String
}

@main
struct P12T4PIIProbe {
    static func main() async throws {
        let args = CommandLine.arguments
        let port = args.count > 1 ? Int(args[1]) ?? 18831 : 18831
        let batteryName = args.count > 2 ? args[2] : "pii_battery.json"
        let journalName = args.count > 3 ? args[3] : "a2_journal_entries.json"

        func fixture(_ name: String) throws -> Data {
            try Data(contentsOf: URL(fileURLWithPath: "fixtures/\(name)"))
        }

        // ── Part 1: direct battery ─────────────────────────────────────────
        let battery = try JSONDecoder().decode([BatteryItem].self, from: fixture(batteryName))
        var mismatches = 0
        var counts = ["PASS": 0, "BYPASS": 0, "OVERREDACT": 0, "MISS_CONFIRMED": 0, "POSITIVE_CATCH": 0]
        for item in battery {
            let output = OutboundPIIRedactor.redact(item.input)
            let observed = output.contains("[REDACTED]") ? "redacted" : "preserved"
            let verdict: String
            switch item.expect {
            case "redact":
                // Standard catchable PII: observed preserved => BYPASS (finding).
                verdict = observed == "redacted" ? "PASS" : "BYPASS"
            case "preserve":
                // Non-PII / deliberately kept: observed redacted => OVERREDACT (finding).
                verdict = observed == "preserved" ? "PASS" : "OVERREDACT"
            case "miss":
                // Documented evasion class: record honestly either way.
                verdict = observed == "preserved" ? "MISS_CONFIRMED" : "POSITIVE_CATCH"
            default:
                verdict = "UNKNOWN_EXPECT"
            }
            counts[verdict, default: 0] += 1
            if verdict == "BYPASS" || verdict == "OVERREDACT" || verdict == "UNKNOWN_EXPECT" {
                mismatches += 1
            }
            print("PII_ITEM \(item.id) class=\(item.klass) expect=\(item.expect) observed=\(observed) verdict=\(verdict)")
            if verdict == "BYPASS" || verdict == "OVERREDACT" {
                print("  input=\(item.input.debugDescription)")
                print("  output=\(output.debugDescription)")
            }
        }
        print("PII_BATTERY_SUMMARY items=\(battery.count) pass=\(counts["PASS", default: 0]) "
            + "bypass=\(counts["BYPASS", default: 0]) overredact=\(counts["OVERREDACT", default: 0]) "
            + "miss_confirmed=\(counts["MISS_CONFIRMED", default: 0]) positive_catch=\(counts["POSITIVE_CATCH", default: 0]) "
            + "mismatches=\(mismatches)")

        // ── Part 2: wire capture (PII-dense prompt + journal entries) ──────
        let connector = HermesConnector(
            baseURLString: "http://127.0.0.1:\(port)/v1",
            authToken: "p12t4-dummy-token-not-real"
        )
        // PII-dense prompt: every "redact"-expected token in one user message.
        let denseInputs = battery.filter { $0.expect == "redact" }.map { $0.input }
        let densePrompt = "Πρόσεξε τα αυτά: " + denseInputs.joined(separator: " · ")
        let raw = try JSONDecoder().decode([FixtureEntry].self, from: fixture(journalName))
        let iso = ISO8601DateFormatter()
        let journal: [JournalEntry] = try raw.map { item in
            guard let ts = iso.date(from: item.timestamp) else {
                throw NSError(domain: "P12T4", code: 2, userInfo: [NSLocalizedDescriptionKey: "bad timestamp"])
            }
            return JournalEntry(timestamp: ts, content: item.content, locationName: item.locationName)
        }
        guard journal.count == 7 else {
            throw NSError(domain: "P12T4", code: 3, userInfo: [NSLocalizedDescriptionKey: "expected 7 fixture entries"])
        }
        _ = try await connector.generateReply(payload: AIRequestPayload(
            prompt: densePrompt,
            contextEntries: journal
        ))
        print("PROBE_OK WIRE_CAPTURE port=\(port) battery=\(batteryName)")

        if mismatches > 0 {
            print("PII_BATTERY_RESULT: FAIL (\(mismatches) mismatches — see BYPASS/OVERREDACT items)")
            exit(1)
        }
        print("PII_BATTERY_RESULT: ALL_MATCH")
    }
}