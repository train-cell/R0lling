import Foundation

/// Heuristic Meal Logger από OCR/food tokens — **όχι** Vision model / HealthKit.
/// `FeatureReadinessRegistry.nutritionHeuristic.ready == true` (εκτίμηση kcal μόνο).
public final class MealNutritionVisionLogger: @unchecked Sendable {
    
    public struct MealItem: Identifiable, Sendable, Codable {
        public let id: UUID
        public let name: String
        public let estimatedGrams: Double
        public let calories: Double
        public let proteinGrams: Double
        public let carbsGrams: Double
        public let fatGrams: Double
        
        public init(
            id: UUID = UUID(),
            name: String,
            estimatedGrams: Double,
            calories: Double,
            proteinGrams: Double,
            carbsGrams: Double,
            fatGrams: Double
        ) {
            self.id = id
            self.name = name
            self.estimatedGrams = estimatedGrams
            self.calories = calories
            self.proteinGrams = proteinGrams
            self.carbsGrams = carbsGrams
            self.fatGrams = fatGrams
        }
    }
    
    public struct NutritionSnapshot: Identifiable, Sendable, Codable {
        public let id: UUID
        public let timestamp: Date
        public let mealType: MealType
        public let items: [MealItem]
        public let totalCalories: Double
        public let totalProtein: Double
        public let totalCarbs: Double
        public let totalFat: Double
        
        public enum MealType: String, Sendable, Codable {
            case breakfast = "Πρωινό"
            case lunch = "Μεσημεριανό"
            case dinner = "Βραδινό"
            case snack = "Σνακ"
            case coffee = "Καφές/Ρόφημα"
        }
        
        public init(
            id: UUID = UUID(),
            timestamp: Date = Date(),
            mealType: MealType,
            items: [MealItem]
        ) {
            self.id = id
            self.timestamp = timestamp
            self.mealType = mealType
            self.items = items
            self.totalCalories = items.reduce(0.0) { $0 + $1.calories }
            self.totalProtein = items.reduce(0.0) { $0 + $1.proteinGrams }
            self.totalCarbs = items.reduce(0.0) { $0 + $1.carbsGrams }
            self.totalFat = items.reduce(0.0) { $0 + $1.fatGrams }
        }
    }
    
    public init() {}
    
    /// Ανάλυση ανιχνευμένων ετικετών όρασης για δημιουργία εκτίμησης γεύματος
    public func analyzeDetectedFoodTokens(tokens: [String], hourOfDay: Int = Calendar.current.component(.hour, from: Date())) -> NutritionSnapshot? {
        var items: [MealItem] = []
        let lower = tokens.map { $0.lowercased() }
        
        // Ευρετική αναγνώριση γνωστών κατηγοριών τροφίμων
        if lower.contains(where: { $0.contains("salad") || $0.contains("σαλάτα") || $0.contains("tomato") }) {
            items.append(MealItem(name: "Χωριάτικη Σαλάτα", estimatedGrams: 250, calories: 280, proteinGrams: 6, carbsGrams: 12, fatGrams: 22))
        }
        if lower.contains(where: { $0.contains("chicken") || $0.contains("κοτόπουλο") }) {
            items.append(MealItem(name: "Φιλέτο Κοτόπουλο", estimatedGrams: 200, calories: 330, proteinGrams: 55, carbsGrams: 0, fatGrams: 7))
        }
        if lower.contains(where: { $0.contains("rice") || $0.contains("ρύζι") || $0.contains("pasta") || $0.contains("μακαρόνια") }) {
            items.append(MealItem(name: "Ρύζι / Υδατάνθρακες", estimatedGrams: 180, calories: 240, proteinGrams: 5, carbsGrams: 52, fatGrams: 2))
        }
        if lower.contains(where: { $0.contains("coffee") || $0.contains("καφές") || $0.contains("espresso") || $0.contains("cappuccino") }) {
            items.append(MealItem(name: "Freddo Espresso", estimatedGrams: 200, calories: 5, proteinGrams: 0.2, carbsGrams: 0.8, fatGrams: 0.1))
        }
        
        guard !items.isEmpty else { return nil }
        
        let mealType = Self.propoSimhMerida(hourOfDay: hourOfDay, items: items)
        
        return NutritionSnapshot(mealType: mealType, items: items)
    }

