import Foundation
import Combine
import RollingCaptureKit

// P6-T1 (master plan §8): "Ενοποίηση του Vision Bridge UI μέσα στην εφαρμογή" — the
// assistant destination view-model and its injectable seams.
//
// Design contract:
//   - The SwiftUI view (CaptureAssistantView) stays THIN; every behavior pinned by the
//     TDD suite lives here and runs on macOS `swift test` through protocol-typed seams
//     + fakes (Tests/R0llingTests/CaptureAssistantViewTests.swift). The live session
//     conformer (CaptureAssistantLiveSession.swift) is #if-guarded and wired by
//     CaptureAssistantServiceFactory — nil on builds without the capture layer, where the
//     view-model surfaces an honest "session unavailable" message instead of faking state.
//   - Functionality oracle (R10 read-only): vision-bridge/ios/ClaudeVision/Views/
//     {ContentView,TranscriptView}.swift — mic routing (busy→interrupt, connected→
//     toggleListening, disconnected→connect), snap gating (!isConnected || isProcessing),
//     reset confirmation when the transcript is non-empty, banner priority (live
//     transcription > thinking status), honest battery/telemetry. Adapted to R0llingTheme
//     + the existing architecture — not verbatim copies.
//   - P4-T2 handoff: the live conformer injects HTTPBridgeSTTClient via
//     SpeechManager.configureServerSTT (server STT → Apple fallback activation point).
//   - P3-T3: device telemetry feeds the embedded GlassesTelemetryPanel; nil telemetry
//     renders honest no-data rows — never fabricated values (CQ-P0-006).

// MARK: - UD-1 Greek display names (capture UI display layer)

extension SessionState {
    /// UD-1: Greek display names for the capture UI status pill + a11y label. The RAW values
    /// stay English (CaptureKit-owned logic/test surface — `SessionState.rawValue` is pinned
    /// by the session suite); this is the display-layer translation only. Exhaustive switch:
    /// a new CaptureKit case becomes a compile error here (never a silent English fallback).
    var greekDisplayName: String {
        switch self {
        case .disconnected: return "Αποσυνδεδεμένη"
        case .idle: return "Έτοιμη"
        case .listening: return "Ακρόαση"
        case .thinking: return "Σκέφτεται"
        case .speaking: return "Μιλάει"
        }
    }
}

// MARK: - Snapshot value types

/// One transcript line rendered by the assistant transcript list. Tool calls are carried
/// as NAMES ONLY (the oracle bubble renders `tool.name`; AnyCodable results stay behind
/// the session boundary and never reach the UI state).
public struct CaptureAssistantTranscriptEntry: Identifiable, Equatable {
    public let id: UUID
    public let isUser: Bool
    public let text: String
    public let toolCallNames: [String]

    public init(id: UUID = UUID(), isUser: Bool, text: String, toolCallNames: [String] = []) {
        self.id = id
        self.isUser = isUser
        self.text = text
        self.toolCallNames = toolCallNames
    }

    /// P6-T4 (VoiceOver, WCAG 4.1.2): the combined transcript-bubble label — speaker + text,
    /// PLUS tool-call NAMES when present (the P6-T1 inline label dropped them, so VoiceOver
    /// users never heard which tools a turn invoked). Tool RESULTS stay behind the session
    /// boundary (names only, per this type's contract); the a11y label lists them all —
    /// the visual truncation to 2 chips is a space constraint, not an information one.
    public var accessibilityLabel: String {
        // UD-1: Greek speaker labels + tools prefix (glossary: Assistant→Βοηθός).
        let speaker = isUser ? "Εσύ" : "Βοηθός"
        guard !toolCallNames.isEmpty else { return "\(speaker): \(text)" }
        let tools = toolCallNames.joined(separator: ", ")
        // Avoid doubling terminal punctuation when the message already ends a sentence.
        let separator: String = [".", "!", "?"].contains(where: text.hasSuffix) ? " " : ". "
        return "\(speaker): \(text)\(separator)Χρησιμοποιημένα εργαλεία: \(tools)"
    }
}

