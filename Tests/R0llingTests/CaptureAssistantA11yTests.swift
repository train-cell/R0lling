import XCTest
@testable import R0lling
import RollingCaptureKit

// P6-T4 (master plan §8): "Accessibility & visual QA" — VoiceOver labels, Dynamic Type,
// contrast, focus order, reduced motion. TDD red-first per plan §6 / R3:
//
//   (a) VIEW-MODEL-LEVEL label tests — the P6-T1 pattern (micAccessibilityLabel /
//       connectionAccessibilityLabel live on CaptureAssistantViewModel; the thin view only
//       renders derived values). P6-T4 extends that surface to the remaining contract
//       elements: mode picker, status banner (label+value), snap, reset, error dismiss,
//       journal-tools, session-state pill, reconnect CTA and transcript entries (tool-call
//       names were previously dropped from the combined VoiceOver label).
//   (b) SOURCE-CONTRACT tests — pin required accessibility attributes on the key controls
//       of Sources/R0lling/UI/Capture/** (identifiers, hidden decorative icons, scalable
//       mic caption font, preview-surface label, accessible contrast tokens, reduced-motion
//       guards, top-to-bottom reading order). These run on macOS `swift test` without UIKit.
//
// No ModeManager persistence dependency here: the label functions under test are pure over
// their inputs (the mode passed in / the pushed snapshot), so no UserDefaults cleanup is
// needed — unlike CaptureAssistantViewTests, which asserts initial visible-mode state.

// MARK: - Test-local fake (minimal session seam for banner/state-driven labels)

@MainActor
private final class FakeA11ySession: CaptureAssistantSessioning {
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

// MARK: - View-model a11y label tests

@MainActor
final class CaptureAssistantA11yTests: XCTestCase {

    private func makeViewModel(session: FakeA11ySession = FakeA11ySession()) -> CaptureAssistantViewModel {
        CaptureAssistantViewModel(session: session)
    }

    // MARK: Session-state pill

