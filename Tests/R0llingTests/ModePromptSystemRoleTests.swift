import XCTest
@testable import R0lling
import RollingCaptureKit

// P8-T3 (master plan §8): «Ενοποίηση VisionMode prompts χωρίς pollution» — contract
//   1. Mode prompt πάει σε `system` role (OpenAIChatRequestBuilder seam).
//   2. `[Mode: …]` δεν στέλνεται ως user text.
//   3. Custom modes persisted (ModeManager round-trip; see ModePromptTests.swift in
//      RollingCaptureKitTests for the manager-level suite).
//   4. Built-in mode visibility toggles respected in picker (live sync, below).
//
// This file lives in R0llingTests because the seam under test (AIRequestPayload +
// OpenAIChatRequestBuilder) and CaptureAssistantViewModel are in the R0lling module —
// RollingCaptureKitTests cannot import R0lling (Package.swift target deps; plan §4
// boundary). The dispatch's owned list pinned ModePromptTests.swift to
// Tests/RollingCaptureKitTests (pure-builder + manager suites live there); this second
// file is the narrow, documented amendment required by dispatch test (a) "via
// OpenAIChatRequestBuilder seam".
//
// Hermetic ModeManager persistence cleanup mirrors CaptureAssistantViewTests (the
// "VisionClaude_*" UserDefaults keys leak across ModeManager() inits otherwise).

