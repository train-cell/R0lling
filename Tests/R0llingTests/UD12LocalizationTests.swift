import XCTest
@testable import R0lling
import RollingCaptureKit

// UD-1 + UD-2 (user decisions 2026-12-09, red-team report §5 — F-P10T5-02 / F-P10T5-06):
//
//   UD-1 — localize the capture UI to Greek. The repo has NO localization infra app-wide
//   (no String Catalog / .strings), so the convention is GREEK LITERALS (matches the older
//   UI). This file pins, TDD red-first:
//     (a) the CaptureAssistantViewModel a11y/derived strings return Greek — the dispatch's
//         8 label properties + mic captions/hints + transcript entry labels + the honest
//         session-unavailable notice (glossary strings pinned verbatim);
//     (b) `AssistantBubbleText.sanitizeBubbleText` is UNAFFECTED by the localization pass
//         (UD-3 regression pin stays green — pure neutralizer, no string changes);
//     (c) a bounded source scan: the enumerated English-only user-facing literals no longer
//         appear in UI/Capture/** sources, and the Greek glossary strings are present.
//   UD-2 — RayBanInstructionsView port: source pins for the NEW file (all oracle sections,
//   translated + R0llingTheme) and the SettingsView §1 «Οδηγίες σύνδεσης» entry point.
//
// Pattern follows CaptureAssistantA11yTests (view-model-level label tests + #filePath source
// contracts; runs on macOS `swift test` without UIKit).

// MARK: - Test-local fake (minimal session seam for state-driven labels)

@MainActor
private final class FakeUD12Session: CaptureAssistantSessioning {
    var snapshot = CaptureAssistantSnapshot()
    private var handler: ((CaptureAssistantSnapshot) -> Void)?

    func startObserving(handler: @escaping (CaptureAssistantSnapshot) -> Void) {
        self.handler = handler
    }

    /// Test hook: simulate the session publishing a new snapshot (Combine sink in production).
    func push(_ newSnapshot: CaptureAssistantSnapshot) {
        snapshot = newSnapshot
        handler?(newSnapshot)
    }

    func connect() async {}
    func toggleListening() {}
    func interruptSpeaking() {}
    func snapHighRes() async {}
    func resetConversation() async {}
    func latestPreviewFrame() -> Data? { nil }
}

// MARK: - (a) View-model strings are Greek (glossary pinned verbatim)

@MainActor
final class UD12LocalizationTests: XCTestCase {

    private func makeViewModel(session: FakeUD12Session = FakeUD12Session()) -> CaptureAssistantViewModel {
        CaptureAssistantViewModel(session: session)
    }

    // MARK: Mic (dispatched property micAccessibilityLabel + captions/hints)