    /// Κοινή παραγωγή μερίδας ανά ώρα (η ευρετική OCR path + η vision path P7-T3 — μία πηγή,
    /// αμετάβλητη συμπεριφορά για την ευρετική· οι MealNutritionVisionLoggerTests την pinned).
    static func propoSimhMerida(hourOfDay: Int, items: [MealItem]) -> NutritionSnapshot.MealType {
        switch hourOfDay {
        case 6..<11: return .breakfast
        case 12..<17: return .lunch
        case 19..<23: return .dinner
        default: return items.contains(where: { $0.name.contains("Espresso") }) ? .coffee : .snack
        }
    }

    /// P7-T3: snap → estimate. Πραγματικά bytes καρέ + το vision-model seam → ελέγξιμο
    /// `NutritionSnapshot`. Fail-closed: κενή εικόνα, λειπόμενο μοντέλο ή malformed έξοδος
    /// μοντέλου ρίχνουν typed `VisionNutritionError` — ΠΟΤΕ επινόημένη εκτίμηση (instinct 72:
    /// λείπει model → καθαρό error state, ποτέ ψευδοδεδομένα). Το structured contract της
    /// `VisionMealEstimating` αποκλείει το parsing ελεύθερου κειμένου σε μακροθρεπτικά
    /// (zero guessing). Πinned από Tests/R0llingTests/VisionNotesNutritionTests.swift.
    public func estimateMealFromSnap(
        imageJPEG: Data,
        estimator: (any VisionMealEstimating)?,
        hourOfDay: Int = Calendar.current.component(.hour, from: Date())
    ) async throws -> NutritionSnapshot {
        guard !imageJPEG.isEmpty else { throw VisionNutritionError.kenoEikona }
        guard let estimator else { throw VisionNutritionError.modelMissing }
        let estimate = try await estimator.estimateMeal(imageJPEG: imageJPEG)
        guard !estimate.items.isEmpty else { throw VisionNutritionError.mhEpistrefanProionta }
        for item in estimate.items {
            guard !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw VisionNutritionError.mhEpistrefanProionta
            }
            let values = [item.estimatedGrams, item.calories, item.proteinGrams, item.carbsGrams, item.fatGrams]
            guard values.allSatisfy({ $0.isFinite && $0 >= 0 }) else { throw VisionNutritionError.arnhtikesTimes }
        }
        let items = estimate.items.map {
            MealItem(
                name: $0.name,
                estimatedGrams: $0.estimatedGrams,
                calories: $0.calories,
                proteinGrams: $0.proteinGrams,
                carbsGrams: $0.carbsGrams,
                fatGrams: $0.fatGrams
            )
        }
        let mealType = estimate.mealType ?? Self.propoSimhMerida(hourOfDay: hourOfDay, items: items)
        return NutritionSnapshot(mealType: mealType, items: items)
    }

    /// Μορφοποίηση σε Markdown Frontmatter / Dataview block για το Obsidian
    public func formatObsidianMarkdown(snapshot: NutritionSnapshot) -> String {
        formatMarkdown(snapshot: snapshot, pisiLogos: "Heuristic από OCR")
    }

    /// P7-T3: έκδοση Markdown για εκτίμηση vision model — τίμια σήμανση πηγής
    /// (δεν ισχύει «Heuristic από OCR» για μοντέλο όρασης).
    public func formatVisionObsidianMarkdown(snapshot: NutritionSnapshot) -> String {
        formatMarkdown(snapshot: snapshot, pisiLogos: "Έκτιμηση από vision model")
    }

    private func formatMarkdown(snapshot: NutritionSnapshot, pisiLogos: String) -> String {
        var md = "### 🥗 Ενδεικτική εκτίμηση γεύματος (\(snapshot.mealType.rawValue))\n"
        md += "- _\(pisiLogos)· οι ποσότητες και οι τιμές δεν μετρήθηκαν και χρειάζονται έλεγχο._\n"
        md += "- **Θερμίδες:** \(Int(snapshot.totalCalories)) kcal\n"
        md += "- **Πρωτεΐνη:** \(String(format: "%.1f", snapshot.totalProtein))g | "
        md += "**Υδατάνθρακες:** \(String(format: "%.1f", snapshot.totalCarbs))g | "
        md += "**Λιπαρά:** \(String(format: "%.1f", snapshot.totalFat))g\n\n"
        md += "**Περιεχόμενα:**\n"
        for item in snapshot.items {
            md += "- \(item.name) (\(Int(item.estimatedGrams))g) — \(Int(item.calories)) kcal\n"
        }
        md += "\n#meal #nutrition #health\n"
        return md
    }
}

