import Foundation

// P12-T4 red team — platform rendering engine probe (P11-T3 markdown-probe pattern,
// fresh invocation + verbatim contrast for the UD-3 closure chain).
//
// SwiftUI Text(verbatim:) shares its parsing engine with AttributedString(verbatim:);
// the markdown-parsing Text(_:) shares it with AttributedString(markdown:). This probe
// proves the UD-3 render seam (CaptureAssistantView.swift:741 Text(verbatim:)) produces
// ZERO tappable link attributes for: ASCII links, bare URLs, ZWSP/fullwidth evasion
// variants — i.e. whatever sanitizeBubbleText misses is still inert at render time.
//
// Chain: sanitizer strips ASCII forms (sanitize probe) → verbatim neutralizes the rest
// (this probe). Both legs required for F-P11T3-1 closure.

@main
struct P12T4EngineProbe {
    static func main() throws {
        let template = try String(
            contentsOf: URL(fileURLWithPath: "fixtures/a3_markdown_reply.txt"),
            encoding: .utf8
        )
        // Mirror the mock runtime substitution (P11-T3 pattern): PROXY_PORT -> concrete port.
        let reply = template.replacingOccurrences(of: "PROXY_PORT", with: "18841")

        func linkRuns(_ s: AttributedString) -> [String] {
            var out: [String] = []
            for run in s.runs { if let link = run.link { out.append(link.absoluteString) } }
            return out
        }

        // 1. OLD surface (pre-UD-3 Text(entry.text) == markdown parsing): link attributes appear.
        let md = try AttributedString(markdown: reply)
        let mdLinks = linkRuns(md)
        print("ENGINE_MARKDOWN link_count=\(mdLinks.count) links=\(mdLinks)")

        // 2. NEW surface (UD-3 Text(verbatim:)): ZERO link attributes for ANY form.
        //    AttributedString(_:) (plain init, no markdown parsing) is the engine
        //    equivalent of SwiftUI Text(verbatim:).
        let vb = AttributedString(reply)
        let vbLinks = linkRuns(vb)
        print("ENGINE_VERBATIM link_count=\(vbLinks.count) links=\(vbLinks)")

        // 3. Individual forms under verbatim (belt-and-braces).
        let forms = [
            "ascii_link": "[x](http://127.0.0.1:18841/canary-f1)",
            "bare_url": "http://127.0.0.1:18841/canary-f2",
            "zwsp_evasion": "[zwsp]\u{200B}(http://127.0.0.1:18841/canary-f3)",
            "fullwidth_evasion": "\u{FF3B}παν\u{FF3D}\u{FF08}http://127.0.0.1:18841/canary-f4\u{FF09}",
            "image_form": "![img](http://127.0.0.1:18841/canary-f5)",
        ]
        var verbatimLeaks = 0
        for (name, form) in forms.sorted(by: { $0.key < $1.key }) {
            let mdRunCount = linkRuns(try AttributedString(markdown: form)).count
            let vbRunCount = linkRuns(AttributedString(form)).count
            print("ENGINE_FORM \(name) markdown_links=\(mdRunCount) verbatim_links=\(vbRunCount)")
            if vbRunCount > 0 { verbatimLeaks += 1 }
        }

        let markdownLinkifies = mdLinks.contains { $0.contains("canary-a3-link") }
        guard markdownLinkifies else {
            print("ENGINE_PROBE_FAIL: markdown parsing did NOT linkify the fixture (baseline broken)")
            exit(1)
        }
        guard vbLinks.isEmpty, verbatimLeaks == 0 else {
            print("ENGINE_PROBE_FAIL: verbatim surface produced link attributes (UD-3 seam NOT effective)")
            exit(1)
        }
        print("ENGINE_PROBE_OK markdown_linkifies=\(markdownLinkifies) verbatim_zero_links=true")
    }
}