/// The session-state slice the assistant UI renders. Mirrors the oracle's published
/// surface (isConnected/state/isProcessing/transcript/currentTranscription/thinkingStatus/
/// errorMessage/isMicArmed) adapted to R0lling's types; `SessionState` is reused verbatim
/// (pure, public, platform-agnostic) so status labels keep the tested raw values.
public struct CaptureAssistantSnapshot: Equatable {
    public var isConnected: Bool
    public var state: SessionState
    public var isProcessing: Bool
    public var transcript: [CaptureAssistantTranscriptEntry]
    public var liveTranscription: String
    public var statusMessage: String?
    public var errorMessage: String?
    public var isMicArmed: Bool
    /// True once the active frame source has produced at least one preview frame.
    public var hasPreviewFrames: Bool
    /// Human-readable active source label (FrameSourceType.rawValue, e.g. "Meta Ray-Ban").
    public var frameSourceLabel: String

    public init(
        isConnected: Bool = false,
        state: SessionState = .disconnected,
        isProcessing: Bool = false,
        transcript: [CaptureAssistantTranscriptEntry] = [],
        liveTranscription: String = "",
        statusMessage: String? = nil,
        errorMessage: String? = nil,
        isMicArmed: Bool = false,
        hasPreviewFrames: Bool = false,
        frameSourceLabel: String = ""
    ) {
        self.isConnected = isConnected
        self.state = state
        self.isProcessing = isProcessing
        self.transcript = transcript
        self.liveTranscription = liveTranscription
        self.statusMessage = statusMessage
        self.errorMessage = errorMessage
        self.isMicArmed = isMicArmed
        self.hasPreviewFrames = hasPreviewFrames
        self.frameSourceLabel = frameSourceLabel
    }
}

/// Glasses device state feeding the embedded P3-T3 telemetry panel. `isSimulationMode`
/// is AppState-owned (glassesAdapter.isSimulationMode) — AppState/** is NOT owned by
/// P6-T1, so the live provider documents an honest default and P7-T1 wires the real value.
public struct CaptureAssistantDeviceState: Equatable {
    public var telemetry: LiveGlassesTelemetry?
    public var isSimulationMode: Bool
    public var cameraPermissionStatus: DATPermissionStatus?

    public init(
        telemetry: LiveGlassesTelemetry? = nil,
        isSimulationMode: Bool = false,
        cameraPermissionStatus: DATPermissionStatus? = nil
    ) {
        self.telemetry = telemetry
        self.isSimulationMode = isSimulationMode
        self.cameraPermissionStatus = cameraPermissionStatus
    }
}

/// Full-width live status banner (oracle parity: waveform for live transcription,
/// sparkles for the thinking/tool status).
public struct CaptureAssistantStatusBanner: Equatable {
    public let icon: String
    public let text: String

    public init(icon: String, text: String) {
        self.icon = icon
        self.text = text
    }
}

/// What the preview region renders. The oracle shows the reconnect CTA only when
/// disconnected AND no error AND empty transcript; an error must never be masked by a CTA.
public enum CaptureAssistantPreviewPresentation: Equatable {
    case offlineReconnectCTA
    case waitingForFrames(String)
    case live
}

// MARK: - Injectable seams (protocol-typed; fakes in Tests/R0llingTests)

/// The assistant session seam. Production conformer: CaptureAssistantLiveSession (wraps
/// the tested RollingCaptureKit CaptureSessionViewModel + server-STT injection). Tests:
/// scriptable fakes. The snapshot handler MUST be invoked on the main actor (the live
/// conformer delivers via RunLoop.main; fakes call synchronously from @MainActor tests).
@MainActor
public protocol CaptureAssistantSessioning: AnyObject {
    /// Current session state (read once at view-model init; afterwards observe via handler).
    var snapshot: CaptureAssistantSnapshot { get }

    /// Register the snapshot observer. Called exactly once by the view-model init.
    func startObserving(handler: @escaping (CaptureAssistantSnapshot) -> Void)

