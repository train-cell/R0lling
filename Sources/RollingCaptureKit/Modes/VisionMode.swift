import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif

public struct VisionMode: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let icon: String          // SF Symbol name
    public let color: String         // hex color (e.g. "#FF6600")
    public let systemPrompt: String
    public let quickActions: [String] // suggested voice/tap commands
    public let isBuiltIn: Bool

    #if canImport(SwiftUI)
    public var swiftColor: Color {
        let hex = color.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard hex.count == 6,
              let value = UInt64(hex, radix: 16) else {
            return .orange
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
    #endif

    public static func == (lhs: VisionMode, rhs: VisionMode) -> Bool {
        lhs.id == rhs.id
    }

    // MARK: - Cyclops / Hermes Built-in Modes (Greek + English)

    public static let general = VisionMode(
        id: "general",
        name: "Cyclops",
        icon: "eye.fill",
        color: "#E87B35",
        systemPrompt: "Cyclops general assistant",
        quickActions: ["Τι βλέπω μπροστά μου;", "Διάβασε το κείμενο", "Μετάφρασε στα Ελληνικά", "Αποθήκευσε στο Vault"],
        isBuiltIn: true
    )

    public static let vaultMemory = VisionMode(
        id: "vault",
        name: "Vault",
        icon: "brain.head.profile",
        color: "#A855F7",
        systemPrompt: "Hermes Vault memory & notes",
        quickActions: ["Αποθήκευσε αυτό στο Vault", "Ψάξε στο Vault για αυτό", "Τι projects έχω ανοιχτά;", "Κράτα σημείωση"],
        isBuiltIn: true
    )

    public static let codeScreen = VisionMode(
        id: "code_screen",
        name: "Code",
        icon: "chevron.left.forwardslash.chevron.right",
        color: "#3B82F6",
        systemPrompt: "Code & terminal screen analysis",
        quickActions: ["Εξήγησε αυτό το error", "Διάβασε τον κώδικα", "Πώς το φτιάχνω;", "Κάνε σύνοψη της οθόνης"],
        isBuiltIn: true
    )

    public static let translate = VisionMode(
        id: "translate",
        name: "Translate",
        icon: "character.bubble.fill",
        color: "#06B6D4",
        systemPrompt: "Greek <-> English translation",
        quickActions: ["Μετάφρασε στα Ελληνικά", "Translate to English", "Εξήγησε απλά τι λέει", "Κάνε σύνοψη σε 1 πρόταση"],
        isBuiltIn: true
    )

    public static let webResearch = VisionMode(
        id: "web_research",
        name: "Web",
        icon: "magnifyingglass",
        color: "#EAB308",
        systemPrompt: "Hermes web search & product lookup",
        quickActions: ["Ψάξε τι είναι αυτό στο web", "Βρες τιμή & χαρακτηριστικά", "Αξίζει να το πάρω;", "Σύγκρινε εναλλακτικές"],
        isBuiltIn: true
    )

    public static let qrScanner = VisionMode(
        id: "qr_scanner",
        name: "QR & Docs",
        icon: "qrcode.viewfinder",
        color: "#22C55E",
        systemPrompt: "QR/barcode & document OCR",
        quickActions: ["Διάβασε το έγγραφο", "Διάβασε την απόδειξη", "Ποια είναι τα βασικά σημεία;", "Διάβασε τη συσκευασία"],
        isBuiltIn: true
    )

    public static let builtInModes: [VisionMode] = [
        general, vaultMemory, codeScreen, translate, webResearch, qrScanner
    ]
}
