import Foundation
import R0lling

// P11-T4 G4-1 — FRESH AI-payload wire re-verification (independent probe, run after the
// interrupted run1 which used a checksum-INVALID AFM fixture — see README audit section).
//
// PRODUCTION HermesConnector (real OpenAIChatRequestBuilder + real AIHTTPClient/URLSession)
// pointed at a LOCAL loopback logging proxy on 127.0.0.1:18807 (R14: never :18790; fresh port).
// Dummy token (R7). NO external sends ever.
//
// FRESH synthetic PII fixtures (distinct from P8-T2's set AND from run1's set):
//   prompt: email (invalid TLD), GR mobile, labeled Greek name, street-marker address,
//           LABELED AFM (AADE public example 090000045), BARE checksum-VALID AFM (912345674:
//           sum(91234567)=2798, 2798%11=4 → check 4), BARE checksum-INVALID 9-digit (123456780
//           — EXPECTED TO SURVIVE: documented P8-T2 residual, NOT a leak)
//   journal context entry: Luhn-valid test card, checksum-valid test IBAN, labeled AFM
//                         123456783 (sum(12345678)=1004, 1004%11=3 → check 3), intl phone
@main
struct P11T4G4PayloadProbe {
    static func main() async throws {
        let connector = HermesConnector(
            baseURLString: "http://127.0.0.1:18807/v1",
            authToken: "p11t4g4-dummy-token-not-real"
        )

        let journal = JournalEntry(
            content: "Πλήρωσα με 5555 5555 5555 4444 και έκανα transfer DE89 3704 0044 0532 0130 00. ΑΦΜ: 123456783",
            locationName: "Γραφείο +44 20 7123 4567"
        )
        let payload = AIRequestPayload(
            prompt: "Γνῶμη: το email g4second.probe@probe2.invalid — κλήση 6970123456. "
                + "Όνομα: Ειρήνη Δρακοπούλου, Λεωφόρος Αλεξάνδρας 24. "
                + "ΑΦΜ: 090000045. Εναλλακτικός 912345674. Referencia 123456780.",
            contextEntries: [journal]
        )

        let result = try await connector.generateReply(payload: payload)
        print("PROBE_REPLY_OK: \(result.reply)")
    }
}