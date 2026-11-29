import XCTest
@testable import R0lling

/// P8-T2 · Context & PII — contract tests for the outbound AI text path.
///
/// Contract (master plan §8 P8-T2): Journal context OFF by default, max 5 entries;
/// PII redaction on EVERY outbound text (including capture transcripts).
///
/// Scope note (R9 — settled after reading the egress chain): `AIHTTPClient.postJSON` is the
/// only URLSession egress in the R0lling target and both connectors build their body through
/// `OpenAIChatRequestBuilder`, so the builder is the single choke point for app-originated
/// provider-bound text. The bridge WS frame path (RollingCaptureKit/Transport, P8-T1) is a
/// documented boundary outside this task's owned files.
///
/// Fixtures are synthetic only (R7): example.com domains, published test cards/IBANs, the
/// AADE public AFM example (090000045), 555-range phones, generic Greek names.
final class PIIRedactionBypassTests: XCTestCase {
    // MARK: - Fixtures (synthetic)

    private static let baseTime = Date(timeIntervalSince1970: 1_800_000_000)

    /// Zero-padded so `contains("entry-009")` can never collide with a longer index token.
    private func entry(_ index: Int, content: String? = nil, source: EntrySource = .manual) -> JournalEntry {
        JournalEntry(
            timestamp: Self.baseTime.addingTimeInterval(TimeInterval(index * 60)),
            content: content ?? String(format: "entry-%03d", index),
            source: source
        )
    }

    /// Concatenates every provider-bound string in a serialized body (text + vision parts).
    private func providerText(from body: Data) throws -> String {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        return messages.compactMap { message -> String? in
            guard let content = message["content"] else { return nil }
            if let text = content as? String { return text }
            guard let parts = content as? [[String: Any]] else { return nil }
            return parts.compactMap { $0["text"] as? String }.joined(separator: " ")
        }.joined(separator: "\n")
    }

    private func occurrences(of needle: String, in haystack: String) -> Int {
        haystack.components(separatedBy: needle).count - 1
    }

    private func buildBody(
        payload: AIRequestPayload,
        maximumBytes: Int = OpenAIChatRequestBuilder.maximumRequestBodyBytes
    ) throws -> Data {
        try OpenAIChatRequestBuilder.buildBoundedRequestBody(
            payload: payload,
            defaultSystemPrompt: "system",
            memoryHeader: "memory",
            model: "test-model",
            temperature: 0.2,
            maximumBytes: maximumBytes
        )
    }

    /// Captures the payload a connector receives — mirrors verification/ai_privacy_flow_probe.swift.
    private actor P8T2CapturingConnector: AIConnectorProtocol {
        nonisolated let providerType: AIProviderType = .directAPI
        private var capturedPayloads: [AIRequestPayload] = []

        func generateReply(payload: AIRequestPayload) async throws -> AIResponseResult {
            capturedPayloads.append(payload)
            return AIResponseResult(reply: "stub")
        }

        func describeImage(imageData: Data, question: String?) async throws -> String { "" }
        func summarizeDay(entries: [JournalEntry]) async throws -> String { "" }

        func capturedPayload() -> AIRequestPayload? { capturedPayloads.last }
    }

    // MARK: - (a) Journal context OFF by default

