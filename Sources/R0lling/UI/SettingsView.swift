import SwiftUI
import UniformTypeIdentifiers
import RollingCaptureKit // P5-T2: unified capture-gateway settings store

/// Οθόνη ρυθμίσεων (Settings View)
public struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @AppStorage("r0lling.buffer.targetSeconds") private var bufferDurationSelection: Double = 10.0
    @AppStorage(AppState.voiceNoteAudioSettingKey) private var keepsVoiceNoteAudio = false
    @State private var simulationMode: Bool = true
    @State private var selectedAIProvider: AIProviderType = .directAPI
    @State private var directEndpointURL: String = "https://api.openai.com/v1"
    @State private var directModelName: String = "gpt-4o-mini"
    @State private var directAPIKeychainKey = "r0lling.direct_api_key"
    @State private var directAPIKey: String = ""
    @State private var hermesEndpointURL: String = "https://127.0.0.1:8080/v1"
    @State private var hermesTokenKeychainKey = "r0lling.hermes_token"
    @State private var hermesToken: String = ""
    @State private var hasDirectAPIKey: Bool = false
    @State private var hasHermesToken: Bool = false
    @State private var credentialRemovalKey: String?
    @State private var credentialRemovalLabel = ""
    @State private var showCredentialRemovalConfirmation = false
    @State private var includeJournal: Bool = false
    @State private var includeMemory: Bool = false
    @State private var includeLocation: Bool = false
    @State private var contextLimit: Int = 5
    @State private var deixeiEpilogiVault: Bool = false
    @State private var deixeiEpilogiBackup: Bool = false
    @State private var emfaniseEksagogiBackup: Bool = false

    // P5-T2: Capture Gateway settings — ONE unified store (CaptureConfigStore);
    // no second settings persistence. Token is Keychain-only via the store's
    // secrets seam and is never displayed or pre-filled.
    @State private var captureStore = CaptureConfigStore()
    @State private var captureGatewayHost: String = ""
    @State private var captureGatewayPortText: String = ""
    @State private var captureChannelToken: String = ""
    @State private var hasCaptureToken: Bool = false

    /// A simulated buffer stream must not read as live glasses capture.
    private var glassesStatusText: String {
        let status = appState.glassesState.statusDescription
        let isSimulatedStream = appState.isSimulationMode
            && (appState.glassesState.isLive || appState.glassesState.isPaused)
        return isSimulatedStream ? "Προσομοίωση · \(status)" : status
    }

    public var body: some View {
        NavigationView {
            Form {
                // Section 1: Meta Glasses Gen 2
                Section(header: Text("Meta Glasses Gen 2")) {
                    HStack {
                        Text("Κατάσταση:")
                        Spacer()
                        Text(glassesStatusText)
                            .foregroundColor(appState.glassesState.isLive && !appState.isSimulationMode ? R0llingTheme.statusLive : R0llingTheme.accentLavender)
                            .bold()
                    }

                    Button(action: {
                        Task {
                            await appState.toggleGlassesConnection()
                        }
                    }) {
                        Text(appState.glassesState.isConnected ? "Αποσύνδεση" : "Σύνδεση Γυαλιών")
                            .foregroundColor(R0llingTheme.accentPurple)
                    }
                    .disabled(appState.glassesState.isConnectionAttemptInProgress)

                    if MetaDATStreamBridge.einaiLiveYlopoiimeno {
                        Toggle("Simulation Mode (Δοκιμή χωρίς γυαλιά)", isOn: $simulationMode)
                            .onChange(of: simulationMode) { _, val in
                                Task {
                                    await appState.setGlassesSimulationMode(enabled: val)
                                    simulationMode = appState.isSimulationMode
                                }
                            }
                    } else {
                        Label("SIMULATION ONLY", systemImage: "eyeglasses")
                            .font(.system(.caption, design: .monospaced).weight(.bold))
                            .foregroundColor(R0llingTheme.statusWarning)
                        Text("Το live Meta DAT bridge δεν είναι υλοποιημένο σε αυτό το build.")
                            .font(.caption)
                            .foregroundColor(R0llingTheme.textSecondary)
                    }
                }

                // Section 2: Rolling Buffer
                Section(header: Text("Κυκλικός Buffer (Rolling Buffer)")) {
                    Picker("Διάρκεια Buffer", selection: $bufferDurationSelection) {
                        Text("5 Δευτερόλεπτα").tag(5.0)
                        Text("10 Δευτερόλεπτα").tag(10.0)
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    .disabled(appState.isStreaming)
                    .onChange(of: bufferDurationSelection) { _, selectedSeconds in
                        Task {
                            await appState.glassesAdapter.setBufferTargetSeconds(selectedSeconds)
                        }
                    }

                    Text(appState.isStreaming
                         ? "Η επιλογή εφαρμόζεται αφού σταματήσει η τρέχουσα ροή."
                         : "Η διάρκεια εφαρμόζεται στην επόμενη ροή γυαλιών.")
                        .font(.caption)
                        .foregroundColor(R0llingTheme.textSecondary)

                    HStack {
                        Text("Τρέχων Buffer:")
                        Spacer()
                        Text(String(format: "%.1fs διαθέσιμα", appState.bufferDuration))
                            .foregroundColor(R0llingTheme.bevelCyan)
                    }
                }

                // Voice notes (DECISIONS §1: text is the primary record; original audio is optional)
                Section(header: Text("Φωνητικές σημειώσεις")) {
                    Toggle("Αποθήκευση αρχικού ήχου (.m4a)", isOn: $keepsVoiceNoteAudio)
                        .tint(R0llingTheme.accentPurple)
                    Text("Το κείμενο της υπαγόρευσης παραμένει η κύρια εγγραφή. Όταν είναι ενεργό, ο ήχος της υπαγόρευσης αποθηκεύεται τοπικά ως συνημμένο της ίδιας σημείωσης· ισχύει από την επόμενη υπαγόρευση.")
                        .font(.caption)
                        .foregroundColor(R0llingTheme.textSecondary)
                }

                // Section 3: AI Configuration
                Section(header: Text("Πάροχος Τεχνητής Νοημοσύνης (AI)")) {
                    Picker("Ενεργός Πάροχος", selection: $selectedAIProvider) {
                        Text("Direct AI API").tag(AIProviderType.directAPI)
                        Text("Hermes (Home PC)").tag(AIProviderType.hermes)
                    }
                    .pickerStyle(SegmentedPickerStyle())


                    if selectedAIProvider == .directAPI {
                        TextField("Base URL", text: $directEndpointURL)
                        TextField("Model Name", text: $directModelName)
                        SecureField("API Key", text: $directAPIKey)
                        if hasDirectAPIKey {
                            Button("Αφαίρεση αποθηκευμένου API key", role: .destructive) {
                                requestCredentialRemoval(
                                    key: directAPIKeychainKey,
                                    label: "Direct AI API key"
                                )
                            }
                        }
                    } else {
                        TextField("Hermes Gateway URL (Home PC)", text: $hermesEndpointURL)
                        SecureField("Hermes Bearer Token", text: $hermesToken)
                        if hasHermesToken {
                            Button("Αφαίρεση αποθηκευμένου Hermes token", role: .destructive) {
                                requestCredentialRemoval(
                                    key: hermesTokenKeychainKey,
                                    label: "Hermes token"
                                )
                            }
                        }
                    }

                    Toggle("Ημερολόγιο στο chat AI", isOn: $includeJournal)
                    Toggle("Agent memory στο chat AI", isOn: $includeMemory)
                    Toggle("Τοποθεσία σημειώσεων στο context", isOn: $includeLocation)
                    Stepper("Έως \(contextLimit) καταγραφές", value: $contextLimit, in: 0...5)
                    Text("Κάθε ερώτηση αποστέλλεται στον επιλεγμένο πάροχο. Το ημερολόγιο και η Agent memory προστίθενται στο chat μόνο όταν ενεργοποιηθούν εδώ. Η τοποθεσία περιλαμβάνεται μόνο για σημειώσεις στις οποίες έχεις προσθέσει όνομα τοποθεσίας. Οι ενέργειες σύνοψης και ανάκλησης αποστέλλουν τις αντίστοιχες καταγραφές.")
                        .font(.caption)

                    Button("Αποθήκευση Ρυθμίσεων AI") {
                        let newSettings = AISettings(
                            activeProvider: selectedAIProvider,
                            directAPIBaseURL: directEndpointURL,
                            directAPIModel: directModelName,
                            directAPIKeyKeychainKey: directAPIKeychainKey,
                            hermesBaseURL: hermesEndpointURL,
                            hermesTokenKeychainKey: hermesTokenKeychainKey,
                            includeJournalInChat: includeJournal,
                            includeAgentMemoryInChat: includeMemory,
                            includeLocationInContext: includeLocation,
                            maxContextEntries: contextLimit
                        )
                        Task {
                            do {
                                try await appState.aiRouter.validateEndpointForSaving(
                                    provider: selectedAIProvider,
                                    directBaseURL: directEndpointURL,
                                    hermesBaseURL: hermesEndpointURL
                                )
                            } catch {
                                appState.showToast("Μη έγκυρο AI URL: \(error.localizedDescription)")
                                return
                            }
                            do {
                                if !directAPIKey.isEmpty {
                                    try await appState.aiRouter.storeSecret(
                                        value: directAPIKey,
                                        forKey: newSettings.directAPIKeyKeychainKey
                                    )
                                }
                                if !hermesToken.isEmpty {
                                    try await appState.aiRouter.storeSecret(
                                        value: hermesToken,
                                        forKey: newSettings.hermesTokenKeychainKey
                                    )
                                }
                                await appState.aiRouter.updateSettings(newSettings)
                                appState.activeProvider = newSettings.activeProvider
                                directAPIKey = ""
                                hermesToken = ""
                                hasDirectAPIKey = await appState.aiRouter.hasSecret(
                                    forKey: newSettings.directAPIKeyKeychainKey
                                )
                                hasHermesToken = await appState.aiRouter.hasSecret(
                                    forKey: newSettings.hermesTokenKeychainKey
                                )
                                appState.showToast("Οι ρυθμίσεις AI αποθηκεύτηκαν.")
                            } catch {
                                appState.showToast("Αποτυχία αποθήκευσης credentials: \(error.localizedDescription)")
                            }
                        }
                    }
                    .foregroundColor(R0llingTheme.accentPurple)
                }

                // Section 3b: Capture Gateway (Vision Bridge) — P5-T2 unified store.
                // Reads/writes CaptureConfigStore ONLY (one store, not two); the
                // legacy Vision Bridge UserDefaults layout is migrated once on load.
                Section(header: Text("Capture Gateway (Vision Bridge)")) {
                    TextField("Gateway Host", text: $captureGatewayHost)
                    TextField("Gateway Port", text: $captureGatewayPortText)
                    SecureField("Channel Token", text: $captureChannelToken)
                    Text(hasCaptureToken
                         ? "Το token είναι αποθηκευμένο ασφαλή (Keychain). Άδειασε το πεδίο για να διατηρηθεί το αποθηκευμένο token."
                         : "Το token αποθηκεύεται μόνο στο Keychain (ποτέ σε αρχεία ρυθμίσεων). Χρησιμοποίησε το pairing ή εισήγαγε το channel token χειροκίνητα.")
                        .font(.caption)
                        .foregroundColor(R0llingTheme.textSecondary)

                    Button("Αποθήκευση Ρυθμίσεων Capture") {
                        saveCaptureGatewaySettings()
                    }
                    .foregroundColor(R0llingTheme.accentPurple)
                }

                // Section 4: Obsidian Vault (A08 Files picker + A09 conflict UI)
                Section(header: Text("Obsidian Vault")) {
                    Text(appState.obsidianVaultDisplayPath)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(R0llingTheme.textSecondary)
                        .lineLimit(3)

                    if appState.isObsidianVaultWatcherActive {
                        Label("Παρακολούθηση δραστηριότητας φακέλου ενεργή", systemImage: "eye")
                            .font(.caption)
                            .foregroundColor(R0llingTheme.statusSuccess)
                        if appState.obsidianVaultChangeDetected {
                            Text("Εντοπίστηκε αλλαγή στον φάκελο. Η εισαγωγή και ο συγχρονισμός παραμένουν χειροκίνητα.")
                                .font(.caption)
                                .foregroundColor(R0llingTheme.textSecondary)
                        }
                    } else if let watcherError = appState.obsidianVaultWatcherError {
                        Label("Η παρακολούθηση δεν είναι διαθέσιμη", systemImage: "eye.slash")
                            .font(.caption)
                            .foregroundColor(R0llingTheme.statusError)
                        Text(watcherError)
                            .font(.caption2)
                            .foregroundColor(R0llingTheme.textSecondary)
                    }

                    Button("Επιλογή Vault (Files / iCloud)") {
                        deixeiEpilogiVault = true
                    }
                    .foregroundColor(R0llingTheme.bevelCyan)

                    Button("Επαναφορά τοπικού Vault") {
                        Task {
                            await appState.epanekkinisi_proepilegmenou_obsidian_vault()
                        }
                    }
                    .foregroundColor(R0llingTheme.textSecondary)

                    Button("Εξαγωγή Όλων στο Obsidian Τώρα") {
                        Task {
                            // CQ-P0-002: fail-closed toast μέσω AppState helper.
                            guard let r = await appState.exportBatchToObsidian() else { return }
                            if r.conflictsDetected.isEmpty {
                                appState.showToast("Εξήχθησαν \(r.exportedFilesCount) αρχεία στο Obsidian.")
                            } else {
                                appState.showToast(
                                    "Export: \(r.exportedFilesCount) OK, \(r.conflictsDetected.count) conflicts (sidecar)."
                                )
                            }
                        }
                    }
                    .foregroundColor(R0llingTheme.accentPurple)

                    if !appState.teleutaiaObsidianConflicts.isEmpty {
                        Text("Conflicts:")
                            .font(.system(size: 12, weight: .semibold))
                        ForEach(appState.teleutaiaObsidianConflicts, id: \.self) { path in
                            Text("• \(path)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(R0llingTheme.statusError)
                        }
                    }
                }

                // Section 5: Backup & Restore (A15)
                Section(header: Text("Αντίγραφα Ασφαλείας (Backup)")) {
                    Text("Το bundle περιέχει μη κρυπτογραφημένο JSON, media και Agent memory. Φύλαξέ το σε προστατευμένη τοποθεσία.")
                        .font(.caption)
                    Button("Εξαγωγή backup σε Files…") {
                        Task {
                            await appState.dimiourgia_backup_bundle()
                        }
                    }
                    .foregroundColor(R0llingTheme.accentPurple)

                    Button("Επαναφορά από Backup Bundle…") {
                        deixeiEpilogiBackup = true
                    }
                    .foregroundColor(R0llingTheme.bevelCyan)
                }

                // Section 6: App Info
                Section(header: Text("Πληροφορίες")) {
                    HStack {
                        Text("Έκδοση:")
                        Spacer()
                        Text("R0lling 1.0.0 (Build 2026.10)")
                            .foregroundColor(R0llingTheme.textSecondary)
                    }
                    HStack {
                        Text("Αρχιτεκτονική:")
                        Spacer()
                        Text("Swift 5 mode / iOS 17.2+")
                            .foregroundColor(R0llingTheme.textSecondary)
                    }
                }
            }
            .r0llingFormSurface()
            .navigationTitle("Ρυθμίσεις")
            .confirmationDialog(
                "Να αφαιρεθεί το αποθηκευμένο \(credentialRemovalLabel);",
                isPresented: $showCredentialRemovalConfirmation,
                titleVisibility: .visible
            ) {
                Button("Αφαίρεση credential", role: .destructive) {
                    guard let key = credentialRemovalKey else { return }
                    Task {
                        do {
                            try await appState.aiRouter.deleteSecret(forKey: key)
                            if key == directAPIKeychainKey {
                                hasDirectAPIKey = false
                            } else if key == hermesTokenKeychainKey {
                                hasHermesToken = false
                            }
                            appState.showToast("Το αποθηκευμένο credential αφαιρέθηκε.")
                        } catch {
                            appState.showToast("Αποτυχία αφαίρεσης credential: \(error.localizedDescription)")
                        }
                    }
                }
                Button("Άκυρο", role: .cancel) {}
            }
            #if canImport(UIKit)
            .onChange(of: appState.pendingBackupExportURL) { _, backupURL in
                emfaniseEksagogiBackup = backupURL != nil
            }
            .sheet(isPresented: $emfaniseEksagogiBackup) {
                if let backupURL = appState.pendingBackupExportURL {
                    BackupBundleExportPicker(bundleURL: backupURL) { didExport in
                        appState.finishBackupExport(didExport: didExport)
                        emfaniseEksagogiBackup = false
                    }
                    .ignoresSafeArea()
                }
            }
            #endif
            .task {
                let settings = await appState.aiRouter.currentSettings()
                selectedAIProvider = settings.activeProvider
                directEndpointURL = settings.directAPIBaseURL
                directModelName = settings.directAPIModel
                directAPIKeychainKey = settings.directAPIKeyKeychainKey
                hermesEndpointURL = settings.hermesBaseURL
                hermesTokenKeychainKey = settings.hermesTokenKeychainKey
                includeJournal = settings.includeJournalInChat
                includeMemory = settings.includeAgentMemoryInChat
                includeLocation = settings.includeLocationInContext
                contextLimit = max(0, min(5, settings.maxContextEntries))
                simulationMode = await appState.glassesAdapter.isSimulationMode
                await appState.glassesAdapter.setBufferTargetSeconds(bufferDurationSelection)
                hasDirectAPIKey = await appState.aiRouter.hasSecret(forKey: settings.directAPIKeyKeychainKey)
                hasHermesToken = await appState.aiRouter.hasSecret(forKey: settings.hermesTokenKeychainKey)
                // P5-T2: load the unified capture-gateway settings (runs the
                // idempotent legacy migration on first access). The token field
                // is intentionally NOT pre-filled — secrets are never displayed.
                let captureConfig = captureStore.load()
                captureGatewayHost = captureConfig.gatewayHost
                captureGatewayPortText = String(captureConfig.gatewayPort)
                hasCaptureToken = !captureConfig.channelToken.isEmpty
            }
            .fileImporter(
                isPresented: $deixeiEpilogiVault,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    Task {
                        await appState.efarmogi_epilogis_obsidian_vault(url)
                    }
                case .failure(let error):
                    appState.showToast("Επιλογή vault απέτυχε: \(error.localizedDescription)")
                }
            }
            .fileImporter(
                isPresented: $deixeiEpilogiBackup,
                allowedContentTypes: [.folder, .r0llingBackupBundle],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    Task {
                        await appState.epanafora_apo_backup_bundle(url)
                    }
                case .failure(let error):
                    appState.showToast(AppErrorTaxonomy.minimaXristi(gia: error))
                }
            }
        }
    }

    private func requestCredentialRemoval(key: String, label: String) {
        credentialRemovalKey = key
        credentialRemovalLabel = label
        showCredentialRemovalConfirmation = true
    }

    /// P5-T2: persists capture-gateway settings through the ONE unified store
    /// (CaptureConfigStore). Validates host/port up front — the store's strict
    /// save throws on invalid URLs (rejected, never persisted). An empty token
    /// field preserves the stored token (load-then-modify); a non-empty field
    /// replaces it. The token travels only through the store's Keychain seam.
    private func saveCaptureGatewaySettings() {
        let trimmedPort = captureGatewayPortText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let port = Int(trimmedPort), (1...65535).contains(port) else {
            appState.showToast("Μη έγκυρος αριθμός θύρας (1–65535).")
            return
        }
        do {
            var config = captureStore.load() // preserves stored token + non-editable fields
            config.gatewayHost = captureGatewayHost
            config.gatewayPort = port
            if !captureChannelToken.isEmpty {
                config.channelToken = captureChannelToken
            }
            try captureStore.save(config)
            captureChannelToken = ""
            hasCaptureToken = !config.channelToken.isEmpty
            appState.showToast("Οι ρυθμίσεις capture αποθηκεύτηκαν.")
        } catch {
            appState.showToast("Μη έγκυρο gateway: \(error.localizedDescription)")
        }
    }
}
