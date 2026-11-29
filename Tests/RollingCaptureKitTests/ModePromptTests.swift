import XCTest
@testable import RollingCaptureKit

// P8-T3 (master plan §8): «Ενοποίηση VisionMode prompts χωρίς pollution» — the
// RollingCaptureKit-side contract suite (pure builder + ModeManager persistence).
// The system-role seam tests (OpenAIChatRequestBuilder / AIRequestPayload) live in
// Tests/R0llingTests/ModePromptSystemRoleTests.swift — this target cannot import
// the R0lling module (Package.swift deps; plan §4 boundary).
//
// Contract:
//   (a) ModePromptBuilder.systemPrompt(for:) — the clean `system`-role text of a
//       mode; never "[Mode:"-prefixed; nil for an empty prompt (the connector's
//       default persona survives — AddCustomModeView "Notes (Optional)" semantics).
//   (b) ModePromptBuilder.sanitizedUserText — strips the leading "[Mode: …]"
//       pollution form; clean and mid-text user content passes through untouched.
//   (c) Custom mode add/edit/delete persists via ModeManager round-trip
//       (updateCustomMode is the new edit API; built-ins are not editable).
//   (d) Built-in visibility toggles drive visibleModes (the picker's source of
//       truth; the live view-model sync is pinned in R0llingTests).
//
// UserDefaults.standard cleanup mirrors ModeManagerPersistenceGapTests (the
// "VisionClaude_*" keys leak across ModeManager() inits otherwise).

final class ModePromptTests: XCTestCase {

    private static let modePersistenceKeys = [
        "VisionClaude_CustomModes",
        "VisionClaude_HiddenBuiltInModes",
        "VisionClaude_ActiveModeId",
    ]

    override func setUp() {
        super.setUp()
        Self.clearModeManagerPersistence()
    }

    override func tearDown() {
        super.tearDown()
        Self.clearModeManagerPersistence()
    }

    private static func clearModeManagerPersistence() {
        let defaults = UserDefaults.standard
        for key in modePersistenceKeys {
            defaults.removeObject(forKey: key)
        }
    }

    // MARK: (a) System-prompt purity

