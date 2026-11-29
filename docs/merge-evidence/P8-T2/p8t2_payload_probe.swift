import Foundation
import R0lling

// P8-T2 G4 — independent check probe (plan §8: «Επιθεώρηση πραγματικών payloads μέσω local
// logging proxy, χωρίς εξωτερική αποστολή»).
//
// Uses the PRODUCTION HermesConnector (real OpenAIChatRequestBuilder + real AIHTTPClient/
// URLSession) pointed at the LOCAL loopback logging proxy on 127.0.0.1:18803 — the endpoint
// override is a supported config seam (HermesConnector init + HermesEndpointAsfaleia
// allowlists 127.0.0.1 cleartext). Dummy token (R7). NO external sends ever.
//
// The payload carries synthetic PII across every outbound text surface the builder touches:
// prompt (email, bare phone, labeled name, street address, bare checksum-valid AFM) and a
// journal context entry (card, IBAN, labeled AFM, location phone). The proxy captures the
// exact wire bytes; p8t2_verify_capture.py proves redaction byte-level.

@main
struct P8T2PayloadProbe {
    static func main() async throws {
        let connector = HermesConnector(
            baseURLString: "http://127.0.0.1:18803/v1",
            authToken: "p8t2-dummy-token-not-real"
        )

        let journal = JournalEntry(
            content: "Χρέωσε την 4111 1111 1111 1111 και γίνε transfer GR12 0110 1250 0000 0001 2345 678. ΑΦΜ: 090000045",
            locationName: "Κλήση +30 210 123 4567"
        )
        let payload = AIRequestPayload(
            prompt: "Επικοινώνησε με synthetic.user@example.com ή 6912345678. "
                + "Όνομα: Μαρία Παπαδοπούλου, Οδός Παπανδρέου 25. Αριθμός μητρώου 999999993.",
            contextEntries: [journal]
        )

        let result = try await connector.generateReply(payload: payload)
        print("PROBE_REPLY_OK: \(result.reply)")
    }
}