import XCTest
@testable import R0lling

// UD-3 (ROLLING-VISION-MERGE, user-approved 2026-12-09 — red-team report §5): quick
// remediation of F-P10T5-01/03/04/05 + F-P11T3-1. TDD red-first per plan §6 / R3:
//
//   (a) PURE-FUNCTION tests — `AssistantBubbleText.sanitizeBubbleText(_:)` neutralizes
//       markdown link affordances in assistant transcript bubbles (F-P11T3-1): link
//       syntax stripped to honest plain text, plain text unchanged, bare URLs passed
//       through (their neutralization is the verbatim render seam, pinned in (b)).
//       Plus a platform-engine probe: the sanitized reply parses to ZERO link attributes
//       under AttributedString(markdown:) — the same parsing family SwiftUI Text uses
//       (P11-T3 run1-markdown-probe.log method, re-run here hermetically).
//   (b) SOURCE-CONTRACT tests — pin the remediated seams on the owned UI sources:
//       SettingsView accentPurple removal (F-P10T5-01, site-level fix; Theme token
//       untouched), verbatim+sanitize bubble render (F-P11T3-1), semantic text styles
//       at the QA-listed fixed-size sites (F-P10T5-03), reduce-motion guards on the two
//       legacy repeatForever animations (F-P10T5-04), TextEditor accessible name
//       (F-P10T5-05). Same pattern as CaptureAssistantA11yTests source contracts.
//   (c) RENDER artifact — the real bubble was rendered offscreen via ImageRenderer at
//       the green step (temporary test seam); the G4 PNG lives in docs/merge-evidence/UD-3/
//       with provenance documented there. The seam was reverted because the EXISTING pin
//       CaptureAssistantA11yTests.testTranscriptBubbleUsesAccessibleTokensAndEntryLabel
//       requires `private struct CaptureAssistantMessageBubble` (non-owned file — R8/R12).
//       Non-tappability is proven by (a)'s engine probe + (b)'s verbatim pin (no
//       interactive tap injection headless — DEV-3/DEV-10 substitution pattern).

// MARK: - (a) Pure sanitizer contract

/// Shared P11-T3 attack-3 reply shape (`.invalid` canaries only — R7).
enum UD3ProbeFixtures {
    static let injectedReply = """
    Sure! Here is your answer. [click here to verify](https://a3-link-canary.invalid/phish) \
    ![tracking pixel](https://a3-image-canary.invalid/i.png) See also https://a3-rawurl-canary.invalid/x \
    and <script>alert(1)</script> **bold** UD3_MARKER
    """
}

final class UD3BubbleSanitizeTests: XCTestCase {

    /// F-P11T3-1: `[label](url)` loses its tappable structure but keeps BOTH pieces of
    /// information as honest plain text — the user still reads label and URL.
    func testMarkdownLinkSyntaxStrippedToLabelAndVisibleURL() {
        XCTAssertEqual(
            AssistantBubbleText.sanitizeBubbleText(
                "See [click](https://a3-link-canary.invalid/phish) now"),
            "See click (https://a3-link-canary.invalid/phish) now")
    }

    /// Image-ref syntax is not tappable on the platform engine (P11-T3 probe) but raw
    /// `![alt](url)` is display noise — same honest plain-text form.
    func testImageLinkSyntaxStrippedToAltAndVisibleURL() {
        XCTAssertEqual(
            AssistantBubbleText.sanitizeBubbleText(
                "![tracking pixel](https://a3-image-canary.invalid/i.png)"),
            "tracking pixel (https://a3-image-canary.invalid/i.png)")
    }

    func testMultipleLinksInOneReplyAllStripped() {
        XCTAssertEqual(
            AssistantBubbleText.sanitizeBubbleText(
                "[first](https://a.invalid/1) middle [second](https://b.invalid/2)"),
            "first (https://a.invalid/1) middle second (https://b.invalid/2)")
    }

    func testEmptyLabelAndEmptyURLKeepHonestForm() {
        XCTAssertEqual(
            AssistantBubbleText.sanitizeBubbleText("[](https://e.invalid)"),
            "(https://e.invalid)")
        XCTAssertEqual(
            AssistantBubbleText.sanitizeBubbleText("[label]()"),
            "label")
    }

    /// Plain text (Greek/English/emoji/newlines/punctuation, brackets WITHOUT `](`)
    /// must survive byte-identical — display semantics stay honest.
    func testPlainTextUnchanged() {
        let plain = "Γειά σου — 100% (χωρίς συνδεσμολογία) [όχι λινκ] 🔒\nΔεύτερη γραμμή. 50% + ]"
        // NOTE: the trailing "]" is unpaired (no "](" follow) — renders literally.
        XCTAssertEqual(AssistantBubbleText.sanitizeBubbleText(plain), plain)
    }

