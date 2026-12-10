import Foundation
import ImageIO
import RollingCaptureKit

/// Κεντρικός δρομολογητής AI (AIRouter) που διαχειρίζεται τα ερωτήματα και τη μνήμη.
public actor AIRouter {
    private static let settingsDefaultsKey = "r0lling.ai.settings"
    private var settings: AISettings
    private var directConnector: DirectAPIConnector?
    private var hermesConnector: HermesConnector?
    private var connectorOverrideForTesting: (any AIConnectorProtocol)?

    public init(settings: AISettings) {
        self.settings = settings
        let connectors = Self.makeConnectors(for: settings)
        self.directConnector = connectors.direct
        self.hermesConnector = connectors.hermes
    }

    init(settings: AISettings, connectorOverrideForTesting: any AIConnectorProtocol) {
        self.settings = settings
        self.connectorOverrideForTesting = connectorOverrideForTesting
        let connectors = Self.makeConnectors(for: settings)
        self.directConnector = connectors.direct
        self.hermesConnector = connectors.hermes
    }

    /// Loads persisted non-secret settings; credentials remain in Keychain.
    public static func loadSettings() -> AISettings {
        let defaults = UserDefaults.standard
        guard let data = defaults.data(forKey: settingsDefaultsKey),
              let value = try? JSONDecoder().decode(AISettings.self, from: data) else { return AISettings() }
        guard let safeValue = settingsSafeForPersistence(value) else {
            defaults.removeObject(forKey: settingsDefaultsKey)
            return AISettings()
        }
        if safeValue != value, let sanitizedData = try? JSONEncoder().encode(safeValue) {
            defaults.set(sanitizedData, forKey: settingsDefaultsKey)
        }
        return safeValue
    }

    public func currentSettings() -> AISettings { settings }

    public func updateSettings(_ newSettings: AISettings) {
        let defaults = UserDefaults.standard
        if let safeSettings = Self.settingsSafeForPersistence(newSettings),
           let data = try? JSONEncoder().encode(safeSettings) {
            defaults.set(data, forKey: Self.settingsDefaultsKey)
        } else {
            // Purge legacy or newly supplied URL credentials instead of retaining them in defaults.
            defaults.removeObject(forKey: Self.settingsDefaultsKey)
        }
        self.settings = newSettings
        updateConnectors()
    }

    private static func settingsSafeForPersistence(_ settings: AISettings) -> AISettings? {
        var safe = settings
        let defaultSettings = AISettings()
        let activeURL = settings.activeProvider == .directAPI
            ? settings.directAPIBaseURL
            : settings.hermesBaseURL
        guard isValidEndpointForPersistence(provider: settings.activeProvider, raw: activeURL) else {
            return nil
        }

        if !isValidEndpointForPersistence(provider: .directAPI, raw: settings.directAPIBaseURL) {
            safe.directAPIBaseURL = defaultSettings.directAPIBaseURL
        }
        if !isValidEndpointForPersistence(provider: .hermes, raw: settings.hermesBaseURL) {
            safe.hermesBaseURL = defaultSettings.hermesBaseURL
        }
        return safe
    }

    private static func isValidEndpointForPersistence(provider: AIProviderType, raw: String) -> Bool {
        switch provider {
        case .directAPI:
            return (try? HermesEndpointAsfaleia.epikyroseDirectBaseURL(raw)) != nil
        case .hermes:
            return (try? HermesEndpointAsfaleia.epikyroseHermesBaseURL(raw)) != nil
        }
    }

    private func updateConnectors() {
        let connectors = Self.makeConnectors(for: settings)
        directConnector = connectors.direct
        hermesConnector = connectors.hermes
    }

    private static func makeConnectors(for settings: AISettings) -> (
        direct: DirectAPIConnector,
        hermes: HermesConnector
    ) {
        let directKey = retrieveSecret(forKey: settings.directAPIKeyKeychainKey) ?? ""
        let direct = DirectAPIConnector(
            baseURLString: settings.directAPIBaseURL,
            modelName: settings.directAPIModel,
            apiKey: directKey
        )

        let hermesToken = retrieveSecret(forKey: settings.hermesTokenKeychainKey) ?? ""
        let hermes = HermesConnector(
            baseURLString: settings.hermesBaseURL,
            authToken: hermesToken
        )
        return (direct, hermes)
    }

    private func activeConnector() throws -> any AIConnectorProtocol {
        if let connectorOverrideForTesting {
            return connectorOverrideForTesting
        }

        // P8-T1: Ενιαίο AI routing — ONE policy (AIRoutingPolicy) decides the text
        // route from availability signals: Hermes primary, Direct fallback, typed
        // error when neither is configured (instinct 72: never fake data). The legacy
        // activeProvider toggle no longer hard-selects the connector; it remains
        // persisted for Settings-UI compatibility (P6-T2/P7-T1 owners decide its UI fate).
        switch routingDecision(for: .text, bridgeReachable: false) {
        case .hermes:
            guard let connector = hermesConnector else {
                throw AIErrorTaxonomy.makeError(
                    domain: AIErrorTaxonomy.hermesDomain,
                    code: AIErrorTaxonomy.routerHermesMissing,
                    message: "Ο Hermes Connector δεν είναι αρχικοποιημένος."
                )
            }
            return connector
        case .direct:
            guard let connector = directConnector else {
                throw AIErrorTaxonomy.makeError(
                    domain: AIErrorTaxonomy.directDomain,
                    code: AIErrorTaxonomy.routerDirectMissing,
                    message: "Ο Direct AI Connector δεν είναι αρχικοποιημένος."
                )
            }
            return connector
        case .error(let reason):
            throw Self.makeRoutingError(reason)
        case .bridgeVoice, .bridgeVision:
            // Defensive: the policy returns bridge decisions only for voice/vision modalities.
            throw AIErrorTaxonomy.makeError(
                domain: AIErrorTaxonomy.directDomain,
                code: AIErrorTaxonomy.routerPolicyInvariantViolation,
                message: "Εσωτερικό σφάλμα δρομολόγησης: μη έγκυρη απόφαση για κείμενο."
            )
        }
    }

    /// P8-T1: the single routing entry point for every AI modality (text/voice/vision)
    /// — delegates to the pure `AIRoutingPolicy` decision table. `bridgeReachable` is
    /// the live Vision Bridge signal owned by the session layer
    /// (`VisionBridgeClient.isConnected`); it is ignored for `.text`. Voice/vision
    /// decisions route through `VisionBridgeClient` → bridge → Hermes; the Apple
    /// on-device STT fallback stays owned by ServerSTTPipeline/SpeechManager (P4-T2).
    public func routingDecision(
        for modality: AIRoutingModality,
        bridgeReachable: Bool
    ) -> AIRoutingDecision {
        let availability = AIRoutingAvailability(
            hermesTextAvailable: hasSecret(forKey: settings.hermesTokenKeychainKey),
            directTextAvailable: hasSecret(forKey: settings.directAPIKeyKeychainKey),
            bridgeReachable: bridgeReachable
        )
        return AIRoutingPolicy.decide(modality: modality, availability: availability)
    }

    // P8-T1 router codes (72xx family, alongside AIErrorTaxonomy's 7201-7203).
    // P8-T4: promoted into AIErrorTaxonomy.swift (handoff item 1) — the locals
    // below are gone; references use AIErrorTaxonomy.routerNoProviderConfigured /
    // .routerPolicyInvariantViolation (values unchanged: 7204/7205).

    /// Typed routing error from a policy failure reason — static, secret-free message
    /// (SEC-005 discipline; the reason carries no provider details).
    private static func makeRoutingError(_ reason: AIRoutingFailureReason) -> NSError {
        AIErrorTaxonomy.makeError(
            domain: AIErrorTaxonomy.directDomain,
            code: AIErrorTaxonomy.routerNoProviderConfigured,
            message: reason.userMessage
        )
    }

    public func askAssistant(
        prompt: String,
        contextEntries: [JournalEntry],
        agentMemory: AgentMemory?,
        mode: VisionMode? = nil
    ) async throws -> AIResponseResult {
        try Task.checkCancellation()
        let connector = try activeConnector()
        let memoryText = settings.includeAgentMemoryInChat ? Self.formatAgentMemory(agentMemory) : nil
        let limit = max(0, min(settings.maxContextEntries, OpenAIChatRequestBuilder.maxContextEntries))
        let context = settings.includeJournalInChat
            ? OpenAIChatRequestBuilder.selectedContextEntries(from: contextEntries, limit: limit)
            : []
        let payload = AIRequestPayload(
            prompt: prompt,
            // H-P8T3-2 (P8-T4): the active mode's prompt rides the system role via
            // ModePromptBuilder.systemPrompt(for:) → AIRequestPayload.systemPrompt →
            // builder (`?? defaultSystemPrompt` preserves the persona for nil/empty).
            // nil mode (AppState call sites, source-compatible) keeps default behavior.
            systemPrompt: mode.flatMap(ModePromptBuilder.systemPrompt(for:)),
            contextEntries: contextForAI(context),
            agentMemoryContext: memoryText
        )
        return try await connector.generateReply(payload: payload)
    }

    public func askWhatAmISeeing(imageData: Data, customQuestion: String?) async throws -> String {
        try Task.checkCancellation()
        let connector = try activeConnector()
        return try await connector.describeImage(imageData: Self.jpegForAI(imageData), question: customQuestion)
    }

    /// Πολυ-καδρική σύνθεση (A11) — connector δέχεται `imageBase64Frames`.
    /// `FeatureReadinessRegistry.multiFrameVision.ready == false` όσο δεν υπάρχει live DAT H264-to-image capture feed.
    public func askWhatAmISeeingMultiFrames(frames: [Data], customQuestion: String?) async throws -> String {
        try Task.checkCancellation()
        guard !frames.isEmpty else {
            throw AIErrorTaxonomy.makeError(
                domain: AIErrorTaxonomy.directDomain,
                code: AIErrorTaxonomy.routerNoVisionFrames,
                message: "Δεν δόθηκαν καρέ για πολυ-καδρική ανάλυση."
            )
        }
        let connector = try activeConnector()
        let limited = Array(frames.prefix(OpenAIChatRequestBuilder.maxVisionFrames))
        var aggregateImageBytes = 0
        var b64Frames: [String] = []
        b64Frames.reserveCapacity(limited.count)
        for frame in limited {
            let jpeg = try Self.jpegForAI(frame)
            aggregateImageBytes = try OpenAIChatRequestBuilder.addingVisionFrameBytes(
                jpeg.count,
                to: aggregateImageBytes
            )
            b64Frames.append(jpeg.base64EncodedString())
        }
        let prompt = (customQuestion ?? "Περιέγραψε τι συμβαίνει σε αυτή τη χρονική σειρά καρέ από τα Meta Glasses μου.")
            + " (Ανάλυση \(limited.count) διαδοχικών στιγμιοτύπων)."
        let payload = AIRequestPayload(
            prompt: prompt,
            imageBase64: b64Frames.first,
            imageBase64Frames: b64Frames
        )
        let result = try await connector.generateReply(payload: payload)
        return result.reply
    }

    public func summarizeDay(entries: [JournalEntry]) async throws -> String {
        try Task.checkCancellation()
        let connector = try activeConnector()
        return try await connector.summarizeDay(entries: contextForAI(entries))
    }

    /// Ανάκληση αναμνήσεων (A12) — local keyword recall + AI σύνθεση.
    public func recallMemories(query: String, allEntries: [JournalEntry]) async throws -> (reply: String, matchingEntries: [JournalEntry]) {
        try Task.checkCancellation()
        let cleanQuery = query.lowercased()
        let keywords = cleanQuery.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 2 }

        let scored = allEntries.map { entry -> (entry: JournalEntry, score: Int) in
            var score = 0
            let lowerContent = entry.content.lowercased()
            for kw in keywords {
                if lowerContent.contains(kw) { score += 2 }
                if entry.tags.contains(where: { $0.lowercased().contains(kw) }) { score += 3 }
            }
            return (entry, score)
        }

        let relevantEntries = scored.filter { $0.score > 0 }.sorted { $0.score > $1.score }.map { $0.entry }

        if relevantEntries.isEmpty {
            return (
                reply: "Δεν βρήκα καταχωρήσεις στο ημερολόγιό σου σχετικές με: «\(query)».",
                matchingEntries: []
            )
        }

        let sourceSummary = Self.localRecallSourceSummary(relevantEntries)
        let promptText = "Ο χρήστης ρωτάει: «\(query)». Με βάση τις παρακάτω καταχωρήσεις, απάντησε συγκεκριμένα και ανάφερε τις ακριβείς ημερομηνίες ή πρόσωπα."
        do {
            let connector = try activeConnector()
            let payload = AIRequestPayload(prompt: promptText, contextEntries: contextForAI(Array(relevantEntries.prefix(5))))
            let result = try await connector.generateReply(payload: payload)
            try Task.checkCancellation()
            return (
                reply: "\(result.reply)\n\nΠηγές journal:\n\(sourceSummary)",
                matchingEntries: relevantEntries
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            // Some URLSession/Foundation implementations surface task cancellation as
            // a transport error. Do not turn a cancelled recall into a successful fallback.
            try Task.checkCancellation()

            // Recall remains useful when credentials, network, or the selected provider
            // is unavailable: the deterministic local matches and their stable IDs are
            // still returned instead of turning a memory search into a dead end.
            return (
                reply: "Το AI δεν ήταν διαθέσιμο, αλλά βρήκα τοπικά σχετικές καταχωρήσεις για «\(query)».\n\nΠηγές journal:\n\(sourceSummary)",
                matchingEntries: relevantEntries
            )
        }
    }

    internal static func localRecallSourceSummary(_ entries: [JournalEntry]) -> String {
        entries.prefix(5).map { entry in
            let title = entry.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = (title?.isEmpty == false ? title! : String(entry.content.prefix(80)))
                .replacingOccurrences(of: "\n", with: " ")
            return "• \(entry.dateKey) · \(label) · id:\(entry.id.uuidString)"
        }.joined(separator: "\n")
    }

    /// R3-004: Keychain (όχι plaintext UserDefaults). Fallback μόνο με ρητό env flag σε tests.
    private static func retrieveSecret(forKey key: String) -> String? {
        return KeychainSecretStore.retrieve(forKey: key)
    }

    public func storeSecret(value: String, forKey key: String) throws {
        try KeychainSecretStore.store(value: value, forKey: key)
        updateConnectors()
    }

    public func deleteSecret(forKey key: String) throws {
        try KeychainSecretStore.deleteChecked(forKey: key)
        updateConnectors()
    }

    public func hasSecret(forKey key: String) -> Bool {
        guard let value = Self.retrieveSecret(forKey: key) else { return false }
        return !value.isEmpty
    }

    /// Επικυρώνει Hermes URL πριν αποθήκευση ρυθμίσεων (fail-closed UI).
    public func validateHermesURL(_ raw: String) throws {
        _ = try HermesEndpointAsfaleia.epikyroseHermesBaseURL(raw)
    }

    /// Επικυρώνει Direct HTTPS URL πριν αποθήκευση ρυθμίσεων.
    public func validateDirectURL(_ raw: String) throws {
        _ = try HermesEndpointAsfaleia.epikyroseDirectBaseURL(raw)
    }

    public func validateEndpointForSaving(
        provider: AIProviderType,
        directBaseURL: String,
        hermesBaseURL: String
    ) throws {
        switch provider {
        case .directAPI:
            try validateDirectURL(directBaseURL)
        case .hermes:
            try validateHermesURL(hermesBaseURL)
        }
    }

    /// Normalizes the wire MIME type and strips source image metadata.
    private static func jpegForAI(_ data: Data) throws -> Data {
        try ImageMetadataSanitizer.encodeForVision(data)
    }

    /// Applies the same location setting to explicit summary and recall requests.
    private func contextForAI(_ entries: [JournalEntry]) -> [JournalEntry] {
        Self.sanitizedContextEntries(entries, includeLocation: settings.includeLocationInContext)
    }

    internal static func sanitizedContextEntries(
        _ entries: [JournalEntry],
        includeLocation: Bool
    ) -> [JournalEntry] {
        entries.map { entry in
            var sanitized = entry
            if !includeLocation { sanitized.locationName = nil }
            return sanitized
        }
    }

    // MARK: - Agent memory honesty (CQ-P0-001)

    /// Μορφοποιεί πραγματική Agent memory· αγνοεί άδεια markdown headings (χωρίς fake persona).
    internal static func formatAgentMemory(_ memory: AgentMemory?) -> String? {
        guard let memory else { return nil }
        let parts = [memory.memoryNotes, memory.userPreferences, memory.openLoops]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !isEmptyMarkdownTemplate($0) }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: "\n\n")
    }

    private static func isEmptyMarkdownTemplate(_ text: String) -> Bool {
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return true }
        // Μόνο headings (# ...) χωρίς περιεχόμενο → δεν στέλνουμε στο LLM.
        return lines.allSatisfy { $0.hasPrefix("#") }
    }
}