// MARK: - P7-T3 Vision notes / nutrition seam (master plan §8)
//
// Contract: «Snap → estimate → save· καμία μυθοπλασία όταν λείπει το model (error state)».
// ADDITIVE to the OCR heuristic above (R8 — η ευρετική και τα tests της μένουν ανέπαφα).
// Ένα vision model επιστρέφει STRUCTURED προϊόντα· το ελεύθερο κείμενο δεν ποτέ μεταφράζεται
// σε μακροθρεπτικά (zero guessing). Λειπόμενο μοντέλο / malformed έξοδος → typed
// `VisionNutritionError`· ο καλούντας (AppState.logMealFromVisionSnap) εμφανίζει visible error
// state και ΔΕΝ αποθηκεύει τίποτα. Πinned από VisionNotesNutritionTests.swift.

/// Structured προϊόντος γεύματος από vision model (όχι την ευρετική OCR).
public struct VisionMealItem: Sendable, Equatable {
    public let name: String
    public let estimatedGrams: Double
    public let calories: Double
    public let proteinGrams: Double
    public let carbsGrams: Double
    public let fatGrams: Double

    public init(
        name: String,
        estimatedGrams: Double,
        calories: Double,
        proteinGrams: Double,
        carbsGrams: Double,
        fatGrams: Double
    ) {
        self.name = name
        self.estimatedGrams = estimatedGrams
        self.calories = calories
        self.proteinGrams = proteinGrams
        self.carbsGrams = carbsGrams
        self.fatGrams = fatGrams
    }
}

/// Structured εκτίμηση γεύματος vision model. `mealType == nil` → παραγωγή από την ώρα
/// (η κοινή `propoSimhMerida`· ρητό mealType του μοντέλου υπερισχύει πάντα).
public struct VisionMealEstimate: Sendable, Equatable {
    public let items: [VisionMealItem]
    public let mealType: MealNutritionVisionLogger.NutritionSnapshot.MealType?

    public init(items: [VisionMealItem], mealType: MealNutritionVisionLogger.NutritionSnapshot.MealType?) {
        self.items = items
        self.mealType = mealType
    }
}

/// Seam μοντέλου όρασης που εκτιμά διατροφή από snap καρέ. Οι υλοποιήσεις επιστρέφουν
/// structured προϊόντα· ποτέ free-text που θα «μεταφραστεί» σε μακροθρεπτικά.
public protocol VisionMealEstimating: Sendable {
    func estimateMeal(imageJPEG: Data) async throws -> VisionMealEstimate
}

/// Typed σφάλματα της vision-διατροφικής ροής — fail-closed, ποτέ επινόημένη εκτίμηση.
public enum VisionNutritionError: Error, LocalizedError, Sendable, Equatable {
    /// Δεν υπάρχει/δεν είναι διαθέσιμο μοντέλο όρασης — error state, ποτέ ψευδοδεδομένα.
    case modelMissing
    /// Τα bytes του snap καρέ είναι κενά.
    case kenoEikona
    /// Το μοντέλο δεν επέστρεψε έγκυρα προϊόντα (άδεια λίστα / κενό όνομα) — malformed έξοδος.
    case mhEpistrefanProionta
    /// Το μοντέλο επέστρεψε αρνητικές ή μη πεπερασμένες τιμές — malformed έξοδος.
    case arnhtikesTimes

    public var errorDescription: String? {
        switch self {
        case .modelMissing:
            return "Δεν είναι διαθέσιμο μοντέλο όρασης για εκτίμηση γεύματος — δεν καταγράφηκε κανένα αποτέλεσμα."
        case .kenoEikona:
            return "Το snap frame είναι κενό — δεν καταγράφηκε γεύμα."
        case .mhEpistrefanProionta:
            return "Το μοντέλο όρασης δεν επέστρεψε έγκυρα προϊόντα — δεν καταγράφηκε γεύμα."
        case .arnhtikesTimes:
            return "Το μοντέλο όρασης επέστρεψε μη έγκυρες τιμές — δεν καταγράφηκε γεύμα."
        }
    }
}
