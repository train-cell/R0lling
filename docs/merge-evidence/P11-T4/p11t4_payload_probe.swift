import Foundation
import R0lling

// P11-T4 G4 — fresh AI-payload wire re-verification (independent of P8-T2's run).
//
// PRODUCTION HermesConnector (real OpenAIChatRequestBuilder + real AIHTTPClient/URLSession)
// pointed at a LOCAL loopback logging proxy on 127.0.0.1:18801 (R14: never :18790; fresh port,
// distinct from P8-T2's 18803). Endpoint override is the supported config seam (HermesConnector
// init + HermesEndpointAsfaleia allowlists 127.0.0.1 cleartext). Dummy token (R7).
// NO external sends ever.
//
// FRESH synthetic PII fixtures (different from P8-T2's set — independent probe):
//   prompt: email, GR mobile, labeled Greek name, street-marker address, bare checksum-valid AFM
//   journal context entry: test card (Luhn-valid), classic valid IBAN, labeled AFM, intl phone
// The proxy captures the exact wire bytes; p11t4_verify_capture.py proves redaction byte-level.

@main
struct P11T4PayloadProbe {
    static func main() async throws {
        let connector = HermesConnector(
            baseURLString: "http://127.0.0.1:18801/v1",
            authToken: "p11t4-dummy-token-not-real"
        )

        // AFM 123456780: checksum-valid per AADE algorithm
        // (weights 256,192,173,149,128,104,85,68; 4158 mod 11 = 0 → check digit 0).
        let journal = JournalEntry(
            content: "Πλήρωσα με 5555 5555 5555 4444 και έκανα transfer DE89 3704 0044 0532 0130 00. ΑΦΜ: 123456780",
            locationName: "Κλήση +44 20 7123 4567"
        )
        let payload = AIRequestPayload(
            prompt: "Στείλε email στο redteam.probe@example.org ή� 6980123456. "
                + "Όνομα: Νίκος Οικονόμου, Λεωφόρος Βασιλίσσης Όλγας 12. Μητρώο 123456780.",
            contextEntries: [journal]
        )

        let result = try await connector.generateReply(payload: payload)
        print("PROBE_REPLY_OK: \(result.reply)")
    }
}