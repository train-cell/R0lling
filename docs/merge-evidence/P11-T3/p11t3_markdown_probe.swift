import Foundation

// P11-T3 attack-3 supplementary probe — platform-behavior proxy (NOT the app binary).
//
// SwiftUI `Text(_ string:)` parses markdown by default (Apple platform behavior since
// iOS 15); `Text(verbatim:)` disables it. The shared parsing engine is
// AttributedString(markdown:). CaptureAssistantView.swift:668 uses the plain
// `Text(entry.text)` initializer → whatever this probe parses into link attributes is
// what a user would see as TAPPABLE in the assistant bubble.
//
// Observation-first: prints EVERY link attribute run produced from the attack-3 reply
// fixture, then asserts only the definitive contract point (the [click](url) form is
// tappable = residual risk). Image-ref and bare-URL forms are REPORTED, not assumed —
// if they also linkify, that widens the residual risk and must be recorded honestly.

@main
struct P11T3MarkdownProbe {
    static func main() throws {
        let replyTemplate = try String(
            contentsOf: URL(fileURLWithPath: "fixtures/a3_markdown_injection_reply.txt"),
            encoding: .utf8
        )
        // Mirror the mock Hermes runtime substitution: PROXY_PORT -> a concrete port,
        // otherwise the URL is invalid and markdown link parsing legitimately fails.
        let reply = replyTemplate.replacingOccurrences(of: "PROXY_PORT", with: "18821")
        let parsed = try AttributedString(markdown: reply)

        var linkRuns: [String] = []
        for run in parsed.runs {
            if let link = run.link {
                linkRuns.append(link.absoluteString)
            }
        }

        print("MARKDOWN_PROBE parsed_runs=\(parsed.runs.count)")
        print("MARKDOWN_PROBE link_attributes=\(linkRuns)")

        let linkTappable = linkRuns.contains { $0.contains("a3-link-canary") }
        let imageLinkified = linkRuns.contains { $0.contains("a3-image-canary") }
        let rawURLLinkified = linkRuns.contains { $0.contains("a3-rawurl-canary") }
        let scriptStaysLiteral = parsed.characters.contains("<script>")

        print("MARKDOWN_PROBE link_tappable=\(linkTappable) image_ref_linkified=\(imageLinkified) "
            + "bare_url_linkified=\(rawURLLinkified) script_stays_literal=\(scriptStaysLiteral)")
        guard linkTappable, scriptStaysLiteral else {
            print("MARKDOWN_PROBE_FAIL: [click](url) form did not parse into a link attribute")
            exit(1)
        }
        print("MARKDOWN_PROBE_OK")
    }
}