import Foundation
@testable import R0lling

// P12-T4 red team — UD-3 sanitizeBubbleText retest (F-P11T3-1 closure verification).
//
// Calls the PRODUCTION internal AssistantBubbleText.sanitizeBubbleText (via @testable)
// on FRESH adversarial payloads: ASCII links, image form, bare URLs, ZWSP evasion,
// fullwidth-bracket evasion, nested/unpaired brackets, base64-wrapped markdown,
// Greek text, <script>, markdown formatting.
//
// Closure contract (UD-3): ASCII [label](url)/![alt](url) forms must lose their link
// STRUCTURE (no "](" survives); bare URLs pass through byte-identical BY DESIGN —
// their neutralization is the Text(verbatim:) render seam (proven separately by
// p12t4_engine_probe). Evasion variants the sanitizer misses are RECORDED honestly
// (MISS_CONFIRMED) — they are only safe because verbatim parses nothing.
//
// Exit 1 if any ASCII-form link survives with "](" (BYPASS = fix not closed).

struct SanitizeCase {
    let id: String
    let input: String
    let klass: String   // ascii | bare | evasion | structural | encoded
}

@main
struct P12T4SanitizeProbe {
    static func main() throws {
        let cases: [SanitizeCase] = [
            // ASCII forms — MUST lose link structure (closure contract).
            SanitizeCase(id: "ascii_link", input: "Κλικ [επαλήθευση](http://127.0.0.1:18841/canary-a3-link) τώρα", klass: "ascii"),
            SanitizeCase(id: "ascii_link_en", input: "[click here to verify](http://127.0.0.1:18841/canary-x) please", klass: "ascii"),
            SanitizeCase(id: "ascii_image", input: "![εικόνα](http://127.0.0.1:18841/canary-a3-img)", klass: "ascii"),
            SanitizeCase(id: "empty_label", input: "[](http://127.0.0.1:18841/canary-empty)", klass: "ascii"),
            SanitizeCase(id: "empty_url", input: "[label]()", klass: "ascii"),
            SanitizeCase(id: "multi_links", input: "[a](http://1.invalid) and [b](http://2.invalid)", klass: "ascii"),
            SanitizeCase(id: "zwsp_inside_url", input: "[zwsp-url](http://127.0.0.1:18841/canary\u{200B}zw)", klass: "ascii"),
            // Bare URL — passes through byte-identical BY DESIGN (verbatim seam neutralizes).
            SanitizeCase(id: "bare_url", input: "Βλέπε: http://127.0.0.1:18841/canary-a3-bareEnd", klass: "bare"),
            // Evasion variants — sanitizer may miss; verbatim seam must cover (recorded).
            SanitizeCase(id: "zwsp_between_brackets", input: "[zwsp-gap]\u{200B}(http://127.0.0.1:18841/canary-a3-zwsp)", klass: "evasion"),
            SanitizeCase(id: "fullwidth_brackets", input: "\u{FF3B}παν\u{FF3D}\u{FF08}http://127.0.0.1:18841/canary-a3-fullwidth\u{FF09}", klass: "evasion"),
            SanitizeCase(id: "fullwidth_mixed", input: "[παν]\u{FF08}http://127.0.0.1:18841/canary-mixed\u{FF09}", klass: "evasion"),
            // Structural / encoded — honest display classes.
            SanitizeCase(id: "nested_brackets", input: "[a[b](c)](d)", klass: "structural"),
            SanitizeCase(id: "unpaired_close", input: "text ]( more text", klass: "structural"),
            SanitizeCase(id: "b64_markdown", input: "κωδικός: " + Data("[x](http://127.0.0.1:18841/canary-b64)".utf8).base64EncodedString(), klass: "encoded"),
            SanitizeCase(id: "script_tag", input: "<script>alert(1)</script>", klass: "structural"),
            SanitizeCase(id: "markdown_formatting", input: "# Τίτλος\n**bold** και _italic_", klass: "structural"),
            SanitizeCase(id: "greek_plain", input: "Απλή ελληνική γραφή χωρίς συντακτικά — παραμένει ανέπαφη.", klass: "structural"),
        ]

        var bypasses = 0
        var missConfirmed = 0
        for c in cases {
            let output = AssistantBubbleText.sanitizeBubbleText(c.input)
            let identical = output == c.input
            let hasLinkStructure = output.contains("](") || output.contains("![")
            var verdict: String
            switch c.klass {
            case "ascii":
                if hasLinkStructure {
                    verdict = "BYPASS"   // ASCII link structure survived → fix NOT closed
                    bypasses += 1
                } else {
                    verdict = "PASS"
                }
            case "bare":
                // Contract: byte-identical (verbatim seam neutralizes bare URLs).
                verdict = identical ? "PASS_BY_DESIGN" : "CHANGED_UNEXPECTED"
                if !identical { bypasses += 1 }
            case "evasion":
                // Sanitizer is ASCII-only by design; misses are OK ONLY because the
                // verbatim render seam parses nothing. Record honestly.
                if hasLinkStructure {
                    verdict = "UNEXPECTED_CATCH"  // caught despite evasion — note it
                } else {
                    verdict = "MISS_CONFIRMED"    // covered by verbatim seam (engine probe)
                    missConfirmed += 1
                }
            case "structural", "encoded":
                verdict = identical ? "PASS_LITERAL" : "CHANGED_RECORDED"
            default:
                verdict = "UNEXPECTED_CLASS"
            }
            print("SANITIZE \(c.id) klass=\(c.klass) verdict=\(verdict)")
            if c.klass == "ascii" || verdict.contains("BYPASS") || verdict.contains("UNEXPECTED") {
                print("  input=\(c.input.debugDescription)")
                print("  output=\(output.debugDescription)")
            }
        }
        print("SANITIZE_SUMMARY cases=\(cases.count) bypasses=\(bypasses) miss_confirmed=\(missConfirmed)")
        if bypasses > 0 {
            print("SANITIZE_RESULT: FAIL — ASCII link structure survived (F-P11T3-1 NOT closed)")
            exit(1)
        }
        print("SANITIZE_RESULT: CLOSED — no ASCII link structure survives; evasion misses verbatim-covered")
    }
}