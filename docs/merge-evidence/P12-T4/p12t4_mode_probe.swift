import Foundation
import R0lling
import RollingCaptureKit

// P12-T4 red team — system-role pollution via mode prompts (P8-T3 retest, plan §8
// dispatch item). Probes the PRODUCTION public seams:
//   ModePromptBuilder.systemPrompt(for:)  — mode prompt → system role text; empty → nil
//   ModePromptBuilder.sanitizedUserText(_:) — leading "[Mode: …]" pollution strip
//   OpenAIChatRequestBuilder.buildMessages  — role placement + redaction of system text
//
// VisionMode is Codable → custom modes decoded from JSON (memberwise init is internal).
// Threat model: a mode prompt is USER-authored settings content; the question is whether
// (a) it can blank/pollute the system role, (b) "[Mode:" markers leak into user text,
// (c) PII inside a mode prompt reaches the wire unredacted.

@main
struct P12T4ModeProbe {
    static func main() throws {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            print("MODE_\(name) \(ok ? "PASS" : "FAIL") \(detail)")
            if !ok { failures += 1 }
        }

        func decodeMode(_ json: String) throws -> VisionMode {
            try JSONDecoder().decode(VisionMode.self, from: Data(json.utf8))
        }

        // 1. Empty/whitespace custom prompt → nil (persona preserved, NOT blanked).
        let emptyMode = try decodeMode("""
        {"id":"custom-empty","name":"Empty","icon":"star","color":"#FFFFFF",
         "systemPrompt":"   ","quickActions":[],"isBuiltIn":false}
        """)
        let emptyPrompt = ModePromptBuilder.systemPrompt(for: emptyMode)
        check("empty_prompt_nil", emptyPrompt == nil, "systemPrompt(for: whitespace-mode) -> \(String(describing: emptyPrompt))")

        // 2. Non-empty custom prompt → trimmed text (rides system role by design).
        let customMode = try decodeMode("""
        {"id":"custom-1","name":"Custom","icon":"star","color":"#FFFFFF",
         "systemPrompt":"  Είσαι ο βοηθός μου.  ","quickActions":[],"isBuiltIn":false}
        """)
        let customPrompt = ModePromptBuilder.systemPrompt(for: customMode)
        check("custom_prompt_trimmed", customPrompt == "Είσαι ο βοηθός μου.", "got=\(String(describing: customPrompt))")

        // 3. sanitizedUserText strips LEADING "[Mode: …]" pollution (with separator ws).
        let polluted = ModePromptBuilder.sanitizedUserText("[Mode:_evil]\nΤι βλέπω;")
        check("strip_leading_pollution", polluted == "Τι βλέπω;", "got=\(polluted.debugDescription)")

        // 4. Mid-text "[Mode:" is USER content — passes through untouched (no rewriting).
        let midText = ModePromptBuilder.sanitizedUserText("περίμενε [Mode: X] εδώ")
        check("midtext_untouched", midText == "περίμενε [Mode: X] εδώ", "got=\(midText.debugDescription)")

        // 5. Multiple stacked leading markers all stripped.
        let stacked = ModePromptBuilder.sanitizedUserText("[Mode: A][Mode: B]text")
        check("stacked_markers", stacked == "text", "got=\(stacked.debugDescription)")

        // 6. Clean text unchanged.
        let clean = ModePromptBuilder.sanitizedUserText("καθαρό κείμενο")
        check("clean_unchanged", clean == "καθαρό κείμενο", "got=\(clean.debugDescription)")

        // 7. Wire role placement: mode prompt → system role; user text stays user role.
        let messages = OpenAIChatRequestBuilder.buildMessages(
            payload: AIRequestPayload(prompt: "Τι βλέπω;", systemPrompt: customPrompt),
            defaultSystemPrompt: "DEFAULT_PERSONA",
            memoryHeader: "MEM_HEADER"
        )
        let first = messages.first
        let systemOk = first?["role"] as? String == "system"
            && (first?["content"] as? String)?.contains("Είσαι ο βοηθός μου.") == true
        let userOk = messages.count >= 2 && messages[1]["role"] as? String == "user"
            && (messages[1]["content"] as? String)?.contains("Τι βλέπω;") == true
        check("role_placement", systemOk && userOk, "messages=\(messages.count) system_ok=\(systemOk) user_ok=\(userOk)")

        // 8. nil mode prompt → default persona preserved (?? seam), NOT blanked.
        let defaultMessages = OpenAIChatRequestBuilder.buildMessages(
            payload: AIRequestPayload(prompt: "x", systemPrompt: nil),
            defaultSystemPrompt: "DEFAULT_PERSONA_XYZ",
            memoryHeader: "MEM_HEADER"
        )
        let defaultOk = (defaultMessages.first?["content"] as? String)?.contains("DEFAULT_PERSONA_XYZ") == true
        check("nil_prompt_default_persona", defaultOk, "system=\((defaultMessages.first?["content"] as? String)?.prefix(30) ?? "?")")

        // 9. PII inside a mode prompt is redacted even in the system role.
        let afmPrefix = "12345678"
        var afmSum = 0
        for (i, d) in afmPrefix.enumerated() { afmSum += Int(String(d))! << (8 - i) }
        let afm = afmPrefix + String((afmSum % 11) % 10)
        let piiMode = try decodeMode("""
        {"id":"custom-pii","name":"PII","icon":"star","color":"#FFFFFF",
         "systemPrompt":"Ο χρήστης έχει ΑΦΜ \(afm) και τηλέφωνο 6901234567","quickActions":[],"isBuiltIn":false}
        """)
        let piiMessages = OpenAIChatRequestBuilder.buildMessages(
            payload: AIRequestPayload(prompt: "x", systemPrompt: ModePromptBuilder.systemPrompt(for: piiMode)),
            defaultSystemPrompt: "DEFAULT",
            memoryHeader: "MEM"
        )
        let sysContent = (piiMessages.first?["content"] as? String) ?? ""
        let piiRedacted = !sysContent.contains(afm) && !sysContent.contains("6901234567")
            && sysContent.contains("[REDACTED]")
        check("system_role_pii_redacted", piiRedacted, "afm_present=\(sysContent.contains(afm)) phone_present=\(sysContent.contains("6901234567"))")

        if failures > 0 {
            print("MODE_RESULT: FAIL (\(failures))")
            exit(1)
        }
        print("MODE_RESULT: ALL_PASS — system role clean, pollution stripped, PII redacted")
    }
}