    func connect() async
    func toggleListening()
    func interruptSpeaking()
    func snapHighRes() async
    func resetConversation() async

    /// Non-destructive peek of the latest preview frame JPEG (the session's own vision
    /// path keeps consuming frames separately — parity with the oracle's frame flow).
    func latestPreviewFrame() -> Data?
}

/// Glasses device-state seam for the embedded telemetry panel (battery/thermal/hinges/
/// donned + honest camera-permission state). Production conformer reads the DAT layer via
/// the P3-T1 LiveGlassesTransport surface; AppState-owned simulation mode is a P7-T1 handoff.
@MainActor
public protocol CaptureAssistantDeviceStateProviding: AnyObject {
    func currentDeviceState() -> CaptureAssistantDeviceState
}

// MARK: - View model

/// The assistant destination view-model. Owns the UI state machine (snapshot mirroring,
/// mic routing, snap gating, reset confirmation, error dismissal, mode picker, device
/// telemetry) and delegates session operations to the injected seam. @MainActor +
/// ObservableObject; the SwiftUI view only renders derived values and forwards intents.
@MainActor
public final class CaptureAssistantViewModel: ObservableObject {
    @Published public private(set) var snapshot: CaptureAssistantSnapshot
    @Published public private(set) var deviceState: CaptureAssistantDeviceState
    @Published public private(set) var activeMode: VisionMode
    @Published public private(set) var visibleModes: [VisionMode]
    @Published public private(set) var isResetConfirmationPresented = false
    @Published public private(set) var isErrorDismissed = false

    /// Honest structural notice when no session seam is configured (builds without the
    /// capture layer / macOS test host). Never nil for a wired session.
    @Published public private(set) var sessionUnavailableMessage: String?

    private let session: CaptureAssistantSessioning?
    private let deviceStateProvider: CaptureAssistantDeviceStateProviding?
    private let modeManager: ModeManager
    private var lastErrorMessage: String?
    /// P8-T3: live mirrors of the SHARED ModeManager (picker freshness — see init sinks).
    private var modeCancellables = Set<AnyCancellable>()
    /// F-P5T4-3 (P5-T4 G5 handoff): true while a connect() attempt is in flight, so the
    /// view-model never stacks a second connect. Overlapping connects beyond this window
    /// are superseded harmlessly by the transport's generation guard (P5-T4, pinned);
    /// full consolidation of applyPairingURL's double connect belongs to the Session owner.
    private var isConnectInFlight = false

