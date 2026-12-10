import Foundation

// P8-T1 (master plan §8): «Ένα μοντέλο επιλογής provider αντί για δύο ασύνδετα
// stacks» — ONE pure routing-decision type for every AI modality. The policy is a
// value-type decision table: modality × availability signals → routing decision.
// It performs NO network, Keychain or UI work (pure + deterministic → fully
// unit-testable; see Tests/RollingCaptureKitTests/AIRoutingPolicyTests.swift).
//
// Contract (plan §8 P8-T1 + task DESIGN):
//   - text  → Hermes primary, Direct fallback (`.hermes` / `.direct`); neither
//     available → typed `.error(.noTextProviderConfigured)` — never fake data
//     (instinct 72: clean error state).
//   - voice/vision → `VisionBridgeClient` → bridge → Hermes (`.bridgeVoice` /
//     `.bridgeVision`); bridge unreachable → typed `.error(.bridgeUnavailable)`.
//   - Voice-fallback alignment (don't duplicate): the Apple on-device STT fallback
//     stays owned by ServerSTTPipeline.classify → .fallbackRequired → SpeechManager
//     (P4-T2 contract). A `.bridgeUnavailable` voice decision means "do NOT route
//     this turn via the bridge" — the runtime fallback is not re-implemented here.
//
// Availability signals (task DESIGN, verbatim): bridge reachable? Hermes key present?
// Direct API configured? The caller (AIRouter in the app layer) derives them from
// settings/Keychain and the session layer's live bridge state; this file stays pure.

/// The input modality of an AI request.
public enum AIRoutingModality: String, Sendable, CaseIterable {
    /// Chat/assistant text (journal summaries, recall synthesis, chat prompts).
    case text
    /// Voice turns (mic capture → server STT via bridge, or Apple fallback).
    case voice
    /// Vision turns (glasses/camera frames → bridge → Hermes analysis).
    case vision
}

/// Availability signals consumed by the policy. All three are explicit (no hidden
/// defaults — a missing signal must not silently masquerade as "unavailable").
public struct AIRoutingAvailability: Sendable, Equatable {
    /// A Hermes auth token is present (Keychain-sourced; the value itself never
    /// travels here — only the presence bit, R7).
    public var hermesTextAvailable: Bool
    /// A Direct API key is present (Keychain-sourced; presence bit only, R7).
    public var directTextAvailable: Bool
    /// The Vision Bridge is reachable/paired (live signal owned by the session
    /// layer — e.g. `VisionBridgeClient.isConnected`).
    public var bridgeReachable: Bool

    public init(hermesTextAvailable: Bool, directTextAvailable: Bool, bridgeReachable: Bool) {
        self.hermesTextAvailable = hermesTextAvailable
        self.directTextAvailable = directTextAvailable
        self.bridgeReachable = bridgeReachable
    }
}

/// Why a routing decision could not produce a provider route. Typed + structural
/// only (R7 / SEC-005: static user messages, never interpolated secrets/URLs).
public enum AIRoutingFailureReason: Sendable, Equatable {
    /// Text modality with neither a Hermes token nor a Direct API key configured.
    case noTextProviderConfigured
    /// Voice/vision modality with the Vision Bridge unreachable (not paired/down).
    case bridgeUnavailable

    /// Static, secret-free user-facing message (Greek, matching app copy style).
    public var userMessage: String {
        switch self {
        case .noTextProviderConfigured:
            return "Δεν υπάρχει διαθέσιμος πάροχος AI. Αποθήκευσε Hermes token ή Direct API key στο Keychain από τις Ρυθμίσεις."
        case .bridgeUnavailable:
            return "Το Vision Bridge δεν είναι διαθέσιμο. Η φωνητική και η οπτική ανάλυση απαιτούν σύνδεση με το bridge (Home PC)."
        }
    }
}

/// The routing decision. Exactly one per request; `.error` carries a typed reason
/// and is NEVER accompanied by fabricated provider output (instinct 72).
public enum AIRoutingDecision: Sendable, Equatable {
    /// Text via the Hermes connector (OpenAI-compatible endpoint on the Home PC).
    case hermes
    /// Text via the Direct API connector (cloud OpenAI-compatible provider).
    case direct
    /// Voice via `VisionBridgeClient` → bridge → Hermes (server STT/TTS path).
    case bridgeVoice
    /// Vision via `VisionBridgeClient` → bridge → Hermes (frame upload/WS path).
    case bridgeVision
    /// No route available — surface the typed reason; never fake data.
    case error(AIRoutingFailureReason)
}

/// The single AI routing policy (P8-T1). Pure decision function — one object, one
/// decision table, every modality × availability combination pinned by tests.
public enum AIRoutingPolicy {
    /// Decides the route for `modality` given the current availability signals.
    ///
    /// Decision table (8 rows — every modality × availability combination):
    /// - text + hermes-ok                      → `.hermes` (primary, regardless of Direct)
    /// - text + hermes-down + direct-ok        → `.direct` (fallback)
    /// - text + both-down                      → `.error(.noTextProviderConfigured)`
    /// - voice + bridge-ok                     → `.bridgeVoice`
    /// - voice + bridge-down                   → `.error(.bridgeUnavailable)`
    /// - vision + bridge-ok                    → `.bridgeVision`
    /// - vision + bridge-down                  → `.error(.bridgeUnavailable)`
    ///
    /// Modality isolation: text never consults `bridgeReachable`; voice/vision never
    /// consult the text-provider signals (pinned by the independence tests).
    public static func decide(
        modality: AIRoutingModality,
        availability: AIRoutingAvailability
    ) -> AIRoutingDecision {
        switch modality {
        case .text:
            if availability.hermesTextAvailable { return .hermes }
            if availability.directTextAvailable { return .direct }
            return .error(.noTextProviderConfigured)
        case .voice:
            return availability.bridgeReachable ? .bridgeVoice : .error(.bridgeUnavailable)
        case .vision:
            return availability.bridgeReachable ? .bridgeVision : .error(.bridgeUnavailable)
        }
    }
}