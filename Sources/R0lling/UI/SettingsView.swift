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
    // UD-2 (F-P10T5-06): the ported RayBanInstructionsView setup-instructions sheet,
    // presented from the §1 Meta Glasses Gen 2 section.
    @State private var emfaniseOdigiesSyndeisis: Bool = false

    // P5-T2: Capture Gateway settings — ONE unified store (CaptureConfigStore);
    // no second settings persistence. Token is Keychain-only via the store's
    // secrets seam and is never displayed or pre-filled.
    @State private var captureStore = CaptureConfigStore()
    @State private var captureGatewayHost: String = ""
    @State private var captureGatewayPortText: String = ""
    @State private var captureChannelToken: String = ""
    @State private var hasCaptureToken: Bool = false
    // P6-T2: consolidated capture settings — the SAME ONE store as above (no second
    // persistence). Sliders/pickers/toggles bind to this state; the section's save
    // button validates + persists everything through CaptureConfigStore.save(_:)
    // (strict gateway validation in the store; form ranges via CaptureSettingsForm).
    @State private var captureUseHTTPS: Bool = false
    @State private var captureModelProfile: String = "qwen4-fast"
    @State private var captureFrameInterval: Double = 1.0
    @State private var captureJPEGQuality: Double = 0.72
    @State private var capturePauseThreshold: Double = 1.4
    @State private var captureUseLocalServerSTT: Bool = true
    @State private var captureSTTLocale: String = "el-GR"
    @State private var captureTTSMode: String = "chatterbox"
    // P6-T2: Vision Modes built-in visibility. ModeManager persists to UserDefaults
    // immediately (oracle parity); the assistant session loads the same keys on its
    // next init — live cross-instance sync is app-lifetime territory (P7-T1 handoff).
    @State private var modeManager: ModeManager?
    @State private var hiddenBuiltInModeIDs: Set<String> = []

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
                            // F-P10T5-01 (UD-3): the legacy 0x7068E8 purple measured
                            // 3.92:1 on the card surface #1C1C1E (< 4.5:1); accentLavender
                            // measures 7.21:1 on the same card (P10-T5 row 8 + UD-3 fresh
                            // re-measurement). Site-level fix — the shared token is untouched.
                            .foregroundColor(R0llingTheme.accentLavender)
                    }
                    .disabled(appState.glassesState.isConnectionAttemptInProgress)

                    // UD-2 (F-P10T5-06): setup-instructions entry point — the ported
                    // RayBanInstructionsView sheet (oracle vision-bridge SettingsView.swift:937+).
                    Button(action: {
                        emfaniseOdigiesSyndeisis = true
                    }) {
                        Text("Οδηγίες σύνδεσης")
                            .foregroundColor(R0llingTheme.accentLavender) // F-P10T5-01 precedent: 7.21:1 on card
                    }

                    // DAT maintenance handoff: opens Meta AI's glasses DAT app update screen
                    // (Wearables.openDATGlassesAppUpdate()). Required when the glasses report
                    // `datAppOnTheGlassesUpdateRequired` before a camera stream can start.
                    Button(action: {
                        Task {
                            let opened = await appState.openGlassesAppUpdate()
                            if !opened {
                                appState.showToast("Η ενημέρωση DAT app απαιτεί iOS build με DAT και πραγματικά γυαλιά.")
                            }
                        }
                    }) {
                        Text("Ενημέρωση εφαρμογής γυαλιών DAT στο Meta AI")
                            .foregroundColor(R0llingTheme.accentLavender)
                    }
                    .disabled(appState.glassesState.isConnectionAttemptInProgress)

                    // BND-1: gate reads the CaptureKit-mediated availability (no direct MWDAT
                    // reference in R0lling). On DAT-linked builds the simulation toggle is
                    // shown (live opt-in via GlassesAdapterFactory); elsewhere "simulation only".
                    if GlassesAdapterFactory.isLiveGlassesAvailable {
                        // UD-1: full Greek (was «Simulation Mode (Δοκιμή χωρίς γυαλιά)»).
                        Toggle("Λειτουργία Προσομοίωσης (Δοκιμή χωρίς γυαλιά)", isOn: $simulationMode)
                            .onChange(of: simulationMode) { _, val in
                                Task {
                                    await appState.setGlassesSimulationMode(enabled: val)
                                    simulationMode = appState.isSimulationMode
                                }
                            }
                    } else {
                        Label("ΜΟΝΟ ΠΡΟΣΟΜΟΙΩΣΗ", systemImage: "eyeglasses") // UD-1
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
                        // F-P10T5-01 (UD-3): every other toggle in this form already tints
                        // lavender via r0llingFormSurface; the purple outlier is aligned.
                        .tint(R0llingTheme.accentLavender)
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
                    .foregroundColor(R0llingTheme.accentLavender) // F-P10T5-01 (UD-3): 3.92:1 → 7.21:1 on card #1C1C1E
                }

                // Section 3b: Capture Gateway (Vision Bridge) — P5-T2 unified store.
                // Reads/writes CaptureConfigStore ONLY (one store, not two); the
                // legacy Vision Bridge UserDefaults layout is migrated once on load.
                Section(header: Text("Capture Gateway (Vision Bridge)")) {
                    TextField("Gateway Host", text: $captureGatewayHost)
                    TextField("Gateway Port", text: $captureGatewayPortText)
                    // P6-T2: TLS toggle (oracle serverSection parity). Displayed state
                    // mirrors ClaudeConfig.effectiveUseTLS; enabling on the default port
                    // moves to 443, disabling on 443 moves back (CaptureSettingsForm).
                    Toggle(isOn: Binding(
                        get: {
                            CaptureSettingsForm.effectiveTLS(
                                useHTTPS: captureUseHTTPS,
                                port: Int(captureGatewayPortText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                                host: captureGatewayHost
                            )
                        },
                        set: { turningOn in
                            let currentPort = Int(captureGatewayPortText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                            let result = CaptureSettingsForm.tlsToggle(
                                useHTTPS: captureUseHTTPS,
                                port: currentPort,
                                turningOn: turningOn
                            )
                            captureUseHTTPS = result.useHTTPS
                            captureGatewayPortText = String(result.port)
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("HTTPS / Tailscale TLS")
                            Text(CaptureSettingsForm.effectiveTLS(
                                 useHTTPS: captureUseHTTPS,
                                 port: Int(captureGatewayPortText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                                 host: captureGatewayHost
                             )
                             ? "wss:// encrypted (4G/5G ready)"
                             : "ws:// local Wi-Fi")
                                .font(.caption)
                                .foregroundColor(R0llingTheme.textSecondary)
                        }
                    }
                    SecureField("Channel Token", text: $captureChannelToken)
                    Text(hasCaptureToken
                         ? "Το token είναι αποθηκευμένο ασφαλή (Keychain). Άδειασε το πεδίο για να διατηρηθεί το αποθηκευμένο token."
                         : "Το token αποθηκεύεται μόνο στο Keychain (ποτέ σε αρχεία ρυθμίσεων). Χρησιμοποίησε το pairing ή εισήγαγε το channel token χειροκίνητα.")
                        .font(.caption)
                        .foregroundColor(R0llingTheme.textSecondary)

                    Button("Αποθήκευση Ρυθμίσεων Capture") {
                        saveCaptureGatewaySettings()
                    }
                    .foregroundColor(R0llingTheme.accentLavender) // F-P10T5-01 (UD-3): 3.92:1 → 7.21:1 on card #1C1C1E
                    Text("Το ίδιο πλήκτρο αποθηκεύει και τις ρυθμίσεις μοντέλου, καρέ και φωνής παρακάτω.")
                        .font(.caption)
                        .foregroundColor(R0llingTheme.textSecondary)
                }

                // Section 3c: Local VLM model switcher (oracle modelSection parity —
                // config.modelProfile; applied on the next turn via syncRuntimeConfig).
                Section(header: Text("Μοντέλο Vision (Local VLM)")) {
                    Picker("Μοντέλο", selection: $captureModelProfile) {
                        ForEach(VisionModelOption.all) { option in
                            Text(option.label).tag(option.id)
                        }
                    }
                    Text("Εναλλαγή μοντέλου live (Qwen4 / Sage / DaisyRose). Η αλλαγή εφαρμόζεται στην επόμενη συνομιλία.")
                        .font(.caption)
                        .foregroundColor(R0llingTheme.textSecondary)
                }

                // Section 3d: frame rate/quality (oracle cameraSection sliders parity —
                // config.videoFrameInterval / config.videoJPEGQuality).
                Section(header: Text("Ροή Καρέ (Frames)")) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Διάστημα Καρέ")
                            Spacer()
                            Text(String(format: "%.1fs", captureFrameInterval))
                                .monospacedDigit()
                                .foregroundColor(R0llingTheme.textSecondary)
                        }
                        Slider(value: $captureFrameInterval, in: CaptureSettingsForm.frameIntervalRange, step: 0.5)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Ποιότητα JPEG")
                            Spacer()
                            Text("\(Int(captureJPEGQuality * 100))%")
                                .monospacedDigit()
                                .foregroundColor(R0llingTheme.textSecondary)
                        }
                        Slider(value: $captureJPEGQuality, in: CaptureSettingsForm.jpegQualityRange, step: 0.1)
                    }
                    Text("Ισορροπία απόδοσης/ποιότητας για τη ροή καρέ του assistant. Εφαρμόζεται με την αποθήκευση των ρυθμίσεων capture.")
                        .font(.caption)
                        .foregroundColor(R0llingTheme.textSecondary)
                }

                // Section 3e: Voice & Speech (oracle voiceSection parity —
                // config.speechPauseThreshold / useLocalServerSTT / sttLocale / ttsMode).
                Section(header: Text("Φωνή & Ομιλία (STT/TTS)")) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Κατώφλι Παύσης")
                            Spacer()
                            Text(String(format: "%.1fs", capturePauseThreshold))
                                .monospacedDigit()
                                .foregroundColor(R0llingTheme.textSecondary)
                        }
                        Slider(value: $capturePauseThreshold, in: CaptureSettingsForm.pauseThresholdRange, step: 0.2)
                    }

                    Toggle(isOn: $captureUseLocalServerSTT) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Local Server STT (Cohere 2)")
                            Text(captureUseLocalServerSTT
                                 ? "Ελληνικά + Αγγλικά στον Mac"
                                 : "Apple On-Device (\(captureSTTLocale))")
                                .font(.caption)
                                .foregroundColor(R0llingTheme.textSecondary)
                        }
                    }

                    if !captureUseLocalServerSTT {
                        Picker("Γλώσσα On-Device STT", selection: $captureSTTLocale) {
                            Text("Ελληνικά (el-GR)").tag("el-GR")
                            Text("English (en-US)").tag("en-US")
                        }
                    }

                    Picker("TTS Engine", selection: $captureTTSMode) {
                        Text("Chatterbox MLX (EL+EN)").tag("chatterbox")
                        Text("Apple Instant (EL+EN)").tag("ios")
                    }
                }

                // Section 3f: Vision Modes — built-in visibility toggles (oracle
                // modesSection parity; ModeManager-persisted). Custom-mode management
                // (AddCustomModeView) is deferred with written attribution — see the
                // P6-T2 evidence checklist (P8-T3).
                Section(header: Text("Modes (Εμφάνιση Built-in)")) {
                    ForEach(VisionMode.builtInModes) { mode in
                        Toggle(isOn: Binding(
                            get: { !hiddenBuiltInModeIDs.contains(mode.id) },
                            set: { _ in toggleBuiltInModeVisibility(mode.id) }
                        )) {
                            HStack(spacing: 8) {
                                Image(systemName: mode.icon)
                                    .foregroundColor(mode.swiftColor)
                                Text(mode.name)
                            }
                        }
                        .accessibilityLabel("Εμφάνιση mode \(mode.name)")
                    }
                    Text("Τα built-in modes εμφανίζονται ή κρύβονται στον quick selector του assistant.")
                        .font(.caption)
                        .foregroundColor(R0llingTheme.textSecondary)
                }

                // Section 4: Obsidian Vault (A08 Files picker + A09 conflict UI)
                Section(header: Text("Obsidian Vault")) {
                    Text(appState.obsidianVaultDisplayPath)
                        // F-P10T5-03 (UD-3): semantic style, monospaced identity kept.
                        .font(.caption.monospaced())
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
                    .foregroundColor(R0llingTheme.accentLavender) // F-P10T5-01 (UD-3): 3.92:1 → 7.21:1 on card #1C1C1E

                    if !appState.teleutaiaObsidianConflicts.isEmpty {
                        Text("Conflicts:")
                            .font(.caption.weight(.semibold)) // F-P10T5-03 (UD-3)
                        ForEach(appState.teleutaiaObsidianConflicts, id: \.self) { path in
                            Text("• \(path)")
                                .font(.caption2.monospaced()) // F-P10T5-03 (UD-3)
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
                    .foregroundColor(R0llingTheme.accentLavender) // F-P10T5-01 (UD-3): 3.92:1 → 7.21:1 on card #1C1C1E

                    Button("Επαναφορά από Backup Bundle…") {
                        deixeiEpilogiBackup = true
                    }
                    .foregroundColor(R0llingTheme.bevelCyan)
                }

                // Section 6: Diagnostics & Telemetry
                Section(header: Text("Διαγνωστικά & Τηλεμετρία")) {
                    NavigationLink(destination: TelemetryDashboardView()) {
                        Label("Πίνακας Τηλεμετρίας & Logs", systemImage: "waveform.path.ecg")
                            .foregroundColor(R0llingTheme.accentLavender)
                    }
                }

                // Section 7: App Info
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
            // UD-2: the setup-instructions sheet (pure SwiftUI — no UIKit guard needed;
            // same Form-level attachment pattern as the backup-export sheet below).
            .sheet(isPresented: $emfaniseOdigiesSyndeisis) {
                RayBanInstructionsView()
            }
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
                // P6-T2: consolidated capture settings load. Numeric fields are
                // clamped to the oracle slider ranges (a stored out-of-range value
                // normalizes on display; the save seam still rejects invalid values).
                captureUseHTTPS = captureConfig.useHTTPS
                captureModelProfile = captureConfig.modelProfile
                captureFrameInterval = min(max(captureConfig.videoFrameInterval, CaptureSettingsForm.frameIntervalRange.lowerBound), CaptureSettingsForm.frameIntervalRange.upperBound)
                captureJPEGQuality = min(max(captureConfig.videoJPEGQuality, CaptureSettingsForm.jpegQualityRange.lowerBound), CaptureSettingsForm.jpegQualityRange.upperBound)
                capturePauseThreshold = min(max(captureConfig.speechPauseThreshold, CaptureSettingsForm.pauseThresholdRange.lowerBound), CaptureSettingsForm.pauseThresholdRange.upperBound)
                captureUseLocalServerSTT = captureConfig.useLocalServerSTT
                captureSTTLocale = captureConfig.sttLocale
                captureTTSMode = captureConfig.ttsMode
                if modeManager == nil {
                    modeManager = ModeManager()
                }
                hiddenBuiltInModeIDs = modeManager?.hiddenBuiltInModeIds ?? []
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
    /// (CaptureConfigStore). P6-T2 extends the same path to ALL consolidated
    /// capture settings (model profile, frame interval/quality, pause threshold,
    /// STT/TTS) — still ONE store, ONE save button. Validates host/port up front
    /// and form ranges via CaptureSettingsForm — the store's strict save throws on
    /// invalid gateways (rejected, never persisted). An empty token field preserves
    /// the stored token (load-then-modify); a non-empty field replaces it. The
    /// token travels only through the store's Keychain seam (R7).
    private func saveCaptureGatewaySettings() {
        let trimmedPort = captureGatewayPortText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let port = Int(trimmedPort), (1...65535).contains(port) else {
            appState.showToast("Μη έγκυρος αριθμός θύρας (1–65535).")
            return
        }
        var config = captureStore.load() // preserves stored token + non-editable fields
        config.gatewayHost = captureGatewayHost
        config.gatewayPort = port
        config.useHTTPS = captureUseHTTPS
        config.modelProfile = captureModelProfile
        config.videoFrameInterval = captureFrameInterval
        config.videoJPEGQuality = captureJPEGQuality
        config.speechPauseThreshold = capturePauseThreshold
        config.useLocalServerSTT = captureUseLocalServerSTT
        config.sttLocale = captureSTTLocale
        config.ttsMode = captureTTSMode
        if !captureChannelToken.isEmpty {
            config.channelToken = captureChannelToken
        }
        // P6-T2: form ranges/enums validated before the strict store save (the
        // store itself validates only the gateway). Rejection reasons are UI-safe.
        if let reason = CaptureSettingsForm.validationError(for: config) {
            appState.showToast(reason)
            return
        }
        do {
            try captureStore.save(config)
            captureChannelToken = ""
            hasCaptureToken = !config.channelToken.isEmpty
            appState.showToast("Οι ρυθμίσεις capture αποθηκεύτηκαν.")
        } catch {
            appState.showToast("Μη έγκυρο gateway: \(error.localizedDescription)")
        }
    }

    /// P6-T2: toggles built-in mode visibility through ModeManager (persists to
    /// UserDefaults immediately, mirroring the oracle's direct binding).
    private func toggleBuiltInModeVisibility(_ id: String) {
        modeManager?.toggleBuiltInModeVisibility(id: id)
        hiddenBuiltInModeIDs = modeManager?.hiddenBuiltInModeIds ?? []
    }
}

// MARK: - P6-T2 capture-settings form seam (pure, testable)

/// Pure validation/normalization for the consolidated capture-settings form
/// (internal — not public API; tested via @testable import R0lling in
/// CaptureSettingsIntegrationTests). Slider ranges mirror the Vision Bridge oracle
/// (cameraSection 0.5–5.0 / 0.1–1.0, voiceSection 0.6–3.0); rejection reasons are
/// UI-safe Greek strings and never contain secrets. Gateway host/port validation is
/// NOT duplicated here — the store's strict `save(_:)` owns it (CaptureGatewayPolicy).
enum CaptureSettingsForm {
    /// Oracle cameraSection slider: `Slider(value:, in: 0.5...5.0, step: 0.5)`.
    static let frameIntervalRange: ClosedRange<Double> = 0.5...5.0
    /// Oracle cameraSection slider: `Slider(value:, in: 0.1...1.0, step: 0.1)`.
    static let jpegQualityRange: ClosedRange<Double> = 0.1...1.0
    /// Oracle voiceSection slider: `Slider(value:, in: 0.6...3.0, step: 0.2)`.
    static let pauseThresholdRange: ClosedRange<Double> = 0.6...3.0
    /// Oracle voiceSection on-device STT language picker tags.
    static let sttLocales: [String] = ["el-GR", "en-US"]
    /// Oracle voiceSection TTS engine picker tags.
    static let ttsModes: [String] = ["chatterbox", "ios"]

    /// Returns a UI-safe rejection reason when any contract field is out of range
    /// or unknown, otherwise nil. Checks only the fields the store does not
    /// validate (gateway host/port stay with `CaptureConfigStore.save`).
    static func validationError(for config: ClaudeConfig) -> String? {
        guard frameIntervalRange.contains(config.videoFrameInterval) else {
            return "Το διάστημα καρέ πρέπει να είναι μεταξύ 0.5–5.0s."
        }
        guard jpegQualityRange.contains(config.videoJPEGQuality) else {
            return "Η ποιότητα JPEG πρέπει να είναι μεταξύ 10%–100%."
        }
        guard pauseThresholdRange.contains(config.speechPauseThreshold) else {
            return "Το κατώφλι παύσης πρέπει να είναι μεταξύ 0.6–3.0s."
        }
        guard sttLocales.contains(config.sttLocale) else {
            return "Η γλώσσα On-Device STT δεν είναι έγκυρη (el-GR / en-US)."
        }
        guard ttsModes.contains(config.ttsMode) else {
            return "Η επιλογή TTS engine δεν είναι έγκυρη (chatterbox / ios)."
        }
        guard VisionModelOption.all.contains(where: { $0.id == config.modelProfile }) else {
            return "Το προφίλ μοντέλου δεν είναι έγκυρο."
        }
        return nil
    }

    /// Oracle serverSection TLS-toggle behaviour: enabling TLS on the default port
    /// 18790 moves to 443; disabling on 443 moves back. Other ports are kept.
    static func tlsToggle(useHTTPS: Bool, port: Int, turningOn: Bool) -> (useHTTPS: Bool, port: Int) {
        var newPort = port
        if turningOn, port == 18790 { newPort = 443 }
        if !turningOn, port == 443 { newPort = 18790 }
        return (turningOn, newPort)
    }

    /// Mirrors `ClaudeConfig.effectiveUseTLS` (explicit flag, port 443, or a
    /// *.ts.net MagicDNS host) for the toggle's displayed state.
    static func effectiveTLS(useHTTPS: Bool, port: Int, host: String) -> Bool {
        useHTTPS
            || port == 443
            || host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasSuffix(".ts.net")
    }
}