@MainActor
final class CaptureAssistantModePickerSyncTests: XCTestCase {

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
        Self.clearModeManagerPersistence()
        super.tearDown()
    }

    private static func clearModeManagerPersistence() {
        let defaults = UserDefaults.standard
        for key in modePersistenceKeys {
            defaults.removeObject(forKey: key)
        }
    }

    // MARK: (d) Built-in visibility toggles respected in the picker — LIVE sync
    //
    // The assistant view-model shares ONE ModeManager instance (injectable seam). A
    // visibility toggle on that manager must update the picker immediately — the
    // stale init-time copy would hide the toggle's effect until relaunch.

    func testVisibilityToggleOnSharedManagerUpdatesPickerLive() {
        let manager = ModeManager()
        let viewModel = CaptureAssistantViewModel(session: nil, modeManager: manager)
        XCTAssertTrue(viewModel.visibleModes.contains { $0.id == "vault" }) // positive control

        manager.toggleBuiltInModeVisibility(id: "vault")

        XCTAssertFalse(
            viewModel.visibleModes.contains { $0.id == "vault" },
            "hidden built-in must disappear from the picker without relaunch")
        XCTAssertTrue(
            viewModel.visibleModes.contains { $0.id == "general" },
            "unhidden built-ins stay in the picker")

        manager.toggleBuiltInModeVisibility(id: "vault") // unhide
        XCTAssertTrue(viewModel.visibleModes.contains { $0.id == "vault" })
    }

    func testCustomModeAddedAfterInitAppearsInPickerLive() {
        let manager = ModeManager()
        let viewModel = CaptureAssistantViewModel(session: nil, modeManager: manager)

        manager.addCustomMode(
            name: "Chef", icon: "fork.knife", color: "#EF4444",
            prompt: "You are a chef.", quickActions: ["Συνταγή"])

        XCTAssertTrue(
            viewModel.visibleModes.contains { $0.name == "Chef" },
            "a custom mode added after view-model init must show in the picker (AddCustomModeView flow)")
    }

    func testExternalActiveModeChangeSyncsViewModel() {
        let manager = ModeManager()
        let viewModel = CaptureAssistantViewModel(session: nil, modeManager: manager)
        XCTAssertEqual(viewModel.activeMode.id, "general") // positive control

        manager.setActiveMode(VisionMode.vaultMemory)

        XCTAssertEqual(
            viewModel.activeMode.id, "vault",
            "an active-mode change on the shared manager must sync the view-model")
    }

    // MARK: Custom-mode flow intents (H-P6T2-4 — the view-model is the single
    // writer path to ModeManager; the sheet stays dumb form state)

    func testSaveCustomModeIntentAddsAndPersistsViaManager() {
        let manager = ModeManager()
        let viewModel = CaptureAssistantViewModel(session: nil, modeManager: manager)
        viewModel.requestAddCustomMode()
        XCTAssertTrue(viewModel.isCustomModeEditorPresented)
        XCTAssertNil(viewModel.editingCustomMode)

        viewModel.saveCustomMode(
            name: "  Chef  ", icon: "fork.knife", color: "#EF4444",
            prompt: "You are a chef.", quickActions: ["Συνταγή"])

        XCTAssertFalse(viewModel.isCustomModeEditorPresented)
        let added = manager.allModes.first { $0.name == "Chef" } // name trimmed
        XCTAssertNotNil(added)
        XCTAssertEqual(added?.systemPrompt, "You are a chef.")
        XCTAssertTrue(
            viewModel.visibleModes.contains { $0.id == added?.id },
            "the picker live-syncs the new custom mode")
    }

    func testSaveCustomModeIntentEditsExistingCustomMode() {
        let manager = ModeManager()
        let viewModel = CaptureAssistantViewModel(session: nil, modeManager: manager)
        manager.addCustomMode(
            name: "Chef", icon: "fork.knife", color: "#EF4444",
            prompt: "old", quickActions: [])
        let customId = manager.allModes.last!.id

        viewModel.requestEditCustomMode(manager.allModes.last!)
        XCTAssertEqual(viewModel.editingCustomMode?.id, customId)

        viewModel.saveCustomMode(
            name: "Sous Chef", icon: "star.fill", color: "#3B82F6",
            prompt: "new", quickActions: ["a"])

        let edited = manager.allModes.first { $0.id == customId }
        XCTAssertEqual(edited?.name, "Sous Chef")
        XCTAssertEqual(edited?.systemPrompt, "new")
        XCTAssertFalse(viewModel.isCustomModeEditorPresented)
    }

    func testSaveCustomModeRejectsEmptyName() {
        let manager = ModeManager()
        let viewModel = CaptureAssistantViewModel(session: nil, modeManager: manager)
        viewModel.requestAddCustomMode()

        viewModel.saveCustomMode(
            name: "   ", icon: "star", color: "#000000", prompt: "p", quickActions: [])

        XCTAssertEqual(
            manager.allModes.count, VisionMode.builtInModes.count,
            "an empty name never creates a mode")
    }

    func testRequestEditCustomModeIgnoresBuiltInModes() {
        let manager = ModeManager()
        let viewModel = CaptureAssistantViewModel(session: nil, modeManager: manager)

        viewModel.requestEditCustomMode(VisionMode.general)

        XCTAssertFalse(viewModel.isCustomModeEditorPresented, "built-ins are immutable")
    }

    func testDeleteCustomModeIntentRemovesAndSyncsPicker() {
        let manager = ModeManager()
        let viewModel = CaptureAssistantViewModel(session: nil, modeManager: manager)
        manager.addCustomMode(
            name: "Temp", icon: "star", color: "#111111", prompt: "p", quickActions: [])
        let customId = manager.allModes.last!.id

        viewModel.deleteCustomMode(id: customId)

        XCTAssertFalse(viewModel.visibleModes.contains { $0.id == customId })
        XCTAssertEqual(manager.allModes.count, VisionMode.builtInModes.count)
    }

    func testDeletingActiveCustomModeSyncsFallbackToGeneral() {
        let manager = ModeManager()
        let viewModel = CaptureAssistantViewModel(session: nil, modeManager: manager)
        manager.addCustomMode(
            name: "Temp", icon: "star", color: "#111111", prompt: "p", quickActions: [])
        let customId = manager.allModes.last!.id
        manager.setActiveMode(manager.allModes.last!)
        XCTAssertEqual(viewModel.activeMode.id, customId)

        manager.deleteCustomMode(id: customId)

        XCTAssertEqual(
            viewModel.activeMode.id, "general",
            "deleting the active custom mode must sync the manager's general fallback")
        XCTAssertFalse(viewModel.visibleModes.contains { $0.id == customId })
    }
}

