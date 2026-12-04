import SwiftUI

// UD-2 (master plan §8 + red-team F-P10T5-06; user decision 2026-12-09): port of the oracle
// `RayBanInstructionsView` — vision-bridge/ios/ClaudeVision/Views/SettingsView.swift:937-1071
// (R10 read-only reference) — into the merged app.
//
// Adaptations (documented in docs/merge-evidence/UD-1-2/README.md):
//   - Oracle `Color.anthropicOrange` → R0llingTheme.accentLavender (the contrast-safe purple
//     on this app's dark surfaces — F-P10T5-01/UD-3 precedent: 7.21:1 on the settings card).
//   - Greek strings per UD-1 (repo convention: Greek literals — no String Catalog app-wide).
//   - App-name references adapted to the merged app: "Vision Bridge" → R0lling; steps 9/10
//     reference the actual Settings §1 flow («Meta Glasses Gen 2» → «Σύνδεση Γυαλιών») so the
//     instructions stay truthful to the shipped UI. All oracle sections, all 12 steps and all
//     3 external links are ported faithfully (translated).
//   - Toolbar placement `.topBarTrailing` (oracle) → `.confirmationAction` (cross-platform,
//     matches AddCustomModeView's toolbar pattern; the macOS test host compiles this TU).

public struct RayBanInstructionsView: View {
    @Environment(\.dismiss) private var dismiss

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Header (oracle :947-965)
                    HStack(spacing: 16) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(R0llingTheme.accentLavender.opacity(0.15))
                                .frame(width: 56, height: 56)
                            Image(systemName: "eyeglasses")
                                .font(.system(size: 28))
                                .foregroundStyle(R0llingTheme.accentLavender)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ρύθμιση Meta Ray-Ban")
                                .font(.title2.bold())
                            Text("Διαμόρφωση Λειτουργίας Προγραμματιστή")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.bottom, 4)

                    Divider()

                    // Prerequisites (oracle :969-974)
                    sectionHeader("Προαπαιτούμενα", icon: "checkmark.circle")
                    bulletPoint("Γυαλιά Meta Ray-Ban Smart Glasses ή Ray-Ban Display")
                    bulletPoint("Εφαρμογή Meta AI εγκατεστημένη σε αυτό το iPhone")
                    bulletPoint("Γυαλιά σε ζευγάρωμα και συνδεδεμένα μέσω της εφαρμογής Meta AI")
                    linkButton("Λήψη εφαρμογής Meta AI", url: "https://apps.apple.com/app/meta-ai/id1662457680")

                    Divider()

                    // Step 1 (oracle :978-983)
                    sectionHeader("Βήμα 1: Ζευγάρωμα των γυαλιών σας", icon: "wave.3.right")
                    stepView(1, "Ανοίξτε την εφαρμογή Meta AI στο iPhone σας")
                    stepView(2, "Συνδεθείτε με τον λογαριασμό Meta σας")
                    stepView(3, "Ακολουθήστε τη ροή ζευγαρώματος στην εφαρμογή για να συνδέσετε τα γυαλιά σας μέσω Bluetooth")
                    stepView(4, "Βεβαιωθείτε ότι τα γυαλιά είναι πλήρως ενημερωμένα (η εφαρμογή Meta AI θα το ζητήσει αν χρειάζεται)")

                    Divider()

                    // Step 2 (oracle :987-990)
                    sectionHeader("Βήμα 2: Ενεργοποίηση Λειτουργίας Προγραμματιστή", icon: "wrench.and.screwdriver")
                    stepView(5, "Στην εφαρμογή Meta AI, μεταβείτε στο:\nΡυθμίσεις → Τα γυαλιά σας → Λειτουργία Προγραμματιστή")
                    stepView(6, "Ενεργοποιήστε τη Λειτουργία Προγραμματιστή")
                    stepView(7, "Επανεκκινήστε τα γυαλιά:\n• Κρατήστε πατημένο το κουμπί για 15 δευτερόλεπτα για να κλείσουν\n• Πατήστε το κουμπί για να ξανανοίξουν")

                    Divider()

                    // Step 3 (oracle :994-999; app-name adapted to the merged app)
                    sectionHeader("Βήμα 3: Σύνδεση στο R0lling", icon: "eyeglasses")
                    stepView(8, "Επιστροφή στο R0lling")
                    stepView(9, "Μετάβητε στις Ρυθμίσεις → Meta Glasses Gen 2")
                    stepView(10, "Πατήστε «Σύνδεση Γυαλιών» — το R0lling θα καταχωρηθεί στο Meta AI")
                    stepView(11, "Μπορεί να ανακατευθυνθείτε στην εφαρμογή Meta AI για έγκριση της σύνδεσης — πατήστε Επιτροπή")
                    stepView(12, "Μόλις συνδεθούν, η ροή από την κάμερα των γυαλιών θα εμφανίζεται στο R0lling")

                    Divider()

                    // Troubleshooting (oracle :1003-1009)
                    sectionHeader("Αποσφήνωση προβλημάτων", icon: "questionmark.circle")
                    bulletPoint("Δεν βρέθηκε συσκευή: Βεβαιωθείτε ότι τα γυαλιά είναι ανοιχτά και με τις αρθρώσεις ανοιχτές")
                    bulletPoint("Η ροή δεν ξεκινά: Ελέγξτε ότι η Λειτουργία Προγραμματιστή είναι ενεργή στην εφαρμογή Meta AI")
                    bulletPoint("Τα γυαλιά χρειάζονται ενημέρωση: Πατήστε «Ενημέρωση εφαρμογής γυαλιών DAT στο Meta AI» στις Ρυθμίσεις")
                    bulletPoint("Η σύνδεση χάθηκε: Κλείστε και ξανανοίξτε το R0lling, ή επανεκκινήστε τα γυαλιά")
                    linkButton("Έγγραφα προγραμματιστών DAT", url: "https://wearables.developer.meta.com/docs/develop/")
                    linkButton("Φόρουμ κοινότητας", url: "https://github.com/facebook/meta-wearables-dat-ios/discussions")

                    Spacer(minLength: 40)
                }
                .padding(20)
            }
            .navigationTitle("Ρύθμιση Ray-Ban")
            #if canImport(UIKit)
            .navigationBarTitleDisplayMode(.inline) // iOS-only modifier (macOS test host compiles this TU)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Τέλος") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    // MARK: Oracle helpers (ported shape; R0llingTheme accent)

    private func sectionHeader(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.headline)
            .foregroundStyle(R0llingTheme.accentLavender)
    }

    private func bulletPoint(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "circle.fill")
                .font(.system(size: 5))
                .foregroundStyle(R0llingTheme.accentLavender)
                .padding(.top, 7)
            Text(text)
                .font(.body)
        }
        .padding(.leading, 4)
    }

    private func stepView(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(R0llingTheme.accentLavender)
                    .frame(width: 28, height: 28)
                Text("\(number)")
                    .font(.caption.bold())
                    .foregroundStyle(.white)
            }
            Text(text)
                .font(.body)
        }
        .padding(.leading, 4)
    }

    private func linkButton(_ title: String, url: String) -> some View {
        Link(destination: URL(string: url)!) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.right.square")
                Text(title)
            }
            .font(.subheadline)
            .foregroundStyle(R0llingTheme.accentLavender)
        }
        .padding(.leading, 18)
    }
}