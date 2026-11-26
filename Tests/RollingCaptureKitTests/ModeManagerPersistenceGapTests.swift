import XCTest
@testable import RollingCaptureKit

// P2-T3 ModeManager persistence gap tests (master plan §8: "ModeManager
// persistence"; independent check: corrupted-persistence failure path). The two
// existing tests (CharacterizationTests.swift ModeManagerPersistenceTests) pin the
// happy-path round-trips. Gaps filled here (R9 — ModeManager.swift read first):
//   - Corrupted stored data: undecodable CustomModes blob / non-string-array hidden
//     IDs must not crash init (loadModes uses try? and optional stringArray).
//   - Stale active mode id: an id no longer present falls back to .general
//     (ModeManager.swift:92-97), while a VALID id still loads (positive control).
//   - Built-in protection: deleteCustomMode only removes !isBuiltIn modes
//     (ModeManager.swift:46) — deleting "general" is a no-op removal.
//   - Overwrite semantics: multiple custom modes persist and reload in order.
//   - Toggle round-trip in BOTH directions persists (hide → unhide).
//   - Contract finding (documented, NOT fixed — R12): hiding a CUSTOM mode id has
//     no visual effect (visibleModes filters built-ins only, :20-27) while
//     isBuiltInModeVisible(id) reports false for it (:68-70) — an API inconsistency
//     recorded in the evidence README for P5 review.
// UserDefaults.standard keys are hardcoded in the source (no suite injection in a
// pure move), so tests clean up explicitly — same pattern as the existing tests.

final class ModeManagerPersistenceGapTests: XCTestCase {

    private static let customModesKey = "VisionClaude_CustomModes"
    private static let hiddenModesKey = "VisionClaude_HiddenBuiltInModes"
    private static let activeModeKey = "VisionClaude_ActiveModeId"

