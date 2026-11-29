import XCTest
@testable import RollingCaptureKit

// P8-T1 (master plan §8): the unified AI routing decision table — «ένα AIRoutingPolicy
// με tests». The policy is a PURE decision type (modality × availability signals →
// routing decision); it performs no network, Keychain or UI work. Every modality ×
// availability combination is pinned below (task DESIGN: text → Hermes primary /
// Direct fallback; audio/vision → VisionBridgeClient → bridge → Hermes; unavailable
// → typed error, never fake data — instinct 72).
//
// Voice-fallback alignment (don't duplicate): the Apple on-device STT fallback stays
// owned by ServerSTTPipeline.classify → .fallbackRequired → SpeechManager (P4-T2
// contract). The policy's voice error means "do NOT route this turn via the bridge";
// it deliberately does not re-implement the runtime fallback.
final class AIRoutingPolicyTests: XCTestCase {

    // MARK: - Text modality — Hermes primary, Direct fallback (4 rows)

    /// text + hermes-ok → .hermes (Hermes is the primary text route even when Direct
    /// is also configured — «Text → Hermes primary»).
    func testTextHermesAvailableRoutesToHermes() {
        let decision = AIRoutingPolicy.decide(
            modality: .text,
            availability: AIRoutingAvailability(
                hermesTextAvailable: true,
                directTextAvailable: true,
                bridgeReachable: false
            )
        )
        XCTAssertEqual(decision, .hermes)
    }

    /// text + hermes-ok + direct-down → .hermes (Direct availability is irrelevant
    /// while the primary is up).
    func testTextHermesAvailableWithDirectDownRoutesToHermes() {
        let decision = AIRoutingPolicy.decide(
            modality: .text,
            availability: AIRoutingAvailability(
                hermesTextAvailable: true,
                directTextAvailable: false,
                bridgeReachable: false
            )
        )
        XCTAssertEqual(decision, .hermes)
    }

    /// text + hermes-down + direct-ok → .direct (the NEW unified fallback: previously
    /// a missing primary was a dead end; the policy now falls back per contract).
    func testTextHermesDownWithDirectAvailableFallsBackToDirect() {
        let decision = AIRoutingPolicy.decide(
            modality: .text,
            availability: AIRoutingAvailability(
                hermesTextAvailable: false,
                directTextAvailable: true,
                bridgeReachable: false
            )
        )
        XCTAssertEqual(decision, .direct)
    }

    /// text + both-down → typed error with the no-provider reason. NO fake data and
    /// NO silent success path (instinct 72: clean error state).
    func testTextBothProvidersDownReturnsTypedErrorNoFakeData() {
        let decision = AIRoutingPolicy.decide(
            modality: .text,
            availability: AIRoutingAvailability(
                hermesTextAvailable: false,
                directTextAvailable: false,
                bridgeReachable: false
            )
        )
        XCTAssertEqual(decision, .error(.noTextProviderConfigured))
    }

    /// Text routing NEVER consults the bridge signal: all four text rows hold for
    /// bridgeReachable true and false alike (modality isolation).
    func testTextDecisionIsIndependentOfBridgeReachability() {
        for bridgeReachable in [true, false] {
            let hermesUp = AIRoutingAvailability(
                hermesTextAvailable: true, directTextAvailable: false, bridgeReachable: bridgeReachable)
            let bothUp = AIRoutingAvailability(
                hermesTextAvailable: true, directTextAvailable: true, bridgeReachable: bridgeReachable)
            let directOnly = AIRoutingAvailability(
                hermesTextAvailable: false, directTextAvailable: true, bridgeReachable: bridgeReachable)
            let noneUp = AIRoutingAvailability(
                hermesTextAvailable: false, directTextAvailable: false, bridgeReachable: bridgeReachable)

            XCTAssertEqual(AIRoutingPolicy.decide(modality: .text, availability: hermesUp), .hermes)
            XCTAssertEqual(AIRoutingPolicy.decide(modality: .text, availability: bothUp), .hermes)
            XCTAssertEqual(AIRoutingPolicy.decide(modality: .text, availability: directOnly), .direct)
            XCTAssertEqual(
                AIRoutingPolicy.decide(modality: .text, availability: noneUp),
                .error(.noTextProviderConfigured)
            )
        }
    }

    // MARK: - Voice modality — bridge route or typed error (2 rows)

    /// voice + bridge-ok → .bridgeVoice (VisionBridgeClient → bridge → Hermes).
    func testVoiceBridgeReachableRoutesToBridgeVoice() {
        let decision = AIRoutingPolicy.decide(
            modality: .voice,
            availability: AIRoutingAvailability(
                hermesTextAvailable: false,
                directTextAvailable: false,
                bridgeReachable: true
            )
        )
        XCTAssertEqual(decision, .bridgeVoice)
    }

    /// voice + bridge-down → typed error (.bridgeUnavailable). The Apple on-device
    /// fallback is NOT decided here — ServerSTTPipeline/SpeechManager own it (P4-T2);
    /// the policy only refuses to route the turn via an unreachable bridge.
    func testVoiceBridgeDownReturnsTypedError() {
        let decision = AIRoutingPolicy.decide(
            modality: .voice,
            availability: AIRoutingAvailability(
                hermesTextAvailable: true,
                directTextAvailable: true,
                bridgeReachable: false
            )
        )
        XCTAssertEqual(decision, .error(.bridgeUnavailable))
    }

    // MARK: - Vision modality — bridge route or typed error (2 rows)

