import SwiftUI
import RollingCaptureKit

// P8-T3 (master plan §8 + H-P6T2-4): the custom-mode editor sheet — oracle parity with
// vision-bridge/ios/ClaudeVision/Views/SettingsView.swift `AddCustomModeView` (R10
// read-only reference): name + SF Symbol icon grid + hex color grid + optional notes
// + comma-separated quick actions + live preview; Save disabled on an empty name.
//
// Architecture adaptation (P6-T1 pattern, documented deviation from the oracle's direct
// `@ObservedObject modeManager`): the sheet is DUMB form state and reports through a
// single `onSave` callback — CaptureAssistantViewModel owns the ModeManager writer path
// (saveCustomMode → add/update), so persistence, picker sync and tests stay in one place.
// `editingMode != nil` pre-fills the form for editing (the oracle had add-only; edit is
// the dispatch's custom-mode round-trip contract made reachable in the picker flow).
//
// Theme: R0llingTheme surfaces (oracle used Color.anthropicOrange); haptics via the
// theme's UIKit-guarded helpers (macOS-test-safe). Icon grid uses adaptive columns for
// narrow widths (oracle's fixed 8-column grid clips on small screens — P6-T2 wide/narrow
// discipline); the icon/color catalogs are unchanged (parity).

public struct AddCustomModeView: View {
    @Environment(\.dismiss) private var dismiss

    let editingMode: VisionMode?
    let onSave: (_ name: String, _ icon: String, _ color: String, _ prompt: String, _ quickActions: [String]) -> Void

    @State private var name = ""
    @State private var selectedIcon = "star.fill"
    @State private var selectedColor = "#E87B35"
    @State private var systemPrompt = ""
    @State private var quickActionsText = ""

    public init(
        editingMode: VisionMode? = nil,
        onSave: @escaping (_ name: String, _ icon: String, _ color: String, _ prompt: String, _ quickActions: [String]) -> Void
    ) {
        self.editingMode = editingMode
        self.onSave = onSave
        // Pre-fill for edit (add starts from the oracle defaults).
        _name = State(initialValue: editingMode?.name ?? "")
        _selectedIcon = State(initialValue: editingMode?.icon ?? "star.fill")
        _selectedColor = State(initialValue: editingMode?.color ?? "#E87B35")
        _systemPrompt = State(initialValue: editingMode?.systemPrompt ?? "")
        _quickActionsText = State(initialValue: editingMode.map { $0.quickActions.joined(separator: ", ") } ?? "")
    }

    // MARK: - Oracle catalogs (parity — vision-bridge SettingsView.swift:765-786)

    private let iconOptions: [String] = [
        "star.fill", "heart.fill", "flame.fill", "leaf.fill",
        "hammer.fill", "paintbrush.fill", "wrench.fill", "scissors",
        "cart.fill", "bag.fill", "creditcard.fill", "house.fill",
        "building.2.fill", "car.fill", "airplane", "bus.fill",
        "cross.case.fill", "stethoscope", "pill.fill", "syringe.fill",
        "book.fill", "graduationcap.fill", "pencil", "ruler.fill",
        "music.note", "film.fill", "camera.fill", "photo.fill",
        "gamecontroller.fill", "sportscourt.fill", "figure.walk", "dumbbell.fill",
        "cup.and.saucer.fill", "fork.knife", "wineglass.fill", "birthday.cake.fill",
        "pawprint.fill", "globe", "map.fill", "location.fill",
        "magnifyingglass", "lightbulb.fill", "antenna.radiowaves.left.and.right", "wifi",
        "lock.fill", "key.fill", "shield.fill", "checkmark.seal.fill",
        "chart.bar.fill", "chart.pie.fill", "function", "number"
    ]

    private let colorOptions: [String] = [
        "#E87B35", "#EF4444", "#F59E0B", "#EAB308",
        "#22C55E", "#06B6D4", "#3B82F6", "#6366F1",
        "#A855F7", "#EC4899", "#F43F5E", "#84CC16"
    ]

    private var previewColor: Color {
        Self.color(fromHex: selectedColor)
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Όνομα λειτουργίας") { // UD-1 glossary (section + a11y)
                    TextField("π.χ. Σεφ, Κηπουρός, Καθηγητής", text: $name) // UD-1
                        .accessibilityLabel("Όνομα λειτουργίας")
                        .accessibilityIdentifier("customMode.name")
                }