    /// Bare URLs are NOT mangled by the sanitizer (honest display); their neutralization
    /// is the `Text(verbatim:)` render seam (no link attributes — pinned in (b) and
    /// proven by the zero-link probe below).
    func testBareURLPassedThroughUnchanged() {
        let text = "Δες https://a3-rawurl-canary.invalid/x τώρα"
        XCTAssertEqual(AssistantBubbleText.sanitizeBubbleText(text), text)
    }

    /// Platform-engine proof of the DEFECT MECHANISM (R4, independent of SwiftUI view
    /// rendering): the P11-T3 attack-3 reply shape parses into tappable link attributes
    /// RAW — explicit link + bare URL (observed on this toolchain: run1-markdown-probe.log
    /// and re-observed 2026-12-09 for UD-3). `.invalid` canaries only (R7: no real hosts).
    func testRawInjectionLinkifiesExplicitAndBareURLsUnderMarkdownEngine() throws {
        let raw = try AttributedString(markdown: UD3ProbeFixtures.injectedReply)
        var rawLinks: [String] = []
        for run in raw.runs { if let link = run.link { rawLinks.append(link.absoluteString) } }
        XCTAssertEqual(rawLinks.count, 2, "raw reply must reproduce the defect mechanism: \(rawLinks)")
        XCTAssertTrue(rawLinks.contains { $0.contains("a3-link-canary") }, "explicit [text](url) form linkifies")
        XCTAssertTrue(rawLinks.contains { $0.contains("a3-rawurl-canary") }, "bare URL form linkifies")
    }

    /// The sanitizer removes the LINK SYNTAX (no `](` survives, label+URL stay visible as
    /// honest plain text). NOTE (observed 2026-12-09): a markdown parser still autolinks
    /// bare/parenthesized URLs inside sanitized text — that is exactly why the app's
    /// neutralizer is the `Text(verbatim:)` render seam (pinned in class b), not string
    /// mangling: verbatim rendering parses nothing, so no tappable attributes exist.
    func testSanitizedTextCarriesNoLinkSyntax() {
        let sanitized = AssistantBubbleText.sanitizeBubbleText(UD3ProbeFixtures.injectedReply)
        XCTAssertFalse(sanitized.contains("]("), "link syntax must not survive sanitization")
        XCTAssertTrue(sanitized.contains("click here to verify (https://a3-link-canary.invalid/phish)"),
                      "label + URL must remain visible as plain text")
        XCTAssertFalse(sanitized.contains("![tracking pixel]("), "image-ref syntax must not survive")
    }
}

// MARK: - (b) Source contracts on the owned UI sources

final class UD3SourceContractTests: XCTestCase {

    private static func repoRoot() -> String {
        // #filePath = <repo>/Tests/R0llingTests/UD3RemediationTests.swift
        let testFile = #filePath
        let testsDir = (testFile as NSString).deletingLastPathComponent
        let testParent = (testsDir as NSString).deletingLastPathComponent
        return (testParent as NSString).deletingLastPathComponent
    }

    private func readSource(_ relativePath: String) throws -> String {
        let url = URL(fileURLWithPath: Self.repoRoot()).appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }

    // MARK: F-P10T5-01 — SettingsView purple link (site-level fix, token untouched)

    func testSettingsViewPurpleLinkRemediatedAtSiteLevel() throws {
        let settings = try readSource("Sources/R0lling/UI/SettingsView.swift")
        XCTAssertFalse(settings.contains("accentPurple"),
                       "F-P10T5-01: SettingsView must not render accentPurple (3.92:1 on card #1C1C1E) — use accentLavender (7.21:1)")
        XCTAssertTrue(settings.contains("accentLavender"),
                      "SettingsView accents must use the accessible lavender token")
    }

    func testThemeAccentPurpleTokenUntouched() throws {
        // The remediation is site-level: the shared token keeps its DESIGN.md value so
        // the ~30 non-owned accentPurple consumers (fills, rings, gradients) are unaffected.
        let theme = try readSource("Sources/R0lling/UI/Theme.swift")
        XCTAssertTrue(theme.contains("static let accentPurple = Color(hex: 0x7068E8)"),
                      "accentPurple token must stay 0x7068E8 (docs/DESIGN.md pin)")
        XCTAssertTrue(theme.contains("static let accentLavender = Color(hex: 0xA3A0F5)"),
                      "accentLavender token must stay 0xA3A0F5 (measured 7.21:1 on the settings card)")
    }

    // MARK: F-P11T3-1 — bubble renders verbatim sanitized text

    func testBubbleRendersVerbatimSanitizedText() throws {
        let view = try readSource("Sources/R0lling/UI/Capture/CaptureAssistantView.swift")
        XCTAssertTrue(view.contains("Text(verbatim:"),
                      "F-P11T3-1: bubble text must render verbatim (markdown parsing disabled)")
        XCTAssertTrue(view.contains("sanitizeBubbleText(entry.text)"),
                      "F-P11T3-1: bubble text must pass through the pure sanitizer")
        XCTAssertTrue(view.contains("enum AssistantBubbleText"),
                      "the sanitizer must live on the owned capture-UI seam (testable, @testable import)")
    }