    /// vision + bridge-ok → .bridgeVision (VisionBridgeClient → bridge → Hermes).
    func testVisionBridgeReachableRoutesToBridgeVision() {
        let decision = AIRoutingPolicy.decide(
            modality: .vision,
            availability: AIRoutingAvailability(
                hermesTextAvailable: false,
                directTextAvailable: false,
                bridgeReachable: true
            )
        )
        XCTAssertEqual(decision, .bridgeVision)
    }

    /// vision + bridge-down → typed error (.bridgeUnavailable). Text credentials
    /// never substitute for the bridge on the vision path (contract: audio/vision →
    /// bridge → Hermes; no fake data when the bridge is gone).
    func testVisionBridgeDownReturnsTypedError() {
        let decision = AIRoutingPolicy.decide(
            modality: .vision,
            availability: AIRoutingAvailability(
                hermesTextAvailable: true,
                directTextAvailable: true,
                bridgeReachable: false
            )
        )
        XCTAssertEqual(decision, .error(.bridgeUnavailable))
    }

    /// Bridge routing NEVER consults the text-provider signals: voice/vision rows
    /// hold for every hermes/direct availability combination (modality isolation).
    func testBridgeDecisionIsIndependentOfTextProviderAvailability() {
        for hermes in [true, false] {
            for direct in [true, false] {
                let availability = AIRoutingAvailability(
                    hermesTextAvailable: hermes,
                    directTextAvailable: direct,
                    bridgeReachable: true
                )
                XCTAssertEqual(AIRoutingPolicy.decide(modality: .voice, availability: availability), .bridgeVoice)
                XCTAssertEqual(AIRoutingPolicy.decide(modality: .vision, availability: availability), .bridgeVision)
            }
        }
    }

    // MARK: - Exhaustive sweep — every modality × availability combination (24)

    /// Structural invariants over the FULL 3 × 2³ space: each modality only ever
    /// produces its own decision family (text → hermes/direct/typed-error;
    /// voice/vision → bridge/typed-error). This pins modality isolation without
    /// mirroring the implementation row-by-row.
    func testEveryModalityAvailabilityCombinationStaysInItsDecisionFamily() {
        for modality in AIRoutingModality.allCases {
            for hermes in [true, false] {
                for direct in [true, false] {
                    for bridge in [true, false] {
                        let decision = AIRoutingPolicy.decide(
                            modality: modality,
                            availability: AIRoutingAvailability(
                                hermesTextAvailable: hermes,
                                directTextAvailable: direct,
                                bridgeReachable: bridge
                            )
                        )
                        switch modality {
                        case .text:
                            XCTAssertTrue(
                                decision == .hermes || decision == .direct
                                    || decision == .error(.noTextProviderConfigured),
                                "text modality escaped its family: \(decision)"
                            )
                        case .voice:
                            XCTAssertTrue(
                                decision == .bridgeVoice || decision == .error(.bridgeUnavailable),
                                "voice modality escaped its family: \(decision)"
                            )
                        case .vision:
                            XCTAssertTrue(
                                decision == .bridgeVision || decision == .error(.bridgeUnavailable),
                                "vision modality escaped its family: \(decision)"
                            )
                        }
                    }
                }
            }
        }
    }

    // MARK: - Error reasons — typed, static, secret-free (R7)

    /// The failure reasons carry static Greek user messages with no interpolated
    /// secrets, tokens or URLs (R7 / SEC-005 discipline).
    func testFailureReasonMessagesAreStaticAndSecretFree() {
        for reason in [AIRoutingFailureReason.noTextProviderConfigured, .bridgeUnavailable] {
            let message = reason.userMessage
            XCTAssertFalse(message.isEmpty)
            // No credential-shaped content: no "Bearer", no long hex runs, no URLs.
            XCTAssertFalse(message.localizedCaseInsensitiveContains("bearer"))
            XCTAssertFalse(message.contains("http://"))
            XCTAssertFalse(message.contains("https://"))
            let hexRun = message.range(of: "[0-9a-fA-F]{16,}", options: .regularExpression)
            XCTAssertNil(hexRun, "reason message must not contain secret-shaped content")
        }
    }

    /// The two reasons are distinct typed values (a caller can branch on them).
    func testFailureReasonsAreDistinctTypedValues() {
        XCTAssertNotEqual(AIRoutingFailureReason.noTextProviderConfigured, .bridgeUnavailable)
    }

    // MARK: - Value-type semantics (decision table ergonomics)

    /// Availability and decisions are Equatable value types — the decision table is
    /// comparable row-by-row (XCTAssertEqual pins above rely on this).
    func testAvailabilityAndDecisionAreEquatableValueTypes() {
        let a = AIRoutingAvailability(hermesTextAvailable: true, directTextAvailable: false, bridgeReachable: true)
        let b = AIRoutingAvailability(hermesTextAvailable: true, directTextAvailable: false, bridgeReachable: true)
        XCTAssertEqual(a, b)

        XCTAssertEqual(AIRoutingDecision.hermes, AIRoutingDecision.hermes)
        XCTAssertNotEqual(AIRoutingDecision.hermes, AIRoutingDecision.direct)
        XCTAssertEqual(AIRoutingDecision.error(.bridgeUnavailable), AIRoutingDecision.error(.bridgeUnavailable))
        XCTAssertNotEqual(
            AIRoutingDecision.error(.noTextProviderConfigured),
            AIRoutingDecision.error(.bridgeUnavailable)
        )
    }
}