// MARK: - (a)/(b) Mode prompt → `system` role via the OpenAIChatRequestBuilder seam
//
// The production wiring contract: a mode-aware request carries the mode prompt in
// `AIRequestPayload.systemPrompt` (→ system role) and sanitized user text (no
// "[Mode: …]" prefix). The bridge WS path carries NO system field today — that
// handoff is documented in the evidence README; this seam is the app-side contract.

@MainActor
final class ModePromptSystemRoleTests: XCTestCase {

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

    func testModePromptLandsInSystemRoleOfBuiltMessages() throws {
        let mode = VisionMode.codeScreen
        let payload = AIRequestPayload(
            prompt: ModePromptBuilder.sanitizedUserText("Εξήγησε αυτό το error"),
            systemPrompt: ModePromptBuilder.systemPrompt(for: mode))

        let messages = OpenAIChatRequestBuilder.buildMessages(
            payload: payload,
            defaultSystemPrompt: "DEFAULT PERSONA",
            memoryHeader: "Μνήμη:")

        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages.first?["role"] as? String, "system")
        let systemContent = try XCTUnwrap(messages.first?["content"] as? String)
        XCTAssertTrue(
            systemContent.contains("Code & terminal screen analysis"),
            "the active mode's prompt must BE the system content (seam: payload.systemPrompt)")
        XCTAssertFalse(systemContent.contains("[Mode:"))

        XCTAssertEqual(messages.last?["role"] as? String, "user")
        let userContent = try XCTUnwrap(messages.last?["content"] as? String)
        XCTAssertEqual(userContent, "Εξήγησε αυτό το error")
        XCTAssertFalse(
            userContent.contains("[Mode:"),
            "user text must never carry mode-prefix pollution")
    }

    func testBuiltRequestBodyKeepsSystemRoleAndCleanUserText() throws {
        let mode = VisionMode.translate
        // Simulate a polluted caller: the sanitizer must strip the prefix before it
        // ever reaches the user message.
        let payload = AIRequestPayload(
            prompt: ModePromptBuilder.sanitizedUserText("[Mode: Translate]Μετάφρασε στα Ελληνικά"),
            systemPrompt: ModePromptBuilder.systemPrompt(for: mode))

        let messages = OpenAIChatRequestBuilder.buildMessages(
            payload: payload, defaultSystemPrompt: "DEFAULT", memoryHeader: "MEM")
        let body = try OpenAIChatRequestBuilder.buildRequestBody(
            model: "probe-model", messages: messages, temperature: 0.2)

        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: body) as? [String: Any])
        let serialized = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(serialized.count, 2)
        XCTAssertEqual(serialized.first?["role"] as? String, "system")
        let systemContent = try XCTUnwrap(serialized.first?["content"] as? String)
        XCTAssertTrue(systemContent.contains("Greek <-> English translation"))

        let userContent = try XCTUnwrap(serialized.last?["content"] as? String)
        XCTAssertEqual(userContent, "Μετάφρασε στα Ελληνικά")
        XCTAssertFalse(userContent.contains("[Mode:"))
    }

    func testEmptyCustomModePromptFallsBackToDefaultSystemPersona() throws {
        // Oracle semantics (AddCustomModeView "Notes (Optional)"): a custom mode with
        // empty notes must NOT blank the connector's default persona — systemPrompt is
        // nil so `payload.systemPrompt ?? defaultSystemPrompt` keeps the default.
        let manager = ModeManager()
        manager.addCustomMode(
            name: "Bare", icon: "star", color: "#000000",
            prompt: "   ", quickActions: [])
        let customMode = try XCTUnwrap(manager.allModes.first { !$0.isBuiltIn })
        XCTAssertNil(ModePromptBuilder.systemPrompt(for: customMode))

        let payload = AIRequestPayload(
            prompt: "Τι βλέπω;",
            systemPrompt: ModePromptBuilder.systemPrompt(for: customMode))
        let messages = OpenAIChatRequestBuilder.buildMessages(
            payload: payload, defaultSystemPrompt: "DEFAULT PERSONA", memoryHeader: "MEM")
        let systemContent = try XCTUnwrap(messages.first?["content"] as? String)
        XCTAssertEqual(systemContent, "DEFAULT PERSONA")
    }
}