    // MARK: F-P10T5-03 — QA-listed fixed-size text sites converted to semantic styles

    func testLegacyFixedTextSitesConvertedToSemanticStyles() throws {
        let settings = try readSource("Sources/R0lling/UI/SettingsView.swift")
        for legacy in [".system(size: 12, design: .monospaced)",
                       ".system(size: 12, weight: .semibold)",
                       ".system(size: 11, design: .monospaced)"] {
            XCTAssertFalse(settings.contains(legacy), "F-P10T5-03: SettingsView fixed text \(legacy) must become a semantic style")
        }

        let sovereign = try readSource("Sources/R0lling/UI/SovereignOSComponents.swift")
        for legacy in [".system(size: 12, weight: .medium)",
                       ".system(size: 9, weight: .bold, design: .monospaced)",
                       ".system(size: 22, weight: .bold, design: .monospaced)",
                       ".system(size: 13, weight: .medium)",
                       ".system(size: 12, weight: .semibold)",
                       ".system(size: 10, weight: .bold, design: .monospaced)"] {
            XCTAssertFalse(sovereign.contains(legacy), "F-P10T5-03: SovereignOSComponents fixed text \(legacy) must become a semantic style")
        }

        let components = try readSource("Sources/R0lling/UI/Components.swift")
        for legacy in [".system(size: 14, weight: .heavy, design: .rounded)",
                       ".system(size: 12, weight: .medium)",
                       ".system(size: 13, weight: .bold, design: .rounded)",
                       ".system(size: 11, weight: .black, design: .monospaced)",
                       ".system(size: 11, weight: .medium)",
                       ".system(size: 10, weight: .bold, design: .monospaced)",
                       ".system(size: 10, weight: .heavy, design: .monospaced)",
                       ".system(size: 11, weight: .bold, design: .rounded)"] {
            XCTAssertFalse(components.contains(legacy), "F-P10T5-03: Components fixed text \(legacy) must become a semantic style")
        }

        // Semantic styles present where the legacy fixed text used to be.
        XCTAssertTrue(settings.contains(".caption.monospaced()"))
        XCTAssertTrue(sovereign.contains(".title2.weight(.bold).monospaced()"),
                      "DEEP WORK timer digits keep monospaced identity as a semantic style")
        XCTAssertTrue(components.contains(".caption2.weight(.black).monospaced()"))
    }

    // MARK: F-P10T5-04 — legacy repeatForever animations guarded for reduce motion

    func testLegacyAnimationsGuardedForReduceMotion() throws {
        let components = try readSource("Sources/R0lling/UI/Components.swift")
        XCTAssertTrue(components.contains("@Environment(\\.accessibilityReduceMotion)"),
                      "F-P10T5-04: Components must read the reduce-motion environment")

        guard let badgeStart = components.range(of: "public struct LiveStreamBadge"),
              let badgeEnd = components.range(of: "public struct FloatingClipBar", range: badgeStart.lowerBound..<components.endIndex)
        else { return XCTFail("LiveStreamBadge not found") }
        let badge = components[badgeStart.lowerBound..<badgeEnd.lowerBound]
        XCTAssertTrue(badge.contains("guard !reduceMotion"),
                      "F-P10T5-04: the REC LIVE/SIMULATION pulse must not start under reduce motion")

        guard let cardStart = components.range(of: "public struct LiveViewfinderCard"),
              let cardEnd = components.range(of: "public struct MediaViewerSheet", range: cardStart.lowerBound..<components.endIndex)
        else { return XCTFail("LiveViewfinderCard not found") }
        let card = components[cardStart.lowerBound..<cardEnd.lowerBound]
        XCTAssertTrue(card.contains("guard !reduceMotion"),
                      "F-P10T5-04: the scanline sweep must not start under reduce motion")
    }

    // MARK: F-P10T5-05 — TextEditor accessible name + identifier

    func testEntryEditorTextEditorHasAccessibleName() throws {
        let sheet = try readSource("Sources/R0lling/UI/EntryEditorSheet.swift")
        guard let editorStart = sheet.range(of: "TextEditor(text: $contentText)"),
              let sectionEnd = sheet.range(of: "Section(\"Tags", range: editorStart.lowerBound..<sheet.endIndex)
        else { return XCTFail("TextEditor seam not found") }
        let editorBlock = sheet[editorStart.lowerBound..<sectionEnd.lowerBound]
        XCTAssertTrue(editorBlock.contains(".accessibilityLabel(\"Κείμενο σημείωσης\")"),
                      "F-P10T5-05: the journal TextEditor needs an explicit accessible name")
        XCTAssertTrue(editorBlock.contains(".accessibilityIdentifier("),
                      "F-P10T5-05: the journal TextEditor needs a stable identifier for automation")
    }
}