    override func setUp() {
        super.setUp()
        Self.modeKeys().forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    override func tearDown() {
        Self.modeKeys().forEach { UserDefaults.standard.removeObject(forKey: $0) }
        super.tearDown()
    }

    private static func modeKeys() -> [String] {
        [customModesKey, hiddenModesKey, activeModeKey]
    }

    /// Failure path: an undecodable CustomModes blob is ignored — init falls back
    /// to the built-in catalog instead of crashing or dropping all modes.
    @MainActor
    func testCorruptedCustomModesDataFallsBackToBuiltInOnly() {
        UserDefaults.standard.set(Data([0xDE, 0xAD, 0xBE, 0xEF]), forKey: Self.customModesKey)
        let manager = ModeManager() // must not crash; try? decode fails silently
        XCTAssertEqual(manager.allModes, VisionMode.builtInModes)
        XCTAssertEqual(manager.allModes.count, 6)
        XCTAssertTrue(manager.allModes.allSatisfy { $0.isBuiltIn })
    }

    /// Failure path: a stale active-mode id (mode deleted or never existed) falls
    /// back to .general; a VALID saved id still loads (positive control).
    @MainActor
    func testStaleActiveModeIdFallsBackToGeneralWhileValidIdLoads() {
        UserDefaults.standard.set("custom_deleted123", forKey: Self.activeModeKey)
        let manager = ModeManager()
        XCTAssertEqual(manager.activeMode.id, "general")

        UserDefaults.standard.set("vault", forKey: Self.activeModeKey)
        let reloaded = ModeManager()
        XCTAssertEqual(reloaded.activeMode.id, "vault")
    }

    /// Failure path: hidden-IDs stored as non-string-array data is ignored —
    /// stringArray(forKey:) returns nil and the hidden set stays empty.
    @MainActor
    func testCorruptedHiddenModesDataFallsBackToEmptyHiddenSet() {
        UserDefaults.standard.set(Data([0x01, 0x02, 0x03]), forKey: Self.hiddenModesKey)
        let manager = ModeManager()
        XCTAssertTrue(manager.hiddenBuiltInModeIds.isEmpty)
        XCTAssertEqual(manager.visibleModes.count, 6)
        XCTAssertTrue(manager.isBuiltInModeVisible("general"))
    }

    /// Built-in protection: deleteCustomMode removes only non-built-in modes
    /// (ModeManager.swift:46 `!$0.isBuiltIn`) — deleting "general" keeps it.
    @MainActor
    func testDeleteCustomModeCannotRemoveBuiltInModes() throws {
        let manager = ModeManager()
        manager.addCustomMode(name: "Temp", icon: "star", color: "#000000", prompt: "p", quickActions: [])
        let customId = try XCTUnwrap(manager.allModes.last?.id)

        manager.deleteCustomMode(id: "general") // built-in id → removal no-op
        XCTAssertEqual(manager.allModes.count, 7) // 6 built-in + the custom still there
        XCTAssertTrue(manager.allModes.contains { $0.id == "general" })

        manager.deleteCustomMode(id: customId) // the actual custom mode → removed
        XCTAssertEqual(manager.allModes.count, 6)
        XCTAssertFalse(manager.allModes.contains { $0.id == customId })
    }

    /// Contract finding (characterized, not fixed): hiding a CUSTOM mode id does
    /// NOT remove it from visibleModes (the filter hides built-ins only), yet
    /// isBuiltInModeVisible(customId) reports false — inconsistent API surface.
    @MainActor
    func testHiddenIdOnCustomModeDoesNotHideItFromVisibleModes() throws {
        let manager = ModeManager()
        manager.addCustomMode(name: "Ghost", icon: "eye.slash", color: "#111111", prompt: "p", quickActions: [])
        let customId = try XCTUnwrap(manager.allModes.last?.id)

        manager.toggleBuiltInModeVisibility(id: customId)
        XCTAssertTrue(manager.hiddenBuiltInModeIds.contains(customId))
        XCTAssertEqual(manager.visibleModes.count, 7) // custom still visible (built-in-only filter)
        XCTAssertFalse(manager.isBuiltInModeVisible(customId)) // but the query API says hidden

        let reloaded = ModeManager() // inconsistency survives persistence
        XCTAssertTrue(reloaded.hiddenBuiltInModeIds.contains(customId))
        XCTAssertEqual(reloaded.visibleModes.count, 7)
    }

    /// Overwrite semantics: two custom modes persist together (the stored blob is
    /// rewritten, not appended) and reload in insertion order.
    @MainActor
    func testMultipleCustomModesOverwriteAndReloadInOrder() throws {
        let manager = ModeManager()
        manager.addCustomMode(name: "First", icon: "1.circle", color: "#000001", prompt: "p1", quickActions: ["a"])
        manager.addCustomMode(name: "Second", icon: "2.circle", color: "#000002", prompt: "p2", quickActions: ["b", "c"])

        let stored = try XCTUnwrap(UserDefaults.standard.data(forKey: Self.customModesKey))
        let decoded = try JSONDecoder().decode([VisionMode].self, from: stored)
        XCTAssertEqual(decoded.map { $0.name }, ["First", "Second"]) // overwrite, ordered

        let reloaded = ModeManager()
        XCTAssertEqual(reloaded.allModes.count, 8) // 6 built-in + 2 custom
        XCTAssertEqual(reloaded.allModes.suffix(2).map { $0.name }, ["First", "Second"])
    }

    /// Toggle round-trip in BOTH directions persists: hide → reload hidden;
    /// unhide → stored empty array → reload visible.
    @MainActor
    func testToggleVisibilityRoundTripBothDirectionsPersist() throws {
        let manager = ModeManager()
        manager.toggleBuiltInModeVisibility(id: "vault") // hide
        let hiddenStored = try XCTUnwrap(UserDefaults.standard.stringArray(forKey: Self.hiddenModesKey))
        XCTAssertEqual(Set(hiddenStored), ["vault"])

        let reloadedHidden = ModeManager()
        XCTAssertTrue(reloadedHidden.hiddenBuiltInModeIds.contains("vault"))
        XCTAssertEqual(reloadedHidden.visibleModes.count, 5)

        reloadedHidden.toggleBuiltInModeVisibility(id: "vault") // unhide
        let unhiddenStored = try XCTUnwrap(UserDefaults.standard.stringArray(forKey: Self.hiddenModesKey))
        XCTAssertTrue(unhiddenStored.isEmpty) // empty array, not a stale entry

        let reloadedVisible = ModeManager()
        XCTAssertTrue(reloadedVisible.hiddenBuiltInModeIds.isEmpty)
        XCTAssertEqual(reloadedVisible.visibleModes.count, 6)
        XCTAssertTrue(reloadedVisible.isBuiltInModeVisible("vault"))
    }
}