    func testSessionStateAccessibilityLabelAdaptsToState() {
        let session = FakeA11ySession()
        let viewModel = makeViewModel(session: session)

        // UD-1: Greek prefix + display-layer state names (raw values stay CaptureKit data).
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

    // MARK: Mode picker

    func testModeAccessibilityLabelNamesTheMode() {
        let viewModel = makeViewModel()
        // UD-1: localized label FORMAT («Λειτουργία X»); mode names stay CaptureKit data.
        XCTAssertEqual(viewModel.modeAccessibilityLabel(.general), "Λειτουργία Cyclops")
        XCTAssertEqual(viewModel.modeAccessibilityLabel(.qrScanner), "Λειτουργία QR & Docs")
        // Built-in modes only: the label is a pure interpolation of mode.name (the same
        // path custom modes take); constructing one here would need ModeManager persistence
        // cleanup — out of proportion for a string-format contract.
    }

    // MARK: Status banner (label + value)

    func testStatusBannerAccessibilityLabelAndValue() {
        let session = FakeA11ySession()
        let viewModel = makeViewModel(session: session)

        // No banner → no label/value (the view renders nothing).
        XCTAssertNil(viewModel.statusBannerAccessibilityLabel)
        XCTAssertNil(viewModel.statusBannerAccessibilityValue)

        // Live transcription wins (oracle banner priority) → waveform label + text value.
        session.push(CaptureAssistantSnapshot(
            isConnected: true, liveTranscription: "what do you see", statusMessage: "Thinking…"))
        XCTAssertEqual(viewModel.statusBannerAccessibilityLabel, "Ζωντανή μεταγραφή") // UD-1 glossary
        XCTAssertEqual(viewModel.statusBannerAccessibilityValue, "what do you see")

        // Thinking/tool status only → sparkles label.
        session.push(CaptureAssistantSnapshot(isConnected: true, statusMessage: "Reading the frame…"))
        XCTAssertEqual(viewModel.statusBannerAccessibilityLabel, "Κατάσταση βοηθού") // UD-1 glossary
        XCTAssertEqual(viewModel.statusBannerAccessibilityValue, "Reading the frame…")
    }

    // MARK: Snap / reset / error dismiss / journal tools / reconnect CTA

    func testSnapAccessibilityStrings() {
        let viewModel = makeViewModel()
        // UD-1: Greek glossary strings (HD kept — quality term).
        XCTAssertEqual(viewModel.snapAccessibilityLabel, "Σύλληψη φωτογραφίας HD")
        XCTAssertEqual(viewModel.snapAccessibilityHint,
                       "Παίρνει μια φωτογραφία υψηλής ανάλυσης και ζητάει από τον βοηθό να τη διαβάσει ή να την περιγράψει.")
    }

    func testResetAccessibilityStrings() {
        let viewModel = makeViewModel()
        XCTAssertEqual(viewModel.resetAccessibilityLabel, "Επαναφορά συνομιλίας") // UD-1
        XCTAssertEqual(viewModel.resetAccessibilityHint,
                       "Διαγράφει τη μεταγραφή και ξεκινά νέα συνομιλία με τον βοηθό.") // UD-1
    }

    func testErrorDismissAndJournalToolsAccessibilityStrings() {
        let viewModel = makeViewModel()
        XCTAssertEqual(viewModel.errorDismissAccessibilityLabel, "Απόρριψη σφάλματος") // UD-1 glossary
        XCTAssertEqual(viewModel.journalToolsAccessibilityLabel, "Εργαλεία βοηθού ημερολογίου") // UD-1 glossary
        XCTAssertEqual(viewModel.journalToolsAccessibilityHint,
                       "Ανοίγει τον βοηθό AI του ημερολογίου με το παιχνίδι παρατήρησης και τον έλεγχο γευμάτων.") // UD-1
    }

    func testReconnectCTAAccessibilityLabel() {
        let viewModel = makeViewModel()
        XCTAssertEqual(viewModel.reconnectCTAAccessibilityLabel, "Επανασύνδεση στη γέφυρα του βοηθού") // UD-1 glossary
    }

    // MARK: Transcript entries (P6-T4 fix: tool-call names join the VoiceOver label)

    func testTranscriptEntryAccessibilityLabelCarriesSpeakerTextAndTools() {
        // UD-1: Greek speaker labels + tools prefix (tool NAMES stay — session data).
        let user = CaptureAssistantTranscriptEntry(isUser: true, text: "τι βλέπω;")
        XCTAssertEqual(user.accessibilityLabel, "Εσύ: τι βλέπω;")

        let assistant = CaptureAssistantTranscriptEntry(isUser: false, text: "Βλέπω μια καρέκλα.")
        XCTAssertEqual(assistant.accessibilityLabel, "Βοηθός: Βλέπω μια καρέκλα.")

        let withTools = CaptureAssistantTranscriptEntry(
            isUser: false, text: "Done.", toolCallNames: ["vault_save", "web_search"])
        XCTAssertEqual(withTools.accessibilityLabel, "Βοηθός: Done. Χρησιμοποιημένα εργαλεία: vault_save, web_search")
    }

    // MARK: Source contracts (accessibility attributes pinned on the owned UI sources)

    private static func repoRoot() -> String {
        // #filePath = <repo>/Tests/R0llingTests/CaptureAssistantA11yTests.swift
        let testFile = #filePath
        let testsDir = (testFile as NSString).deletingLastPathComponent
        let testParent = (testsDir as NSString).deletingLastPathComponent
        return (testParent as NSString).deletingLastPathComponent
    }

    private func readSource(_ relativePath: String) throws -> String {
        let url = URL(fileURLWithPath: Self.repoRoot()).appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }

    private var viewSource: String {
        // swiftlint:disable:next force_try
        try! readSource("Sources/R0lling/UI/Capture/CaptureAssistantView.swift")
    }

    private var panelSource: String {
        // swiftlint:disable:next force_try
        try! readSource("Sources/R0lling/UI/Capture/GlassesTelemetryPanel.swift")
    }

    /// The key interactive controls must expose stable accessibility identifiers so future
    /// XCUITest/device automation can target them (P6-T4 contract: "accessibilityIdentifier
    /// where testable"). Mode pills carry the mode id for per-mode targeting.
    func testKeyControlsExposeAccessibilityIdentifiers() {
        let view = viewSource
        for identifier in [
            "capture.assistant.journalTools",
            "capture.assistant.reconnect",
            "capture.assistant.errorDismiss",
            "capture.assistant.reset",
            "capture.assistant.mic",
            "capture.assistant.snap",
            "capture.assistant.mode.\\(mode.id)",
        ] {
            XCTAssertTrue(
                view.contains(".accessibilityIdentifier(\"\(identifier)\")"),
                "Missing accessibility identifier \(identifier) on the assistant controls")
        }
    }

    /// The window of source immediately after a matched range (for "icon followed by
    /// accessibilityHidden nearby" contracts).
    private func window(after range: Range<String.Index>, in source: String, length: Int = 240) -> Substring {
        let end = source.index(range.upperBound, offsetBy: length, limitedBy: source.endIndex) ?? source.endIndex
        return source[range.upperBound..<end]
    }

    /// Decorative standalone SF Symbols must be hidden from VoiceOver — otherwise the
    /// renderer may announce raw symbol names (WCAG 1.1.1 non-text content hygiene).
    /// Icons inside `.accessibilityElement(children: .combine)` containers or inside
    /// explicitly-labelled Buttons are already covered and need no change.
    func testDecorativeIconsAreHiddenFromAccessibility() {
        let view = viewSource
        // Each decorative icon literal must be followed by accessibilityHidden(true) nearby.
        for iconName in ["wifi.exclamationmark", "eyeglasses", "camera.fill", "exclamationmark.triangle.fill"] {
            guard let iconRange = view.range(of: "Image(systemName: \"\(iconName)\")") else {
                XCTFail("Decorative icon Image(systemName: \"\(iconName)\") not found in the view")
                continue
            }
            XCTAssertTrue(
                window(after: iconRange, in: view).contains(".accessibilityHidden(true)"),
                "Decorative icon \"\(iconName)\" must carry .accessibilityHidden(true)")
        }

        // The telemetry panel's simulation-mode banner icon is decorative too.
        guard let simIconRange = panelSource.range(of: "Image(systemName: \"eyeglasses\")") else {
            return XCTFail("Simulation banner icon not found in GlassesTelemetryPanel.swift")
        }
        XCTAssertTrue(
            window(after: simIconRange, in: panelSource).contains(".accessibilityHidden(true)"),
            "Simulation banner icon must carry .accessibilityHidden(true)")
    }

    /// Dynamic Type: the mic status caption ("LIVE"/"Muted"/…) is TEXT and must scale —
    /// a hardcoded `.font(.system(size: 10…))` never grows (WCAG 1.4.4). It must use a
    /// semantic text style (rounded design preserved for the caption's identity).
    func testMicCaptionUsesScalableSemanticFont() {
        let view = viewSource
        XCTAssertFalse(
            view.contains(".font(.system(size: 10"),
            "Mic caption must not use a fixed 10pt font (Dynamic Type XXXL requirement)")
        XCTAssertTrue(
            view.contains(".system(.caption2, design: .rounded"),
            "Mic caption must use a semantic (scalable) text style")
    }

    /// The iOS live-preview surface is non-text content: it must expose a text alternative
    /// instead of being silent for VoiceOver (WCAG 1.1.1).
    func testPreviewSurfaceExposesAccessibilityLabel() {
        let view = viewSource
        XCTAssertTrue(view.contains("isAccessibilityElement = true"),
                      "Preview surface image must be an accessibility element")
        // UD-1: the honest text alternative is Greek (same WCAG 1.1.1 contract).
        XCTAssertTrue(view.contains("Ζωντανή προεπισκόπηση από την κάμερα των γυαλιών"),
                      "Preview surface must carry an honest text alternative")
    }

    /// Transcript bubbles: the combined label comes from the view-model entry (tool-call
    /// names included — P6-T4 fix), and bubble TEXT uses contrast-accessible tokens. The
    /// per-mode accent purple may remain ONLY on the decorative wrench icon; small text on
    /// bubbles must not use accentPurple/textMuted (measured < 4.5:1 on bubble surfaces).
    func testTranscriptBubbleUsesAccessibleTokensAndEntryLabel() {
        let view = viewSource
        XCTAssertTrue(view.contains("entry.accessibilityLabel"),
                      "Bubble label must come from the view-model entry (tool names included)")
        XCTAssertFalse(
            view.contains("\"\\(isUser ? \"You\" : \"Assistant\"): \\(entry.text)\""),
            "The inline bubble label (which drops tool names) must be replaced")

        // Bubble body = the CaptureAssistantMessageBubble struct.
        guard let bubbleStart = view.range(of: "private struct CaptureAssistantMessageBubble"),
              let bubbleEnd = view.range(of: "// MARK: - Live preview surface", range: bubbleStart.lowerBound..<view.endIndex)
        else {
            return XCTFail("CaptureAssistantMessageBubble struct not found")
        }
        let bubble = view[bubbleStart.lowerBound..<bubbleEnd.lowerBound]
        XCTAssertEqual(
            bubble.components(separatedBy: "R0llingTheme.accentPurple").count - 1, 1,
            "The accent-purple token may remain only on the decorative wrench icon inside bubbles")
        XCTAssertTrue(
            bubble.contains(".foregroundStyle(isUser ? R0llingTheme.textPrimary : R0llingTheme.textSecondary)"),
            "Sender labels must use accessible text tokens (YOU was 1.8:1 in accentPurple)")
        XCTAssertFalse(bubble.contains("R0llingTheme.textMuted"),
                       "The +N overflow text must not use textMuted (< 4.5:1 on bubble surfaces)")
    }

    /// Contrast fixes pinned at the source level (ratios themselves are measured in G4):
    /// the thermal pill uses dark text on its orange fill, and small "live/armed" red text
    /// uses the accessible red token instead of pure Color.red (~3.4:1 on dark surfaces).
    func testContrastFixesPinned() {
        let view = viewSource
        guard let thermalStart = view.range(of: "private func thermalPill"),
              let thermalEnd = view.range(of: "// MARK: - Telemetry embed", range: thermalStart.lowerBound..<view.endIndex)
        else {
            return XCTFail("thermalPill not found")
        }
        let thermal = view[thermalStart.lowerBound..<thermalEnd.lowerBound]
        XCTAssertTrue(
            thermal.contains(".foregroundStyle(R0llingTheme.bgPrimary)"),
            "Thermal pill text must be dark on the orange fill (white measured ~2.6:1)")

        // P6-T4 pixel-verified finding: platform Color.red@0.85 measured #DD3D40 on-screen
        // → white banner text 4.36:1 (< 4.5). The fill must be the deterministic token.
        guard let errorStart = view.range(of: "private func errorBanner"),
              let errorEnd = view.range(of: "// MARK: - Bottom controls", range: errorStart.lowerBound..<view.endIndex)
        else {
            return XCTFail("errorBanner not found")
        }
        let errorBlock = view[errorStart.lowerBound..<errorEnd.lowerBound]
        XCTAssertTrue(
            errorBlock.contains("captureErrorBannerFill"),
            "Error banner must use the deterministic accessible red fill")

        guard let micLabelStart = view.range(of: "private var micLabel"),
              let micLabelEnd = view.range(of: "private var micGradient", range: micLabelStart.lowerBound..<view.endIndex)
        else {
            return XCTFail("micLabel not found")
        }
        let micLabel = view[micLabelStart.lowerBound..<micLabelEnd.lowerBound]
        XCTAssertTrue(
            micLabel.contains("captureAccessibleRed"),
            "Mic caption live/armed text must use the accessible red token")

        // The shared severity color (telemetry critical values + permission card icon)
        // must use the same accessible red instead of pure Color.red (~4.1:1 on bgPrimary).
        XCTAssertTrue(
            panelSource.contains("captureAccessibleRed"),
            "Critical telemetry severity color must use the accessible red token")
    }

    /// Reduced motion: every custom animation in the owned path must be guarded by the
    /// environment flag (P6-T1 shipped these guards; P6-T4 pins them as regression contracts).
    func testReducedMotionGuardsPinned() {
        let view = viewSource
        XCTAssertTrue(view.contains("@Environment(\\.accessibilityReduceMotion)"),
                      "The view must read the reduce-motion environment")
        XCTAssertTrue(view.contains("guard !reduceMotion"),
                      "The mic pulse animation must not start under reduce motion")
        XCTAssertTrue(view.contains("if reduceMotion {"),
                      "Transcript auto-scroll must skip animation under reduce motion")
    }

    /// Focus/reading order: SwiftUI VoiceOver follows declaration/layout order, so the body
    /// must declare the contract elements top-to-bottom (status → modes → preview →
    /// transcript → bottom controls). Pins the P6-T3 5-tab layout's in-destination order.
    func testBodyDeclaresTopToBottomReadingOrder() {
        let view = viewSource
        guard let bodyStart = view.range(of: "public var body: some View"),
              let bodyEnd = view.range(of: "// MARK: - Status bar", range: bodyStart.lowerBound..<view.endIndex)
        else {
            return XCTFail("body not found")
        }
        let body = view[bodyStart.lowerBound..<bodyEnd.lowerBound]
        let order = ["statusBar", "modePicker", "previewArea", "transcriptArea", "bottomControls"]
        var lastIndex = body.startIndex
        for element in order {
            guard let range = body.range(of: "\n                \(element)") ?? body.range(of: element) else {
                return XCTFail("body must render \(element)")
            }
            XCTAssertGreaterThan(range.lowerBound, lastIndex,
                                 "Reading order violation: \(element) must follow the previous element")
            lastIndex = range.lowerBound
        }
    }
}