    public init(
        session: CaptureAssistantSessioning? = nil,
        deviceStateProvider: CaptureAssistantDeviceStateProviding? = nil,
        modeManager: ModeManager = ModeManager()
    ) {
        self.session = session
        self.deviceStateProvider = deviceStateProvider
        self.modeManager = modeManager
        self.snapshot = session?.snapshot ?? CaptureAssistantSnapshot()
        self.deviceState = deviceStateProvider?.currentDeviceState() ?? CaptureAssistantDeviceState()
        self.activeMode = modeManager.activeMode
        self.visibleModes = modeManager.visibleModes
        // UD-1: Greek honest notice (glossary consistency: capture session → συνεδρία σύλληψης).
        self.sessionUnavailableMessage = session == nil
            ? "Η συνομιλία του βοηθού δεν είναι διαθέσιμη σε αυτό το περιβάλλον — δεν έχει ρυθμιστεί συνεδρία σύλληψης."
            : nil
        session?.startObserving { [weak self] pushed in
            // Seam contract: the handler is invoked on the main actor (live conformer:
            // RunLoop.main; fakes: synchronous @MainActor test context).
            MainActor.assumeIsolated { self?.apply(pushed) }
        }

        // P8-T3 (d): the picker mirrors the SHARED ModeManager live — visibility
        // toggles, custom-mode add/edit/delete and active-mode changes take effect
        // without a relaunch (the stale init-time copy hid them until next init).
        // ModeManager is @MainActor, so every mutation lands on the main thread;
        // assumeIsolated matches the session-handler pattern above. @Published emits
        // in willSet: each sink uses its OWN emitted value and reads only the
        // counterpart property, which no single ModeManager operation changes at the
        // same time (add/update/delete → allModes only; toggle → hidden ids only;
        // setActiveMode → active mode only).
        modeManager.$allModes
            .sink { [weak self] modes in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.syncVisibleModes(allModes: modes, hiddenIds: self.modeManager.hiddenBuiltInModeIds)
                }
            }
            .store(in: &modeCancellables)
        modeManager.$hiddenBuiltInModeIds
            .sink { [weak self] hiddenIds in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.syncVisibleModes(allModes: self.modeManager.allModes, hiddenIds: hiddenIds)
                }
            }
            .store(in: &modeCancellables)
        modeManager.$activeMode
            .sink { [weak self] mode in
                MainActor.assumeIsolated { self?.activeMode = mode }
            }
            .store(in: &modeCancellables)
    }

    /// P8-T3: recomputes the picker list from explicit inputs (never re-reads a
    /// property that is mid-update — see the willSet note in init).
    private func syncVisibleModes(allModes: [VisionMode], hiddenIds: Set<String>) {
        visibleModes = allModes.filter { mode in
            !mode.isBuiltIn || !hiddenIds.contains(mode.id)
        }
    }

    private func apply(_ newSnapshot: CaptureAssistantSnapshot) {
        // A NEW error is always visible; the SAME re-pushed error must not resurrect a
        // dismissed banner (dismiss is per-error-occurrence, never per-value).
        if newSnapshot.errorMessage != lastErrorMessage {
            isErrorDismissed = false
        }
        lastErrorMessage = newSnapshot.errorMessage
        snapshot = newSnapshot
    }

    // MARK: Derived state (rendered by the thin view; pinned by tests)

    /// Oracle parity: the mic is "busy" while speaking or processing a turn.
    public var isBusy: Bool { snapshot.isProcessing || snapshot.state == .speaking }

    /// Oracle parity: snap is disabled when disconnected or while processing.
    public var isSnapEnabled: Bool { snapshot.isConnected && !snapshot.isProcessing }

    public var batteryPercent: Int? { deviceState.telemetry?.batteryPercent }

    public var thermalWarningText: String? { deviceState.telemetry?.thermalWarning }

    public var previewPresentation: CaptureAssistantPreviewPresentation {
        if !snapshot.isConnected && snapshot.errorMessage == nil && snapshot.transcript.isEmpty {
            return .offlineReconnectCTA
        }
        if snapshot.isConnected && snapshot.hasPreviewFrames {
            return .live
        }
        let label = snapshot.frameSourceLabel.isEmpty ? snapshot.state.rawValue : snapshot.frameSourceLabel
        return .waitingForFrames(label)
    }

    /// Oracle parity: live transcription wins over the thinking/tool status banner.
    public var activeStatusBanner: CaptureAssistantStatusBanner? {
        if !snapshot.liveTranscription.isEmpty {
            return CaptureAssistantStatusBanner(icon: "waveform", text: snapshot.liveTranscription)
        }
        if let status = snapshot.statusMessage, !status.isEmpty {
            return CaptureAssistantStatusBanner(icon: "sparkles", text: status)
        }
        return nil
    }

    public var isErrorBannerVisible: Bool {
        guard snapshot.errorMessage != nil else { return false }
        return !isErrorDismissed
    }

    // MARK: Mic derived strings (oracle semantics, R0lling-adapted copy)

    public var micButtonIcon: String {
        if snapshot.isProcessing { return "stop.fill" }
        if !snapshot.isConnected { return "wifi.slash" }
        switch snapshot.state {
        case .listening: return "mic.fill"
        case .speaking: return "stop.fill"
        default: return snapshot.isMicArmed ? "mic.fill" : "mic.slash.fill"
        }
    }

    /// UD-1: Greek status captions (glossary refinements documented in the evidence README:
    /// AUTO-MIC→ΑΥΤΟΜΑΤΟ compact form, ARMED→ΕΝΕΡΓΟ — armed = active listening).
    public var micStatusCaption: String {
        if !snapshot.isConnected { return "Επανασύνδεση" }
        if snapshot.state == .listening { return "ΖΩΝΤΑΝΑ" }
        if snapshot.isProcessing { return snapshot.isMicArmed ? "ΑΥΤΟΜΑΤΟ" : "Ακύρωση" }
        if snapshot.state == .speaking { return snapshot.isMicArmed ? "ΑΥΤΟΜΑΤΟ" : "Διακοπή" }
        return snapshot.isMicArmed ? "ΕΝΕΡΓΟ" : "Σε σίγαση"
    }

    public var micAccessibilityLabel: String {
        if !snapshot.isConnected { return "Επανασύνδεση στη γέφυρα του βοηθού" }
        if snapshot.state == .speaking || snapshot.isProcessing { return "Διακοπή απάντησης βοηθού" }
        return snapshot.isMicArmed ? "Σίγαση μικροφώνου" : "Έναρξη ακρόασης"
    }

    public var micAccessibilityHint: String {
        if snapshot.state == .speaking || snapshot.isProcessing {
            return "Διακόπτει την τρέχουσα απάντηση ή εκτέλεση εργαλείου"
        }
        return snapshot.isMicArmed
            ? "Απενεργοποιεί τη συνεχή ακρόαση με ελεύθερα χέρια"
            : "Ενεργοποιεί το μικρόφωνο για φωνητικές εντολές"
    }

    /// Oracle parity: honest combined label (connection, source, glasses battery when known).
    /// UD-1: Greek glossary strings; the spelled-out battery style is kept for VoiceOver.
    /// Frame-source values stay product names (Meta Ray-Ban / iPhone Camera — CaptureKit data).
    public var connectionAccessibilityLabel: String {
        var parts = [snapshot.isConnected ? "Η γέφυρα είναι συνδεδεμένη" : "Η γέφυρα αποσυνδέθηκε"]
        if !snapshot.frameSourceLabel.isEmpty {
            parts.append("Πηγή \(snapshot.frameSourceLabel)")
        }
        if let battery = batteryPercent {
            parts.append("Μπαταρία γυαλιών \(battery) τοις εκατό")
        }
        return parts.joined(separator: ", ")
    }

    // MARK: P6-T4 accessibility derived strings (WCAG 4.1.2 names for every contract element)
    //
    // The thin view renders these (P6-T1 pattern: the view-model owns derived UI strings,
    // the view only forwards intents) so macOS tests can pin them without UIKit. The P6-T1
    // G4e table's inline view strings move here verbatim — same VoiceOver output, now
    // testable; identifiers/hints/traits stay with the view (source-contract pinned).

    /// Session-state pill (combined element): «Κατάσταση συνεδρίας: <Αποσυνδεδεμένη/Έτοιμη/…>»
    /// (UD-1: Greek prefix + the display-layer state names above; raw values stay CaptureKit data).
    public var sessionStateAccessibilityLabel: String {
        "Κατάσταση συνεδρίας: \(snapshot.state.greekDisplayName)"
    }

    /// Mode-picker pill label; the view adds the .isSelected trait for the active mode.
    /// UD-1: localized label FORMAT («Λειτουργία X»); mode names stay CaptureKit/user data.
    public func modeAccessibilityLabel(_ mode: VisionMode) -> String {
        "Λειτουργία \(mode.name)"
    }

    /// Status banner label (P6-T1 table #6): waveform icon → live transcription,
    /// sparkles icon → assistant status. Nil when no banner is rendered.
    public var statusBannerAccessibilityLabel: String? {
        guard let banner = activeStatusBanner else { return nil }
        return banner.icon == "waveform" ? "Ζωντανή μεταγραφή" : "Κατάσταση βοηθού"
    }

    /// Status banner value = the banner text (VoiceOver reads label + value).
    public var statusBannerAccessibilityValue: String? { activeStatusBanner?.text }

    /// Offline reconnect CTA (preview region, contract element 1). UD-1 glossary string.
    public var reconnectCTAAccessibilityLabel: String { "Επανασύνδεση στη γέφυρα του βοηθού" }

    /// HD Snap button (contract element 6); the view applies .disabled when gated.
    /// UD-1 glossary string (HD kept — protocol/quality term, as in the glossary itself).
    public var snapAccessibilityLabel: String { "Σύλληψη φωτογραφίας HD" }
    public var snapAccessibilityHint: String {
        "Παίρνει μια φωτογραφία υψηλής ανάλυσης και ζητάει από τον βοηθό να τη διαβάσει ή να την περιγράψει."
    }

    /// Reset button (oracle reset lifecycle; confirmation dialog is system-provided). UD-1.
    public var resetAccessibilityLabel: String { "Επαναφορά συνομιλίας" }
    public var resetAccessibilityHint: String {
        "Διαγράφει τη μεταγραφή και ξεκινά νέα συνομιλία με τον βοηθό."
    }

    /// Error-banner dismiss button (dismiss-until-new-error lifecycle). UD-1 glossary string.
    public var errorDismissAccessibilityLabel: String { "Απόρριψη σφάλματος" }

    /// Journal assistant tools button (R8/D4 reachability route to AssistantView). UD-1.
    public var journalToolsAccessibilityLabel: String { "Εργαλεία βοηθού ημερολογίου" }
    public var journalToolsAccessibilityHint: String {
        "Ανοίγει τον βοηθό AI του ημερολογίου με το παιχνίδι παρατήρησης και τον έλεγχο γευμάτων."
    }

    // MARK: Intents (forwarded to the seam; guarded — never invent state)

    /// Oracle mic routing: busy → interrupt; connected → toggle listening; else connect.
    /// F-P5T4-3: a second tap while a connect is in flight is a no-op (never stacked).
    public func toggleMic() async {
        guard let session else { return }
        if isBusy {
            session.interruptSpeaking()
        } else if snapshot.isConnected {
            session.toggleListening()
        } else {
            guard !isConnectInFlight else { return }
            isConnectInFlight = true
            await session.connect()
            isConnectInFlight = false
        }
    }

    /// Guarded by isSnapEnabled (oracle: disabled when !isConnected || isProcessing).
    public func snap() async {
        guard isSnapEnabled, let session else { return }
        await session.snapHighRes()
    }

    /// Oracle reset lifecycle: empty transcript → reset immediately; otherwise confirm.
    public func requestReset() async {
        guard let session else { return }
        if snapshot.transcript.isEmpty {
            await session.resetConversation()
        } else {
            isResetConfirmationPresented = true
        }
    }

    public func confirmReset() async {
        isResetConfirmationPresented = false
        await session?.resetConversation()
    }

    public func cancelReset() {
        isResetConfirmationPresented = false
    }

    public func dismissError() {
        isErrorDismissed = true
    }

    // MARK: Mode picker (ModeManager-backed; the instance is injectable = test seam)

    public func selectMode(_ mode: VisionMode) {
        // P8-T3: the $activeMode sink syncs `activeMode`; the picker stays fresh via
        // the $allModes/$hiddenBuiltInModeIds sinks — no manual re-copy needed.
        modeManager.setActiveMode(mode)
    }

    // MARK: Custom mode management (P8-T3 — H-P6T2-4 AddCustomModeView flow)
    //
    // The sheet (AddCustomModeView) is dumb form state; these intents are the single
    // writer path to ModeManager (add/edit/delete). The $allModes/$activeMode sinks
    // keep the picker in sync automatically — no manual refresh calls.

    @Published public private(set) var isCustomModeEditorPresented = false
    @Published public private(set) var editingCustomMode: VisionMode?

    public func requestAddCustomMode() {
        editingCustomMode = nil
        isCustomModeEditorPresented = true
    }

    public func requestEditCustomMode(_ mode: VisionMode) {
        guard !mode.isBuiltIn else { return } // built-ins are immutable (ModeManager guard)
        editingCustomMode = mode
        isCustomModeEditorPresented = true
    }

    public func dismissCustomModeEditor() {
        isCustomModeEditorPresented = false
        editingCustomMode = nil
    }

    /// Saves the sheet form: edits `editingCustomMode` when present, else adds a new
    /// custom mode. Empty names are rejected (the view also disables Save — oracle parity).
    public func saveCustomMode(name: String, icon: String, color: String, prompt: String, quickActions: [String]) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        if let editing = editingCustomMode {
            modeManager.updateCustomMode(
                id: editing.id, name: trimmedName, icon: icon, color: color,
                prompt: prompt, quickActions: quickActions)
        } else {
            modeManager.addCustomMode(
                name: trimmedName, icon: icon, color: color,
                prompt: prompt, quickActions: quickActions)
        }
        dismissCustomModeEditor()
    }

    public func deleteCustomMode(id: String) {
        modeManager.deleteCustomMode(id: id)
    }

    // MARK: Device telemetry (P3-T3 panel feed)

    public func refreshDeviceState() {
        deviceState = deviceStateProvider?.currentDeviceState() ?? CaptureAssistantDeviceState()
    }

    /// Non-destructive preview-frame peek for the live preview surface (iOS).
    public func latestPreviewFrame() -> Data? { session?.latestPreviewFrame() }
}