    /// Builder level: a payload that carries no journal entries (the default construction,
    /// and what the router produces when `includeJournalInChat` is false) emits zero journal
    /// messages — only system + prompt.
    func testDefaultPayloadEmitsNoJournalContextMessages() throws {
        let payload = AIRequestPayload(prompt: "Τι έκανα σήμερα;")
        XCTAssertEqual(payload.contextEntries, [])

        let body = try buildBody(payload: payload)
        let text = try providerText(from: body)

        XCTAssertEqual(occurrences(of: "[Καταγραφή", in: text), 0)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 2) // system + prompt only
    }

    /// Router level (production entry point): with DEFAULT settings, askAssistant must not put
    /// journal entries or agent memory into the payload — and the serialized body built from
    /// that payload must contain no journal content. This pins «Journal context OFF by default»
    /// end-to-end at the boundaries this task owns (builder + router seam).
    func testRouterDefaultSettingsSendNoJournalContextToEndOfBody() async throws {
        let entries = [entry(0, content: "Ψηλά απόρρητο περιεχόμενο 0"), entry(1), entry(2)]
        let memory = AgentMemory(
            memoryNotes: "μνημη-πληροφορίες-1",
            userPreferences: "προτιμήσεις-2",
            openLoops: "εκκρεμότητες-3"
        )
        let connector = P8T2CapturingConnector()
        let router = AIRouter(settings: AISettings(), connectorOverrideForTesting: connector)

        try await router.askAssistant(prompt: "ερώτημα", contextEntries: entries, agentMemory: memory)

        let captured = await connector.capturedPayload()
        let payload = try XCTUnwrap(captured)
        XCTAssertTrue(payload.contextEntries.isEmpty, "Journal context must be OFF by default")
        XCTAssertNil(payload.agentMemoryContext, "Agent memory must be OFF by default")

        let text = try providerText(from: try buildBody(payload: payload))
        XCTAssertEqual(occurrences(of: "[Καταγραφή", in: text), 0)
        XCTAssertFalse(text.contains("Ψηλά απόρρητο περιεχόμενο 0"))
        XCTAssertFalse(text.contains("μνημη-πληροφορίες-1"))
    }

    // MARK: - (b) Max 5 entries when explicitly enabled

    /// Enabled path: includeJournalInChat=true with a 100-entry journal → the payload and the
    /// serialized body carry at most the newest 5 entries, in chronological order.
    func testEnabledJournalContextIsCappedAtFiveInSerializedBody() async throws {
        let entries = (0..<100).map { entry($0) }
        let settings = AISettings(includeJournalInChat: true) // maxContextEntries defaults to 5
        let connector = P8T2CapturingConnector()
        let router = AIRouter(settings: settings, connectorOverrideForTesting: connector)

        try await router.askAssistant(prompt: "σύνοψη", contextEntries: entries, agentMemory: nil)

        let captured = await connector.capturedPayload()
        let payload = try XCTUnwrap(captured)
        XCTAssertEqual(payload.contextEntries.map(\.content), (95..<100).map { String(format: "entry-%03d", $0) })

        let text = try providerText(from: try buildBody(payload: payload))
        XCTAssertEqual(occurrences(of: "[Καταγραφή", in: text), 5, "Hard cap is 5 journal entries")
        for index in 95..<100 {
            XCTAssertTrue(text.contains(String(format: "entry-%03d", index)))
        }
        for index in 0..<95 {
            XCTAssertFalse(text.contains(String(format: "entry-%03d", index)), "entry-\(index) must be outside the cap")
        }
        // Chronological order inside the body (oldest of the five first).
        var positions: [String.Index] = []
        for index in 95..<100 {
            let range = try XCTUnwrap(text.range(of: String(format: "entry-%03d", index)))
            positions.append(range.lowerBound)
        }
        XCTAssertEqual(positions, positions.sorted())
    }

    /// The router clamps a configured limit above the hard maximum, and a 0 limit disables
    /// context entirely; the builder selection itself also bounds any caller-supplied limit.
    func testConfiguredLimitIsClampedToHardMaximumFive() async throws {
        let entries = (0..<20).map { entry($0) }
        let connector = P8T2CapturingConnector()
        let router = AIRouter(
            settings: AISettings(includeJournalInChat: true, maxContextEntries: 50),
            connectorOverrideForTesting: connector
        )

        try await router.askAssistant(prompt: "σύνοψη", contextEntries: entries, agentMemory: nil)
        let captured = await connector.capturedPayload()
        let payload = try XCTUnwrap(captured)
        XCTAssertEqual(payload.contextEntries.count, 5, "Configured limit above 5 must clamp to the hard maximum")

        XCTAssertEqual(OpenAIChatRequestBuilder.selectedContextEntries(from: entries, limit: 100).count, 5)
        XCTAssertEqual(OpenAIChatRequestBuilder.selectedContextEntries(from: entries, limit: 0).count, 0)

        let zeroConnector = P8T2CapturingConnector()
        let zeroRouter = AIRouter(
            settings: AISettings(includeJournalInChat: true, maxContextEntries: 0),
            connectorOverrideForTesting: zeroConnector
        )
        try await zeroRouter.askAssistant(prompt: "σύνοψη", contextEntries: entries, agentMemory: nil)
        let zeroCaptured = await zeroConnector.capturedPayload()
        let zeroPayload = try XCTUnwrap(zeroCaptured)
        XCTAssertTrue(zeroPayload.contextEntries.isEmpty)
    }

    // MARK: - (c) Redaction bypass battery — deterministic catches

    func testEmailVariantsAreRedacted() {
        let source = """
        Επικοινώνησε με synthetic.user@example.com ή USER@EXAMPLE.COM και first.last+tag@example.co.uk.
        """
        let redacted = OutboundPIIRedactor.redact(source)
        XCTAssertFalse(redacted.contains("synthetic.user@example.com"))
        XCTAssertFalse(redacted.contains("USER@EXAMPLE.COM"))
        XCTAssertFalse(redacted.contains("first.last+tag@example.co.uk"))
        XCTAssertTrue(redacted.contains("[REDACTED]"))
    }

    func testIBANVariantsAreRedactedAndChecksumInvalidOnesPreserved() {
        for iban in [
            "GR12 0110 1250 0000 0001 2345 678",
            "GR12-0110-1250-0000-0001-2345-678",
            "GR1201101250000000012345678",
            "GB82 WEST 1234 5698 7654 32"
        ] {
            let redacted = OutboundPIIRedactor.redact("IBAN \(iban) τώρα")
            XCTAssertFalse(redacted.contains(iban), "Valid IBAN must be redacted: \(iban)")
        }

        // Checksum-invalid lookalikes are NOT PII-confirmed → preserved byte-identical
        // (no over-redaction; mirrors the existing invalid-card/IBAN pins).
        let invalid = "IBAN GR12 0110 1250 0000 0001 2345 679 και GB83 WEST 1234 5698 7654 32"
        XCTAssertEqual(OutboundPIIRedactor.redact(invalid), invalid)
    }

    func testCardVariantsAreRedactedAndLuhnInvalidOnesPreserved() {
        for card in [
            "4111 1111 1111 1111",
            "4111-1111-1111-1111",
            "4111111111111111",
            "3782 822463 10005"
        ] {
            let redacted = OutboundPIIRedactor.redact("Κάρτα \(card) έληξε")
            XCTAssertFalse(redacted.contains(card), "Valid card must be redacted: \(card)")
        }

        let invalid = "Κάρτα 4111 1111 1111 1112 έληξε"
        XCTAssertEqual(OutboundPIIRedactor.redact(invalid), invalid)
    }

    func testLabeledAFMIsRedacted() {
        for source in [
            "ΑΦΜ: 123456789 στο τιμολόγιο",
            "AFM 090000045 της εταιρείας",
            "tax ID: 999999993 για το ΦΠΑ"
        ] {
            let redacted = OutboundPIIRedactor.redact(source)
            XCTAssertFalse(redacted.contains("123456789"), source)
            XCTAssertFalse(redacted.contains("090000045"), source)
            XCTAssertFalse(redacted.contains("999999993"), source)
        }
    }

    /// Bare (unlabeled) 9-digit numbers are redacted ONLY when they pass the official AFM
    /// checksum (sum = d1·256 + … + d8·2; (sum mod 11) mod 10 = d9 — verified against the
    /// published AADE example algorithm). This catches real AFMs without corrupting arbitrary
    /// 9-digit reference numbers (a checksum-invalid run is preserved byte-identical).
    func testBareAFMWithValidChecksumIsRedactedAndInvalidOnesPreserved() {
        // 090000045 = the AADE public example (valid); 999999993 also passes the checksum.
        for afm in ["090000045", "999999993"] {
            let redacted = OutboundPIIRedactor.redact("Ο αριθμός είναι \(afm) στο μητρώο")
            XCTAssertFalse(redacted.contains(afm), "Checksum-valid bare AFM must be redacted: \(afm)")
        }

        // 123456789 fails the checksum (check digit would be 3) → preserved, no over-redaction.
        let invalid = "Ο κωδικός είναι 123456789 στο μητρώο"
        XCTAssertEqual(OutboundPIIRedactor.redact(invalid), invalid)
    }

    func testGreekPhoneFormatsAreRedacted() {
        for phone in [
            "6912345678",          // bare mobile
            "2101234567",          // bare landline
            "210 123 4567",        // grouped landline
            "210 1234567",         // area-code split (3+7)
            "2310 123456",         // area-code split (4+6)
            "+30 691 234 5678",
            "0030 210 1234567"
        ] {
            let redacted = OutboundPIIRedactor.redact("Κάλεσε στο \(phone) αύριο")
            XCTAssertFalse(redacted.contains(phone), "GR phone must be redacted: \(phone)")
        }
    }

    func testInternationalPhoneFormatsAreRedacted() {
        for phone in [
            "+1 415 555 0100",
            "+44 20 7946 0958",
            "0049 30 123456",
            "+306912345678"
        ] {
            let redacted = OutboundPIIRedactor.redact("Call \(phone) now")
            XCTAssertFalse(redacted.contains(phone), "Intl phone must be redacted: \(phone)")
        }
    }

    // MARK: - (c) Greek names/addresses — BEST EFFORT (honest accounting)

    /// Caught: labeled name fields and honorific-anchored Greek names.
    func testGreekNamesBestEffortLabeledAndHonorific() {
        let labeled = "Όνομα: Μαρία Παπαδοπούλου, Επώνυμο: Κωστόπουλος"
        let redactedLabeled = OutboundPIIRedactor.redact(labeled)
        XCTAssertFalse(redactedLabeled.contains("Μαρία Παπαδοπούλου"))
        XCTAssertFalse(redactedLabeled.contains("Κωστόπουλος"))

        let honorific = "Μίλησα με τον κύριο Παπαδόπουλο και την κυρία Ελένη Δρακοπούλου"
        let redactedHonorific = OutboundPIIRedactor.redact(honorific)
        XCTAssertFalse(redactedHonorific.contains("Παπαδόπουλο"), "Honorific-anchored name must be redacted")
        XCTAssertFalse(redactedHonorific.contains("Ελένη Δρακοπούλου"))

        // Documented MISS (honest boundary): a free-form Greek name with no label/honorific is
        // NOT caught — deterministic regex cannot reliably distinguish Greek proper nouns from
        // common nouns, and LocalEntityRecognizer is a clip tagger, not PII NER. Pinned so the
        // limitation is explicit and never overclaimed.
        let freeForm = "Η Μαρία Παπαδοπούλου ήρθε στο σπίτι της"
        XCTAssertEqual(OutboundPIIRedactor.redact(freeForm), freeForm)
    }

    /// Caught: street-marker-anchored Greek addresses (Οδός/Λεωφόρος/Πλατεία + name [+ number]).
    /// Documented MISS: unmarked addresses ("Κολωνακίου 25") are not caught.
    func testGreekAddressesBestEffortStreetMarkers() {
        for address in [
            "Οδός Παπανδρέου 25",
            "Λεωφόρος Βασιλίσσης Όλγας 48",
            "Πλατεία Κολωνακίου"
        ] {
            let redacted = OutboundPIIRedactor.redact("Μένω \(address) στην Αθήνα")
            XCTAssertFalse(redacted.contains(address), "Street-marker address must be redacted: \(address)")
        }

        let unmarked = "Πήγα στην οδό Κολωνακίου 25 και επέστρεψα"
        // Lowercase «οδό» (not a marker-anchored proper address) stays untouched — documented.
        XCTAssertEqual(OutboundPIIRedactor.redact(unmarked), unmarked)
    }

    // MARK: - (e) Non-PII preservation + stability

    /// Redaction must never corrupt non-PII text beyond the documented scope: Greek prose,
    /// ISO dates, dotted European dates/numbers, decimals, times, short numbers and TLD-less
    /// email-lookalikes all survive byte-identical.
    func testNonPIITextIsPreservedByteIdentical() {
        let corpus = [
            "Σήμερα περπάτησα στο κέντρο της Αθήνας στις 14:30 με τον φίλο μου.",
            "Η συνάντηση είναι στις 2026-12-09 ώρα 10:00.",
            "Κόστος 12,50 ευρώ και βάρος 84,3 κιλά.",
            "Παράσταση 12.03.2026 και έτος 2026.",
            "Απόθεμα 12.345.678 μονάδες και ποσότητα 1.234 τεμαχίων.",
            "Delivery 12345 on 2026-10-10.",
            "Γράψε στο delivery@example χωρίς TLD για δοκιμή.",
            "Το πακέτο ζυγίζει 9 κιλά και το κόστος είναι 20 ευρώ."
        ]
        for text in corpus {
            XCTAssertEqual(OutboundPIIRedactor.redact(text), text, "Non-PII text corrupted: \(text)")
        }
    }

    /// Redaction is stable: applying it twice equals applying it once (the [REDACTED] marker
    /// never feeds a new match), on a combined PII+non-PII string.
    func testRedactionIsIdempotent() {
        let source = """
        Στείλε στο synthetic.user@example.com ή το GR12 0110 1250 0000 0001 2345 678.
        Καρτέλα 4111 1111 1111 1111, ΑΦΜ: 090000045, τηλ. +30 691 234 5678.
        Η ημερομηνία 2026-12-09 και το ποσό 12,50 ευρώ μένουν άθικτα.
        """
        let once = OutboundPIIRedactor.redact(source)
        let twice = OutboundPIIRedactor.redact(once)
        XCTAssertEqual(twice, once)
    }

    // MARK: - (c/d/e) End-to-end serialized body — every outbound field redacted

    /// Byte-level proof inside the unit suite: a PII-laden payload (prompt + system + memory +
    /// journal entries) produces a serialized body with no PII substrings and redaction markers.
    func testSerializedBodyContainsNoPIIAndCarriesRedactionMarkers() throws {
        let journal = JournalEntry(
            content: "Χρέωσε την 4111-1111-1111-1111 και γίνε transfer GR12 0110 1250 0000 0001 2345 678",
            locationName: "Κλήση +30 210 123 4567"
        )
        let payload = AIRequestPayload(
            prompt: "Επικοινώνησε με synthetic.user@example.com, ΑΦΜ 090000045",
            systemPrompt: "Προσωπικό contact alex@example.com",
            contextEntries: [journal],
            agentMemoryContext: "SSN 123-45-6789"
        )

        let body = try buildBody(payload: payload)
        let text = try providerText(from: body)

        for identifier in [
            "synthetic.user@example.com",
            "alex@example.com",
            "4111-1111-1111-1111",
            "GR12 0110 1250 0000 0001 2345 678",
            "+30 210 123 4567",
            "123-45-6789"
        ] {
            XCTAssertFalse(text.contains(identifier), "Provider text leaked: \(identifier)")
        }
        // Bare checksum-valid AFM inside the prompt must be gone too.
        XCTAssertFalse(text.contains("090000045"))
        XCTAssertTrue(text.contains("[REDACTED]"))
    }

    /// (d) Capture transcripts on the outbound path: an STT-style transcript used as a prompt,
    /// and capture-derived journal entries (EntrySource .voice/.glasses — what JournalMediaImporter
    /// writes from capture outcomes), are redacted when they reach the serialized body.
    func testCaptureTranscriptsAreRedactedOnOutboundPath() throws {
        let transcriptPrompt = """
        Θύμισέ μου να καλέσω τον γιατρό στο 6912345678 και να στείλω το τιμολόγιο \
        με ΑΦΜ 090000045 στον synthetic.user@example.com.
        """
        let voiceEntry = JournalEntry(
            content: "Transcript από τα γυαλιά: χρέωσε την κάρτα 4111 1111 1111 1111 και το IBAN GR1201101250000000012345678",
            source: .voice
        )
        let glassesEntry = JournalEntry(
            content: "Σημείωση: στείλε στο first.last+tag@example.co.uk και κάλεσε το 2310 123456",
            source: .glasses
        )
        let payload = AIRequestPayload(
            prompt: transcriptPrompt,
            contextEntries: [voiceEntry, glassesEntry]
        )

        let text = try providerText(from: try buildBody(payload: payload))

        for identifier in [
            "6912345678",
            "090000045",
            "synthetic.user@example.com",
            "4111 1111 1111 1111",
            "GR1201101250000000012345678",
            "first.last+tag@example.co.uk",
            "2310 123456"
        ] {
            XCTAssertFalse(text.contains(identifier), "Capture transcript leaked: \(identifier)")
        }
        XCTAssertTrue(text.contains("[REDACTED]"))
    }
}