                Section("Εικονίδιο") { // UD-1
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 36, maximum: 44), spacing: 8)],
                        spacing: 8
                    ) {
                        ForEach(iconOptions, id: \.self) { icon in
                            Button {
                                selectedIcon = icon
                                R0llingTheme.triggerHapticFeedback()
                            } label: {
                                Image(systemName: icon)
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(selectedIcon == icon ? .white : R0llingTheme.textPrimary)
                                    .frame(width: 36, height: 36)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(selectedIcon == icon ? previewColor : R0llingTheme.bgUnselectedControl)
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Εικονίδιο \(icon)") // UD-1 (symbol name = technical value)
                            .accessibilityAddTraits(selectedIcon == icon ? [.isSelected, .isButton] : .isButton)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Χρώμα") { // UD-1
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 36, maximum: 44), spacing: 8)],
                        spacing: 8
                    ) {
                        ForEach(colorOptions, id: \.self) { hex in
                            Button {
                                selectedColor = hex
                                R0llingTheme.triggerHapticFeedback()
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(Self.color(fromHex: hex))
                                        .frame(width: 36, height: 36)
                                    if selectedColor == hex {
                                        Circle()
                                            .strokeBorder(Color.white, lineWidth: 2.5)
                                            .frame(width: 36, height: 36)
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Χρώμα \(hex)") // UD-1 (hex = technical value)
                            .accessibilityAddTraits(selectedColor == hex ? [.isSelected, .isButton] : .isButton)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    TextEditor(text: $systemPrompt)
                        .frame(minHeight: 80)
                        .font(.body)
                        .accessibilityLabel("Σημειώσεις λειτουργίας") // UD-1 glossary
                        .accessibilityIdentifier("customMode.notes")
                } header: {
                    Text("Σημειώσεις (Προαιρετικά)") // UD-1
                } footer: {
                    // UD-1: product names (Cyclops/Hermes) and the AI loanword "persona" stay.
                    Text("Ο Cyclops χρησιμοποιεί αυτόματα το τοπικό persona και τη μνήμη του Hermes. Προσθέστε παρακάτω εντολές γρήγορων ενεργειών για προτροπές με ένα πάτημα.")
                }

                Section {
                    TextField("Τι βλέπεις;, Διάβασε την ετικέτα", text: $quickActionsText)
                        .accessibilityLabel("Γρήγορες ενέργειες, χωρισμένες με κόμμα") // UD-1
                        .accessibilityIdentifier("customMode.quickActions")
                } header: {
                    Text("Γρήγορες Ενέργειες (με κόμμα)") // UD-1
                } footer: {
                    Text("Προτεινόμενες εντολές με ένα πάτημα που εμφανίζονται όταν επιλεγεί αυτή η λειτουργία.") // UD-1
                }

                Section("Προεπισκόπηση") { // UD-1
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(previewColor.opacity(0.15))
                                .frame(width: 40, height: 40)
                            Image(systemName: selectedIcon)
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(previewColor)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name.isEmpty ? "Λειτουργία χωρίς τίτλο" : name) // UD-1
                                .font(.headline)
                            Text(quickActionsText.isEmpty ? "Προσαρμοσμένη προεπιλογή γρήγορων ενεργειών" : quickActionsText) // UD-1
                                .font(.caption)
                                .foregroundStyle(R0llingTheme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(R0llingTheme.bgPrimary)
            .tint(R0llingTheme.accentLavender)
            .navigationTitle(editingMode == nil ? "Νέα Προσαρμοσμένη Λειτουργία" : "Επεξεργασία Προσαρμοσμένης Λειτουργίας") // UD-1
            #if canImport(UIKit)
            .navigationBarTitleDisplayMode(.inline) // iOS-only modifier (macOS test host compiles this TU)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Άκυρο") { dismiss() } // UD-1 (repo precedent: SettingsView «Άκυρο»)
                        .accessibilityIdentifier("customMode.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Αποθήκευση") { // UD-1 (repo precedent: «Αποθήκευση Ρυθμίσεων AI»)
                        saveMode()
                    }
                    .fontWeight(.semibold)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("customMode.save")
                }
            }
        }
    }

    // MARK: - Save (oracle parity: CSV quick actions, trimmed name/prompt)

    private func saveMode() {
        let actions = quickActionsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        onSave(
            name.trimmingCharacters(in: .whitespaces),
            selectedIcon,
            selectedColor,
            systemPrompt.trimmingCharacters(in: .whitespaces),
            actions
        )
        R0llingTheme.triggerSuccessHaptic()
        dismiss()
    }

    /// Hex → Color (oracle hexToColor; VisionMode.swift uses the same 6-digit parse).
    static func color(fromHex hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return .orange }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}