// MARK: - Production service factory

/// The injected production services for the assistant destination. Both members are
/// optional: on builds without the capture layer (macOS test host) they are nil and the
/// view-model surfaces its honest unavailable message.
public struct CaptureAssistantServices {
    public let session: CaptureAssistantSessioning?
    public let deviceStateProvider: CaptureAssistantDeviceStateProviding?

    public init(
        session: CaptureAssistantSessioning?,
        deviceStateProvider: CaptureAssistantDeviceStateProviding?
    ) {
        self.session = session
        self.deviceStateProvider = deviceStateProvider
    }
}

@MainActor
public enum CaptureAssistantServiceFactory {
    /// Live services when the capture layer is compiled in AND the environment can run the
    /// DAT session; nil services otherwise (the view-model then surfaces its honest
    /// unavailable message). One SessionViewModel instance backs BOTH services on the live
    /// path (single RayBanManager — no duplicate DAT registration).
    ///
    /// SIMULATOR GATE (G4 crash evidence, docs/merge-evidence/P6-T1/g4-independent.log):
    /// `Wearables.configure()` FAILS on the iOS Simulator (WearablesError 4343146496,
    /// observed in-sim) and every subsequent `Wearables.shared` access is FATAL
    /// (MWDATCore/Wearables.swift:370 "Call configure() before attempting to access
    /// Wearables!"). `SessionViewModel.init` → `RayBanManager.startMonitoringRegistration()`
    /// touches it unconditionally — a latent pre-P6-T1 defect (the vision-bridge oracle has
    /// the same unguarded pattern; LiveGlassesAvailability.normalizedRegistrationState is
    /// equally fatal when configure failed). Simulator DAT verification requires
    /// MWDATMockDevice, which Package.swift does not link (MERGE_DAT_1_1_0_NOTES.md §B6),
    /// so the live session is NOT constructed on simulator: the assistant renders its honest
    /// unavailable state instead of crashing. Replacing this compile-time gate with a real
    /// readiness signal (CaptureLifecycle exposing the configure result, or RayBanManager
    /// guarding Wearables access) is a handoff item for the DAT/Session owner — R12: those
    /// paths are not owned by P6-T1. Real-device behavior keeps the oracle-proven flow.
    public static func makeDefault() -> CaptureAssistantServices {
        #if canImport(UIKit) && canImport(MWDATCore) && canImport(MWDATCamera)
        #if targetEnvironment(simulator)
        return CaptureAssistantServices(session: nil, deviceStateProvider: nil)
        #else
        let live = CaptureAssistantLiveSession()
        return CaptureAssistantServices(
            session: live,
            deviceStateProvider: CaptureAssistantLiveDeviceStateProvider(rayBanManager: live.rayBanManager))
        #endif
        #else
        return CaptureAssistantServices(session: nil, deviceStateProvider: nil)
        #endif
    }
}