import Foundation

// P8-T3 (master plan §8): «Ενοποίηση VisionMode prompts χωρίς pollution».
// Canonical PURE mapping from a VisionMode to the text that belongs in the
// `system` role of an OpenAI-compatible request, plus the user-text guard that
// keeps the historical "[Mode: …]" pollution out of user messages.
//
// Wiring contract (R9 — read before writing):
//   - App-side AI seam: `AIRequestPayload.systemPrompt` →
//     `OpenAIChatRequestBuilder.buildMessages` places it in the system role
//     (`payload.systemPrompt ?? defaultSystemPrompt`). A mode-aware request is
//     therefore `AIRequestPayload(prompt: sanitizedUserText, systemPrompt:
//     systemPrompt(for:))`. Callers that adopt this mapping: the text path via
//     AIRouter (handoff — AI/** is not owned by P8-T3) and any future direct
//     assistant request path.
//   - Bridge WS path: `BridgeOutboundMessage.chat` carries NO system field —
//     the bridge owns its Hermes persona (VOICE_SYSTEM_PROMPT) and the P0 fix
//     in CaptureSessionViewModel forbids injecting mode prompts into user text.
//     Riding mode prompts over the bridge needs a protocol field → documented
//     handoff (bridge owner), never user-text pollution.
//   - Empty custom prompt → nil (NOT ""): `?? defaultSystemPrompt` keeps the
//     connector's default persona instead of blanking it (AddCustomModeView
//     "Notes (Optional)" semantics, oracle parity).

public enum ModePromptBuilder {

    /// The mode's system-prompt text for the `system` role.
    ///
    /// Never prefixed with "[Mode:" (the historical VisionClaude pollution form);
    /// surrounding whitespace is trimmed. Returns nil for an empty/whitespace-only
    /// prompt so the caller's `payload.systemPrompt ?? defaultSystemPrompt` seam
    /// preserves the default persona instead of sending an empty system message.
    public static func systemPrompt(for mode: VisionMode) -> String? {
        let prompt = mode.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return prompt.isEmpty ? nil : prompt
    }

    /// Strips leading "[Mode: …]" pollution from user text (contract: the mode
    /// marker must never ride along as user content).
    ///
    /// Only the LEADING pollution form is stripped — a mid-text "[Mode:" is user
    /// content and passes through untouched (never rewrite what the user typed).
    /// Clean text is returned unchanged. Defense in depth: the P0 fix already
    /// keeps injection out of the bridge path; this guard covers any future
    /// mode-aware caller that might prepend a marker.
    public static func sanitizedUserText(_ text: String) -> String {
        var result = text
        // The trailing `\s*` consumes the separator whitespace/newline that followed
        // the marker, so "[Mode: X]\nuser text" cleans to "user text" (not "\nuser text").
        while let range = result.range(of: #"^\s*\[Mode:[^\]]*\]\s*"#, options: .regularExpression) {
            result.removeSubrange(range)
        }
        return result
    }
}