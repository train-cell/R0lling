import Foundation
import Combine

@MainActor
public class ModeManager: ObservableObject {
    @Published public var activeMode: VisionMode = VisionMode.general
    @Published public var allModes: [VisionMode] = []
    @Published public var hiddenBuiltInModeIds: Set<String> = []

    private static let customModesKey = "VisionClaude_CustomModes"
    private static let hiddenModesKey = "VisionClaude_HiddenBuiltInModes"
    private static let activeModeKey = "VisionClaude_ActiveModeId"

    public init() {
        loadModes()
    }

    // MARK: - Visible Modes (for the selector bar)

    public var visibleModes: [VisionMode] {
        allModes.filter { mode in
            if mode.isBuiltIn && hiddenBuiltInModeIds.contains(mode.id) {
                return false
            }
            return true
        }
    }

    // MARK: - Custom Mode Management

    public func addCustomMode(name: String, icon: String, color: String, prompt: String, quickActions: [String]) {
        let mode = VisionMode(
            id: "custom_\(UUID().uuidString.prefix(8).lowercased())",
            name: name,
            icon: icon,
            color: color,
            systemPrompt: prompt,
            quickActions: quickActions,
            isBuiltIn: false
        )
        allModes.append(mode)
        saveCustomModes()
    }

    /// P8-T3 (H-P6T2-4): edit a custom mode in place (same id, rebuilt fields).
    /// Built-in modes are immutable — the `!$0.isBuiltIn` guard mirrors
    /// deleteCustomMode, so editing "general" is a no-op. Persists immediately.
    public func updateCustomMode(id: String, name: String, icon: String, color: String, prompt: String, quickActions: [String]) {
        guard let index = allModes.firstIndex(where: { $0.id == id && !$0.isBuiltIn }) else { return }
        allModes[index] = VisionMode(
            id: id,
            name: name,
            icon: icon,
            color: color,
            systemPrompt: prompt,
            quickActions: quickActions,
            isBuiltIn: false
        )
        saveCustomModes()
    }

    public func deleteCustomMode(id: String) {
        allModes.removeAll { $0.id == id && !$0.isBuiltIn }
        if activeMode.id == id {
            activeMode = VisionMode.general
            saveActiveMode()
        }
        saveCustomModes()
    }

    public func setActiveMode(_ mode: VisionMode) {
        activeMode = mode
        saveActiveMode()
    }

    public func toggleBuiltInModeVisibility(id: String) {
        if hiddenBuiltInModeIds.contains(id) {
            hiddenBuiltInModeIds.remove(id)
        } else {
            hiddenBuiltInModeIds.insert(id)
        }
        saveHiddenModes()
    }

    public func isBuiltInModeVisible(_ id: String) -> Bool {
        !hiddenBuiltInModeIds.contains(id)
    }

    // MARK: - Persistence

    private func loadModes() {
        // Load built-in modes
        var modes = VisionMode.builtInModes

        // Load custom modes
        if let data = UserDefaults.standard.data(forKey: Self.customModesKey),
           let customModes = try? JSONDecoder().decode([VisionMode].self, from: data) {
            modes.append(contentsOf: customModes)
        }

        allModes = modes

        // Load hidden built-in mode IDs
        if let hiddenIds = UserDefaults.standard.stringArray(forKey: Self.hiddenModesKey) {
            hiddenBuiltInModeIds = Set(hiddenIds)
        }

        // Load active mode
        if let activeModeId = UserDefaults.standard.string(forKey: Self.activeModeKey),
           let savedMode = modes.first(where: { $0.id == activeModeId }) {
            activeMode = savedMode
        } else {
            activeMode = VisionMode.general
        }
    }

    private func saveCustomModes() {
        let customModes = allModes.filter { !$0.isBuiltIn }
        if let data = try? JSONEncoder().encode(customModes) {
            UserDefaults.standard.set(data, forKey: Self.customModesKey)
        }
    }

    private func saveHiddenModes() {
        UserDefaults.standard.set(Array(hiddenBuiltInModeIds), forKey: Self.hiddenModesKey)
    }

    private func saveActiveMode() {
        UserDefaults.standard.set(activeMode.id, forKey: Self.activeModeKey)
    }
}