    func testMicAccessibilityLabelsAreGreek() {
        let session = FakeUD12Session()
        let viewModel = makeViewModel(session: session)

        XCTAssertEqual(viewModel.micAccessibilityLabel, "Επανασύνδεση στη γέφυρα του βοηθού")

        session.push(CaptureAssistantSnapshot(isConnected: true, state: .speaking))
        XCTAssertEqual(viewModel.micAccessibilityLabel, "Διακοπή απάντησης βοηθού")

        session.push(CaptureAssistantSnapshot(isConnected: true, state: .idle, isMicArmed: true))
        XCTAssertEqual(viewModel.micAccessibilityLabel, "Σίγαση μικροφώνου")

        session.push(CaptureAssistantSnapshot(isConnected: true, state: .idle, isMicArmed: false))
        XCTAssertEqual(viewModel.micAccessibilityLabel, "Έναρξη ακρόασης")

        // Hints (P6-T4 contract surface — same localization pass).
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .speaking))
        XCTAssertEqual(viewModel.micAccessibilityHint, "Διακόπτει την τρέχουσα απάντηση ή εκτέλεση εργαλείου")
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .idle, isMicArmed: true))
        XCTAssertEqual(viewModel.micAccessibilityHint, "Απενεργοποιεί τη συνεχή ακρόαση με ελεύθερα χέρια")
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .idle, isMicArmed: false))
        XCTAssertEqual(viewModel.micAccessibilityHint, "Ενεργοποιεί το μικρόφωνο για φωνητικές εντολές")
    }

    func testMicStatusCaptionIsGreek() {
        let session = FakeUD12Session()
        let viewModel = makeViewModel(session: session)

        // Disconnected → reconnect affordance.
        XCTAssertEqual(viewModel.micStatusCaption, "Επανασύνδεση")

        // Connected + listening → live.
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .listening, isMicArmed: true))
        XCTAssertEqual(viewModel.micStatusCaption, "ΖΩΝΤΑΝΑ")

        // Connected + idle + disarmed → muted.
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .idle, isMicArmed: false))
        XCTAssertEqual(viewModel.micStatusCaption, "Σε σίγαση")

        // Connected + idle + armed → active.
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .idle, isMicArmed: true))
        XCTAssertEqual(viewModel.micStatusCaption, "ΕΝΕΡΓΟ")

        // Processing → cancel affordance (disarmed) / automatic mic (armed).
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .thinking, isProcessing: true, isMicArmed: false))
        XCTAssertEqual(viewModel.micStatusCaption, "Ακύρωση")
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .thinking, isProcessing: true, isMicArmed: true))
        XCTAssertEqual(viewModel.micStatusCaption, "ΑΥΤΟΜΑΤΟ")

        // Speaking → stop affordance (disarmed) / automatic mic (armed).
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .speaking, isMicArmed: false))
        XCTAssertEqual(viewModel.micStatusCaption, "Διακοπή")
        session.push(CaptureAssistantSnapshot(isConnected: true, state: .speaking, isMicArmed: true))
        XCTAssertEqual(viewModel.micStatusCaption, "ΑΥΤΟΜΑΤΟ")
    }

    // MARK: Connection capsule (dispatched property connectionAccessibilityLabel)

    func testConnectionAccessibilityLabelIsGreek() {
        let session = FakeUD12Session()
        let provider = FakeUD12DeviceStateProvider()
        provider.state = CaptureAssistantDeviceState(
            telemetry: LiveGlassesTelemetry(batteryPercent: 64))
        let viewModel = CaptureAssistantViewModel(session: session, deviceStateProvider: provider)

        let label = viewModel.connectionAccessibilityLabel
        XCTAssertTrue(label.contains("Η γέφυρα αποσυνδέθηκε"), label)
        XCTAssertTrue(label.contains("Μπαταρία γυαλιών 64 τοις εκατό"), label)

        session.push(CaptureAssistantSnapshot(isConnected: true, frameSourceLabel: "Meta Ray-Ban"))
        let connected = viewModel.connectionAccessibilityLabel
        XCTAssertTrue(connected.contains("Η γέφυρα είναι συνδεδεμένη"), connected)
        XCTAssertTrue(connected.contains("Πηγή Meta Ray-Ban"), connected)
    }

    // MARK: Session-state pill (dispatched property sessionStateAccessibilityLabel)

    func testSessionStateAccessibilityLabelIsGreek() {
        let session = FakeUD12Session()
        let viewModel = makeViewModel(session: session)

        XCTAssertEqual(viewModel.sessionStateAccessibilityLabel, "Κατάσταση συνεδρίας: Αποσυνδεδεμένη")

        session.push(CaptureAssistantSnapshot(isConnected: true, state: .listening))
        XCTAssertEqual(viewModel.sessionStateAccessibilityLabel, "Κατάσταση συνεδρίας: Ακρόαση")

        session.push(CaptureAssistantSnapshot(isConnected: true, state: .thinking))
        XCTAssertEqual(viewModel.sessionStateAccessibilityLabel, "Κατάσταση συνεδρίας: Σκέφτεται")

        session.push(CaptureAssistantSnapshot(isConnected: true, state: .speaking))
        XCTAssertEqual(viewModel.sessionStateAccessibilityLabel, "Κατάσταση συνεδρίας: Μιλάει")

        session.push(CaptureAssistantSnapshot(isConnected: true, state: .idle))
        XCTAssertEqual(viewModel.sessionStateAccessibilityLabel, "Κατάσταση συνεδρίας: Έτοιμη")
    }

    // MARK: Mode picker (dispatched property modeAccessibilityLabel)

    func testModeAccessibilityLabelIsGreek() {
        let viewModel = makeViewModel()
        // The label FORMAT is localized; mode names stay CaptureKit data (proper-noun-like,
        // like custom-mode user data — never translated).
        XCTAssertEqual(viewModel.modeAccessibilityLabel(.general), "Λειτουργία Cyclops")
        XCTAssertEqual(viewModel.modeAccessibilityLabel(.qrScanner), "Λειτουργία QR & Docs")
    }

    // MARK: Status banner (dispatched property statusBannerAccessibilityLabel)

    func testStatusBannerAccessibilityLabelIsGreek() {
        let session = FakeUD12Session()
        let viewModel = makeViewModel(session: session)

        XCTAssertNil(viewModel.statusBannerAccessibilityLabel)

        // Live transcription wins (oracle banner priority).
        session.push(CaptureAssistantSnapshot(
            isConnected: true, liveTranscription: "τι βλέπω", statusMessage: "Σκέφτομαι…"))
        XCTAssertEqual(viewModel.statusBannerAccessibilityLabel, "Ζωντανή μεταγραφή")

        // Thinking/tool status only.
        session.push(CaptureAssistantSnapshot(isConnected: true, statusMessage: "Διαβάζω το καρέ…"))
        XCTAssertEqual(viewModel.statusBannerAccessibilityLabel, "Κατάσταση βοηθού")
    }

    // MARK: Action labels (dispatched properties: reconnect CTA, snap, reset, dismiss, journal)

    func testActionAccessibilityLabelsAreGreek() {
        let viewModel = makeViewModel()

        XCTAssertEqual(viewModel.reconnectCTAAccessibilityLabel, "Επανασύνδεση στη γέφυρα του βοηθού")
        XCTAssertEqual(viewModel.snapAccessibilityLabel, "Σύλληψη φωτογραφίας HD")
        XCTAssertEqual(viewModel.snapAccessibilityHint,
                       "Παίρνει μια φωτογραφία υψηλής ανάλυσης και ζητάει από τον βοηθό να τη διαβάσει ή να την περιγράψει.")
        XCTAssertEqual(viewModel.resetAccessibilityLabel, "Επαναφορά συνομιλίας")
        XCTAssertEqual(viewModel.resetAccessibilityHint,
                       "Διαγράφει τη μεταγραφή και ξεκινά νέα συνομιλία με τον βοηθό.")
        XCTAssertEqual(viewModel.errorDismissAccessibilityLabel, "Απόρριψη σφάλματος")
        XCTAssertEqual(viewModel.journalToolsAccessibilityLabel, "Εργαλεία βοηθού ημερολογίου")
        XCTAssertEqual(viewModel.journalToolsAccessibilityHint,
                       "Ανοίγει τον βοηθό AI του ημερολογίου με το παιχνίδι παρατήρησης και τον έλεγχο γευμάτων.")
    }

    // MARK: Transcript entries (dispatched property accessibilityLabel — speaker + tools)

    func testTranscriptEntryAccessibilityLabelIsGreek() {
        let user = CaptureAssistantTranscriptEntry(isUser: true, text: "τι βλέπω;")
        XCTAssertEqual(user.accessibilityLabel, "Εσύ: τι βλέπω;")

        let assistant = CaptureAssistantTranscriptEntry(isUser: false, text: "Βλέπω μια καρέκλα.")
        XCTAssertEqual(assistant.accessibilityLabel, "Βοηθός: Βλέπω μια καρέκλα.")

        let withTools = CaptureAssistantTranscriptEntry(
            isUser: false, text: "Done.", toolCallNames: ["vault_save", "web_search"])
        XCTAssertEqual(withTools.accessibilityLabel,
                       "Βοηθός: Done. Χρησιμοποιημένα εργαλεία: vault_save, web_search")
    }

    // MARK: Honest session-unavailable notice

    func testSessionUnavailableMessageIsGreek() {
        let viewModel = CaptureAssistantViewModel() // no session seam → honest notice
        let message = try? XCTUnwrap(viewModel.sessionUnavailableMessage)
        XCTAssertFalse(message!.contains("Assistant session unavailable"), message!)
        XCTAssertTrue(message!.contains("δεν είναι διαθέσιμη"), message!)
    }

    // MARK: - (b) sanitizeBubbleText UNAFFECTED (UD-3 regression pin stays green)

    func testSanitizeBubbleTextUnaffectedByLocalization() {
        // UD-3 contract (UD3RemediationTests): link/image syntax → honest plain text;
        // plain text + bare URLs byte-identical. The localization pass must not touch it.
        XCTAssertEqual(
            AssistantBubbleText.sanitizeBubbleText("[label](https://e.invalid)"),
            "label (https://e.invalid)")
        XCTAssertEqual(
            AssistantBubbleText.sanitizeBubbleText("![alt](https://e.invalid)"),
            "alt (https://e.invalid)")
        XCTAssertEqual(
            AssistantBubbleText.sanitizeBubbleText("[](https://e.invalid)"),
            "(https://e.invalid)")
        XCTAssertEqual(AssistantBubbleText.sanitizeBubbleText("[label]()"), "label")

        let plain = "Απλό κείμενο με γυμνό URL https://e.invalid — byte-identical."
        XCTAssertEqual(AssistantBubbleText.sanitizeBubbleText(plain), plain)
    }

    // MARK: - (c) Bounded source scans (UD-1 negative + positive, UD-2 port pins)

    private static func repoRoot() -> String {
        // #filePath = <repo>/Tests/R0llingTests/UD12LocalizationTests.swift
        let testFile = #filePath
        let testsDir = (testFile as NSString).deletingLastPathComponent
        let testParent = (testsDir as NSString).deletingLastPathComponent
        return (testParent as NSString).deletingLastPathComponent
    }

    private func readSource(_ relativePath: String) throws -> String {
        let url = URL(fileURLWithPath: Self.repoRoot()).appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// The enumerated English-only USER-FACING literals (UD-1 inventory — superset of the
    /// red team's "17 unique") that must no longer appear as string literals in UI/Capture/**
    /// after localization. Bounded by design: exact quoted-literal fragments only. SF Symbol
    /// names, accessibilityIdentifiers, hex colors and product/protocol names (Meta Ray-Ban,
    /// Cyclops, Hermes, HD, STT/TTS) are NOT user-facing copy and legitimately stay.
    func testCaptureSourcesContainNoEnglishUserFacingStrings() throws {
        let files = [
            "Sources/R0lling/UI/Capture/CaptureAssistantView.swift",
            "Sources/R0lling/UI/Capture/CaptureAssistantViewModel.swift",
            "Sources/R0lling/UI/Capture/AddCustomModeView.swift",
            "Sources/R0lling/UI/Capture/GlassesTelemetryPanel.swift",
            "Sources/R0lling/UI/Capture/GlassesPermissionStatusCard.swift",
            "Sources/R0lling/UI/Capture/CaptureAssistantLiveSession.swift",
        ]
        let forbidden: [String] = [
            // ViewModel — mic/connection/banner/action labels + captions.
            "\"Reconnect to the assistant bridge\"", "\"Stop assistant reply\"",
            "\"Mute microphone\"", "\"Start listening\"",
            "\"Bridge connected\"", "\"Bridge disconnected\"",
            "\"Session state: ", "\"Live transcription\"", "\"Assistant status\"",
            "\"Capture HD photo\"", "\"Dismiss error\"", "\"Journal assistant tools\"",
            "\"Tools used: ", "\"You\" : \"Assistant\"",
            "\"Reconnect\"", "\"LIVE\"", "\"AUTO-MIC\"", "\"ARMED\"", "\"Muted\"",
            "\"Cancel\"", "\"Stop\"",
            "\"Interrupts the current reply or tool run\"",
            "\"Disarms continuous hands-free listening\"",
            "\"Arms the microphone for voice commands\"",
            "\"Takes a high-resolution snapshot", "\"Clears the transcript and starts",
            "\"Opens the journal AI assistant",
            "\"Assistant session unavailable in this environment",
            // View — dialog, picker, preview, banners, buttons, bubble labels.
            "\"Reset conversation and assistant session?\"", "\"Reset Conversation\"",
            "\"Add custom mode\"", "\"Edit Mode\"", "\"Delete Mode\"",
            "\"Bridge offline — tap to reconnect\"", "\"Waiting for frames from ",
            "\"Live preview is available on device\"",
            "\"Live preview from the glasses camera\"",
            "\"Reset\"", "\"HD Snap\"",
            // AddCustomModeView — form sections, headers, footers, buttons.
            "\"Mode Name\"", "\"e.g. Chef, Gardener, Tutor\"", "\"Mode name\"",
            "\"Icon\"", "\"Color\"", "\"Mode notes\"", "\"Notes (Optional)\"",
            "\"Quick actions, comma separated\"", "\"Quick Actions (comma-separated)\"",
            "\"Suggested 1-tap commands shown when this mode is selected.\"",
            "\"Cyclops uses your local Hermes persona",
            "\"Preview\"", "\"Untitled Mode\"", "\"Custom quick-action preset\"",
            "\"New Custom Mode\"", "\"Edit Custom Mode\"", "\"Save\"",
            // Permission card + telemetry panel.
            "\"Open the Meta AI app to grant camera access", "\"Re-check\"",
            "\"Link\"", "\"Battery\"", "\"Charging\"", "\"Hinges\"", "\"Worn\"", "\"Thermal\"",
            "\"Simulation mode — no live glasses device", "\"Not reported\"",
        ]
        for file in files {
            let source = try readSource(file)
            for fragment in forbidden {
                XCTAssertFalse(
                    source.contains(fragment),
                    "\(file) still contains the English-only user-facing literal \(fragment)")
            }
        }
    }

    /// Positive pins: the Greek glossary strings are present in the owned sources.
    func testCaptureSourcesContainGreekGlossaryStrings() throws {
        let viewModel = try readSource("Sources/R0lling/UI/Capture/CaptureAssistantViewModel.swift")
        for expected in [
            "Επανασύνδεση στη γέφυρα του βοηθού", // glossary (mic + reconnect CTA)
            "Σίγαση μικροφώνου",                   // glossary
            "Η γέφυρα είναι συνδεδεμένη",          // glossary
            "Η γέφυρα αποσυνδέθηκε",              // glossary
            "Κατάσταση συνεδρίας: ",
            "Ζωντανή μεταγραφή",                   // glossary
            "Κατάσταση βοηθού",                    // glossary
            "Σύλληψη φωτογραφίας HD",              // glossary
            "Απόρριψη σφάλματος",                  // glossary
            "Εργαλεία βοηθού ημερολογίου",         // glossary
            "Λειτουργία \\(mode.name)",
        ] {
            XCTAssertTrue(viewModel.contains(expected), "ViewModel missing Greek string \(expected)")
        }

        let view = try readSource("Sources/R0lling/UI/Capture/CaptureAssistantView.swift")
        for expected in [
            "Προσθήκη προσαρμοσμένης λειτουργίας", // glossary
            "Τηλεμετρία γυαλιών",                  // glossary
            "Προειδοποίηση θερμοκρασίας γυαλιών",  // glossary
            "Κατάσταση βοηθού",                    // banner fallback label
        ] {
            XCTAssertTrue(view.contains(expected), "View missing Greek string \(expected)")
        }

        let addMode = try readSource("Sources/R0lling/UI/Capture/AddCustomModeView.swift")
        for expected in ["Όνομα λειτουργίας", "Σημειώσεις λειτουργίας"] {
            XCTAssertTrue(addMode.contains(expected), "AddCustomModeView missing Greek string \(expected)")
        }
    }

    // MARK: - UD-2: RayBanInstructionsView port + SettingsView entry point

    func testRayBanInstructionsViewPortedWithAllOracleSections() throws {
        let source = try readSource("Sources/R0lling/UI/Capture/RayBanInstructionsView.swift")
        // Header + every oracle section (translated), R0llingTheme adaptation, and the three
        // oracle-faithful external links (Meta AI app / DAT docs / community forum).
        for expected in [
            "Ρύθμιση Meta Ray-Ban",
            "Διαμόρφωση Λειτουργίας Προγραμματιστή",
            "Προαπαιτούμενα",
            "Βήμα 1: Ζευγάρωμα των γυαλιών σας",
            "Βήμα 2: Ενεργοποίηση Λειτουργίας Προγραμματιστή",
            "Βήμα 3: Σύνδεση στο R0lling",
            "Αποσφήνωση προβλημάτων",
            "https://apps.apple.com/app/meta-ai/id1662457680",
            "https://wearables.developer.meta.com/docs/develop/",
            "https://github.com/facebook/meta-wearables-dat-ios/discussions",
            "R0llingTheme",
        ] {
            XCTAssertTrue(source.contains(expected), "RayBanInstructionsView missing \(expected)")
        }
        // All 12 oracle steps ported (numbered stepView calls, oracle helper shape).
        for step in 1...12 {
            XCTAssertTrue(
                source.contains("stepView(\(step),"),
                "RayBanInstructionsView missing oracle step \(step)")
        }
    }

    func testSettingsViewGlassesSectionHasInstructionsEntry() throws {
        let settings = try readSource("Sources/R0lling/UI/SettingsView.swift")
        XCTAssertTrue(settings.contains("Οδηγίες σύνδεσης"),
                      "Settings §1 must expose the «Οδηγίες σύνδεσης» entry point (UD-2)")
        XCTAssertTrue(settings.contains("RayBanInstructionsView("),
                      "Settings §1 must present the ported RayBanInstructionsView sheet (UD-2)")
    }
}

// MARK: - Test-local device-state fake (battery-bearing telemetry for the connection label)

@MainActor
private final class FakeUD12DeviceStateProvider: CaptureAssistantDeviceStateProviding {
    var state = CaptureAssistantDeviceState()
    func currentDeviceState() -> CaptureAssistantDeviceState { state }
}