    func testSystemPromptForEveryBuiltInModeIsCleanAndUnprefixed() throws {
        for mode in VisionMode.builtInModes {
            let prompt = try XCTUnwrap(
                ModePromptBuilder.systemPrompt(for: mode),
                "\(mode.id) carries a non-empty systemPrompt → must yield system-role text")
            XCTAssertEqual(
                prompt,
                mode.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines))
            XCTAssertFalse(
                prompt.contains("[Mode:"),
                "mode prompts must never carry the historical VisionClaude pollution prefix")
        }
    }

    func testSystemPromptTrimsSurroundingWhitespace() {
        let mode = VisionMode(
            id: "custom_trim", name: "Trim", icon: "star.fill", color: "#000000",
            systemPrompt: "  spaced prompt  ", quickActions: [], isBuiltIn: false)
        XCTAssertEqual(ModePromptBuilder.systemPrompt(for: mode), "spaced prompt")
    }

    func testSystemPromptNilForEmptyCustomPromptPreservesDefaultPersona() {
        let mode = VisionMode(
            id: "custom_empty", name: "Bare", icon: "star", color: "#000000",
            systemPrompt: "   ", quickActions: [], isBuiltIn: false)
        XCTAssertNil(
            ModePromptBuilder.systemPrompt(for: mode),
            "an empty custom prompt must yield nil so the connector default persona survives")
    }

    // MARK: (b) User-text pollution guard

    func testSanitizedUserTextStripsLeadingModePrefix() {
        XCTAssertEqual(
            ModePromptBuilder.sanitizedUserText("[Mode: Code]\nΔιάβασε τον κώδικα"),
            "Διάβασε τον κώδικα")
        XCTAssertEqual(
            ModePromptBuilder.sanitizedUserText("[Mode: Translate]Μετάφρασε"),
            "Μετάφρασε")
        XCTAssertEqual(
            ModePromptBuilder.sanitizedUserText("  [Mode: Code]  spaced"),
            "spaced")
        XCTAssertEqual(
            ModePromptBuilder.sanitizedUserText("[Mode: A] [Mode: B] doubled"),
            "doubled")
    }

    func testSanitizedUserTextPreservesCleanAndMidTextContent() {
        XCTAssertEqual(
            ModePromptBuilder.sanitizedUserText("Τι βλέπω μπροστά μου;"),
            "Τι βλέπω μπροστά μου;")
        // Mid-text "[Mode:" is user content, not our injection prefix — only the
        // leading pollution form is stripped (never rewrite what the user typed).
        XCTAssertEqual(
            ModePromptBuilder.sanitizedUserText("what is [Mode: x] inside"),
            "what is [Mode: x] inside")
        XCTAssertEqual(ModePromptBuilder.sanitizedUserText(""), "")
    }

    // MARK: (c) Custom mode add/edit/delete persistence round-trip

    @MainActor
    func testCustomModeAddEditDeleteRoundTripPersists() throws {
        let manager = ModeManager()
        manager.addCustomMode(
            name: "Chef", icon: "fork.knife", color: "#EF4444",
            prompt: "You are a chef.", quickActions: ["Συνταγή"])
        let customId = try XCTUnwrap(manager.allModes.last?.id)

        var reloaded = ModeManager()
        let added = try XCTUnwrap(reloaded.allModes.first { $0.id == customId })
        XCTAssertEqual(added.name, "Chef")
        XCTAssertEqual(added.icon, "fork.knife")
        XCTAssertEqual(added.color, "#EF4444")
        XCTAssertEqual(added.systemPrompt, "You are a chef.")
        XCTAssertEqual(added.quickActions, ["Συνταγή"])
        XCTAssertFalse(added.isBuiltIn)

        manager.updateCustomMode(
            id: customId, name: "Sous Chef", icon: "star.fill", color: "#3B82F6",
            prompt: "Updated chef.", quickActions: ["a", "b"])
        reloaded = ModeManager()
        let edited = try XCTUnwrap(reloaded.allModes.first { $0.id == customId })
        XCTAssertEqual(edited.name, "Sous Chef")
        XCTAssertEqual(edited.icon, "star.fill")
        XCTAssertEqual(edited.color, "#3B82F6")
        XCTAssertEqual(edited.systemPrompt, "Updated chef.")
        XCTAssertEqual(edited.quickActions, ["a", "b"])

        manager.deleteCustomMode(id: customId)
        reloaded = ModeManager()
        XCTAssertFalse(reloaded.allModes.contains { $0.id == customId })
        XCTAssertEqual(reloaded.allModes.count, VisionMode.builtInModes.count)
    }

    @MainActor
    func testUpdateCustomModeCannotEditBuiltInModes() {
        let manager = ModeManager()
        manager.updateCustomMode(
            id: "general", name: "Hacked", icon: "x", color: "#000000",
            prompt: "p", quickActions: [])
        XCTAssertEqual(
            manager.allModes.first { $0.id == "general" }?.name, "Cyclops",
            "built-in modes are immutable (mirrors deleteCustomMode's !isBuiltIn guard)")
        let reloaded = ModeManager()
        XCTAssertEqual(reloaded.allModes.first { $0.id == "general" }?.name, "Cyclops")
    }

    // MARK: (d) Built-in visibility toggles drive visibleModes (picker source of truth)

    @MainActor
    func testHiddenBuiltInModesExcludedFromVisibleModes() {
        let manager = ModeManager()
        manager.toggleBuiltInModeVisibility(id: "vault")
        XCTAssertFalse(manager.visibleModes.contains { $0.id == "vault" })
        XCTAssertTrue(manager.isBuiltInModeVisible("general"))
        XCTAssertEqual(
            manager.visibleModes.count, VisionMode.builtInModes.count - 1)
    }
}