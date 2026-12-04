import SwiftUI
import RollingCaptureKit

// P6-T1 (master plan §8): "Το MainDestination.assistant δείχνει CaptureAssistantView
// (preview, transcript, mic, mode picker, status, snap) · R0llingTheme".
//
// This view is THIN by contract: every behavior lives in CaptureAssistantViewModel
// (macOS-testable through protocol seams + fakes). The six contract elements map as:
//   preview    → previewArea (offline reconnect CTA / waiting state / live 1 Hz frame surface)
//   transcript → transcriptArea (adapted MessageBubble; R0llingTheme surfaces)
//   mic        → bottomControls center button (oracle routing: busy→interrupt, connected→toggle, disconnected→connect)
//   mode picker→ modePicker (ModeManager-backed pills; R0llingTheme chrome + mode accent)
//   status     → statusBar (connection/source/battery capsule + state pill) + statusBanner + thermalPill
//   snap       → bottomControls HD Snap button (gated by isSnapEnabled)
// Plus: reset lifecycle with confirmation (oracle parity), error banner (dismiss-until-new),
// the embedded P3-T3 GlassesTelemetryPanel + GlassesPermissionStatusCard (embed, don't rewrite),
// and the R8/D4 reachability route to the existing AssistantView (journal assistant tools sheet —
// observation game, meal review and agent memory stay reachable; AssistantView.swift untouched).
//
// Deliberate omissions (documented for the P6-T3 UI checkpoint / parity decisions):
// text input bar, per-mode quick-action chips, model-switcher pill and the settings sheet —
// none are in the P6-T1 contract list; settings/model consolidation is P6-T2 scope.

/// P6-T4 contrast fix: deterministic error-banner fill. The platform `Color.red` (dark-mode
/// system red) at 0.85 opacity measured #DD3D40 on-screen (sRGB-tagged simulator screenshots,
/// pixel-verified) → white banner text 4.36:1, just below the WCAG 1.4.3 4.5:1 small-text
/// threshold. This explicit sRGB red measures 6.08:1 with white and is stable across
/// platforms/appearances (no platform-color drift in a pinned-contrast contract).
private let captureErrorBannerFill = Color(red: 0.76, green: 0.10, blue: 0.12)

public struct CaptureAssistantView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShowingJournalAssistant = false
    @State private var isMicPulsing = false

    @StateObject private var viewModel: CaptureAssistantViewModel = {
        let services = CaptureAssistantServiceFactory.makeDefault()
        return CaptureAssistantViewModel(
            session: services.session,
            deviceStateProvider: services.deviceStateProvider)
    }()

    public init() {}

    public var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                statusBar
                    .padding(.horizontal, 14)
                    .padding(.top, 6)

                modePicker
                    .padding(.top, 8)

                previewArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if !viewModel.snapshot.transcript.isEmpty {
                    transcriptArea
                        .frame(maxHeight: max(140, geo.size.height * 0.36))
                }

                if let banner = viewModel.activeStatusBanner {
                    statusBanner(banner)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }

                if let thermal = viewModel.thermalWarningText {
                    thermalPill(thermal)
                        .padding(.top, 8)
                }

                if viewModel.deviceState.cameraPermissionStatus == .denied {
                    // Honest denial must stay visible even with the telemetry disclosure collapsed.
                    GlassesPermissionStatusCard(status: viewModel.deviceState.cameraPermissionStatus)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }

                telemetryDisclosure
                    .padding(.horizontal, 16)
                    .padding(.top, 6)

                if viewModel.isErrorBannerVisible, let error = viewModel.snapshot.errorMessage {
                    errorBanner(error, isDismissible: true)
                        .padding(.horizontal, 16)
                        .padding(.top, 6)
                }

                if let unavailable = viewModel.sessionUnavailableMessage {
                    // Structural honest notice — same visual channel, not dismissible.
                    errorBanner(unavailable, isDismissible: false)
                        .padding(.horizontal, 16)
                        .padding(.top, 6)
                }

                bottomControls
                    .padding(.top, 8)
                    .padding(.bottom, 8)
            }
        }
        .background(R0llingTheme.bgPrimary.ignoresSafeArea())
        .sheet(isPresented: $isShowingJournalAssistant) {
            // R8/D4: the existing journal assistant stays fully reachable (no feature lost).
            AssistantView()
        }
        .confirmationDialog(
            // UD-1: Greek dialog (question form matches the SettingsView confirmation pattern).
            "Να γίνει επαναφορά της συνομιλίας και της συνεδρίας του βοηθού;",
            isPresented: Binding(
                get: { viewModel.isResetConfirmationPresented },
                set: { newValue in if !newValue { viewModel.cancelReset() } }
            ),
            titleVisibility: .visible
        ) {
            Button("Επαναφορά Συνομιλίας", role: .destructive) {
                Task { await viewModel.confirmReset() }
            }
            Button("Άκυρο", role: .cancel) {}
        }
        .sheet(isPresented: Binding(
            get: { viewModel.isCustomModeEditorPresented },
            set: { newValue in if !newValue { viewModel.dismissCustomModeEditor() } }
        )) {
            // P8-T3 (H-P6T2-4): custom mode add/edit sheet — persisted through the
            // view-model's ModeManager writer path; the picker live-syncs on save.
            AddCustomModeView(editingMode: viewModel.editingCustomMode) { name, icon, color, prompt, quickActions in
                viewModel.saveCustomMode(
                    name: name, icon: icon, color: color, prompt: prompt, quickActions: quickActions)
            }
        }
        .onAppear {
            viewModel.refreshDeviceState()
        }
    }

    // MARK: - Status bar (oracle topBar adapted; model switcher/settings are P6-T2 scope)

    private var statusBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Circle()
                    .fill(viewModel.snapshot.isConnected ? Color.green : Color.red)
                    .frame(width: 8, height: 8)
                Image(systemName: frameSourceIcon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(R0llingTheme.textSecondary)
                if let battery = viewModel.batteryPercent {
                    // P3-T3 precedent: ≤20% renders as warning; nil battery stays hidden (never fabricated).
                    Text("\(battery)%")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(battery <= 20 ? Color.orange : R0llingTheme.textPrimary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(R0llingTheme.bgSurface.opacity(0.85), in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityLabel(viewModel.connectionAccessibilityLabel)

            HStack(spacing: 5) {
                if viewModel.snapshot.isProcessing {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(R0llingTheme.accentPurple)
                } else {
                    stateIcon
                        .font(.caption2.weight(.semibold))
                }
                // UD-1: Greek display name (raw values stay CaptureKit data — see the
                // SessionState.greekDisplayName extension in CaptureAssistantViewModel.swift).
                Text(viewModel.snapshot.state.greekDisplayName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(R0llingTheme.textPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(R0llingTheme.bgSurface.opacity(0.85), in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityLabel(viewModel.sessionStateAccessibilityLabel)

            Spacer(minLength: 0)

            Button {
                isShowingJournalAssistant = true
            } label: {
                Image(systemName: "text.bubble.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(R0llingTheme.textPrimary)
                    .frame(width: 44, height: 44)
                    .background(R0llingTheme.bgSurface.opacity(0.85), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(viewModel.journalToolsAccessibilityLabel)
            .accessibilityHint(viewModel.journalToolsAccessibilityHint)
            .accessibilityIdentifier("capture.assistant.journalTools")
        }
    }

    private var frameSourceIcon: String {
        viewModel.snapshot.frameSourceLabel.contains("Ray-Ban") ? "eyeglasses" : "camera.fill"
    }

    @ViewBuilder
    private var stateIcon: some View {
        switch viewModel.snapshot.state {
        case .disconnected:
            Image(systemName: "wifi.slash").foregroundStyle(Color.red)
        case .idle:
            Image(systemName: "checkmark").foregroundStyle(Color.green)
        case .listening:
            Image(systemName: "waveform").foregroundStyle(Color.red)
        case .thinking:
            Image(systemName: "brain").foregroundStyle(Color.orange)
        case .speaking:
            Image(systemName: "speaker.wave.2.fill").foregroundStyle(R0llingTheme.accentPurple)
        }
    }

    // MARK: - Mode picker (pills; R0llingTheme chrome + per-mode accent identity)

    private var modePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(viewModel.visibleModes) { mode in
                    modePill(mode)
                }
                addCustomModePill
            }
            .padding(.horizontal, 14)
        }
    }

    /// P8-T3 (H-P6T2-4): the custom-mode editor entry point in the picker flow.
    private var addCustomModePill: some View {
        Button {
            viewModel.requestAddCustomMode()
        } label: {
            Image(systemName: "plus")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(R0llingTheme.textSecondary)
                .frame(width: 34, height: 34)
                .background(Capsule().fill(R0llingTheme.bgUnselectedControl))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Προσθήκη προσαρμοσμένης λειτουργίας") // UD-1 glossary
        .accessibilityIdentifier("capture.assistant.mode.add")
    }

    @ViewBuilder
    private func modePill(_ mode: VisionMode) -> some View {
        if mode.isBuiltIn {
            modePillButton(mode)
        } else {
            // P8-T3: custom modes are edit/delete-able from the picker (long-press
            // context menu). The merged SettingsView is not owned by this task, so the
            // picker flow is the custom-mode management surface (H-P6T2-4). Built-ins
            // stay immutable (no context menu — ModeManager guards them anyway).
            modePillButton(mode)
                .contextMenu {
                    Button {
                        viewModel.requestEditCustomMode(mode)
                    } label: {
                        Label("Επεξεργασία λειτουργίας", systemImage: "pencil") // UD-1
                    }
                    .accessibilityIdentifier("capture.assistant.mode.edit.\(mode.id)")
                    Button(role: .destructive) {
                        viewModel.deleteCustomMode(id: mode.id)
                    } label: {
                        Label("Διαγραφή λειτουργίας", systemImage: "trash") // UD-1
                    }
                    .accessibilityIdentifier("capture.assistant.mode.delete.\(mode.id)")
                }
        }
    }

    private func modePillButton(_ mode: VisionMode) -> some View {
        let isActive = viewModel.activeMode.id == mode.id
        return Button {
            viewModel.selectMode(mode)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: mode.icon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isActive ? mode.swiftColor : R0llingTheme.textSecondary)
                Text(mode.name)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(isActive ? R0llingTheme.textPrimary : R0llingTheme.textSecondary)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .frame(minHeight: 34)
            .background(
                Capsule().fill(isActive ? R0llingTheme.bgSelectedControl : R0llingTheme.bgUnselectedControl)
            )
            .overlay(
                Capsule().strokeBorder(
                    isActive ? mode.swiftColor.opacity(0.8) : .clear,
                    lineWidth: isActive ? 1.5 : 0
                )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(viewModel.modeAccessibilityLabel(mode))
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier("capture.assistant.mode.\(mode.id)")
    }

    // MARK: - Preview region (contract element 1)

    @ViewBuilder
    private var previewArea: some View {
        switch viewModel.previewPresentation {
        case .offlineReconnectCTA:
            VStack(spacing: 14) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 40, weight: .thin))
                    .foregroundStyle(R0llingTheme.textMuted)
                    .accessibilityHidden(true) // decorative — the CTA button carries the name
                Button {
                    Task { await viewModel.toggleMic() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                        Text("Η γέφυρα είναι εκτός σύνδεσης — πατήστε για επανασύνδεση") // UD-1
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(R0llingTheme.textPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .background(R0llingTheme.bgSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(R0llingTheme.borderSubtle, lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(viewModel.reconnectCTAAccessibilityLabel)
                .accessibilityIdentifier("capture.assistant.reconnect")
            }
        case .waitingForFrames(let label):
            VStack(spacing: 12) {
                Image(systemName: "eyeglasses")
                    .font(.system(size: 44, weight: .thin))
                    .foregroundStyle(R0llingTheme.textMuted)
                    .accessibilityHidden(true) // decorative — the text below carries the state
                Text("Αναμονή καρέ από \(label)…") // UD-1 (label = product name, stays)
                    .font(.subheadline)
                    .foregroundStyle(R0llingTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
        case .live:
            #if canImport(UIKit)
            CaptureAssistantPreviewSurface(viewModel: viewModel)
            #else
            // Non-UIKit host (macOS previews/tests): honest state card — the live frame
            // surface is iOS-only and never fakes a camera image.
            VStack(spacing: 12) {
                Image(systemName: "camera.fill")
                    .font(.system(size: 40, weight: .thin))
                    .foregroundStyle(R0llingTheme.textMuted)
                    .accessibilityHidden(true) // decorative — the text below carries the state
                Text("Η ζωντανή προεπισκόπηση είναι διαθέσιμη στη συσκευή") // UD-1
                    .font(.subheadline)
                    .foregroundStyle(R0llingTheme.textSecondary)
            }
            #endif
        }
    }

    // MARK: - Transcript (contract element 2; adapted MessageBubble)

    private var transcriptArea: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 8) {
                    ForEach(viewModel.snapshot.transcript) { entry in
                        CaptureAssistantMessageBubble(entry: entry)
                            .id(entry.id)
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 4)
            }
            .onChange(of: viewModel.snapshot.transcript.count) { _, _ in
                if let last = viewModel.snapshot.transcript.last {
                    if reduceMotion {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    } else {
                        withAnimation(.easeOut(duration: 0.25)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(R0llingTheme.bgInset)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(R0llingTheme.borderSubtle, lineWidth: 0.5)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    // MARK: - Status banner / thermal pill (contract element 5 support)

    private func statusBanner(_ banner: CaptureAssistantStatusBanner) -> some View {
        HStack(spacing: 8) {
            Image(systemName: banner.icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(R0llingTheme.accentPurple)
            Text(banner.text)
                .font(.footnote)
                .foregroundStyle(R0llingTheme.textPrimary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            R0llingTheme.bgSurface.opacity(0.9),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(R0llingTheme.borderSubtle, lineWidth: 0.5)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(viewModel.statusBannerAccessibilityLabel ?? "Κατάσταση βοηθού") // UD-1 glossary fallback
        .accessibilityValue(viewModel.statusBannerAccessibilityValue ?? "")
    }

    private func thermalPill(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "thermometer.high")
            Text(text)
        }
        .font(.caption.weight(.semibold))
        // P6-T4 contrast fix: white-on-orange measured ~2.6:1 (WCAG 1.4.3 fail); dark
        // text on the orange fill measures ~5.7:1 — the warning keeps its orange identity.
        .foregroundStyle(R0llingTheme.bgPrimary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.85), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Προειδοποίηση θερμοκρασίας γυαλιών") // UD-1 glossary
        .accessibilityValue(text)
    }

    // MARK: - Telemetry embed (P3-T3 — embedded, not rewritten)

    private var telemetryDisclosure: some View {
        DisclosureGroup {
            GlassesTelemetryPanel(
                telemetry: viewModel.deviceState.telemetry,
                isSimulationMode: viewModel.deviceState.isSimulationMode,
                cameraPermissionStatus: viewModel.deviceState.cameraPermissionStatus)
                .padding(.top, 6)
        } label: {
            Text("Τηλεμετρία γυαλιών") // UD-1 glossary
                .font(.footnote.weight(.semibold))
                .foregroundStyle(R0llingTheme.textSecondary)
        }
        .tint(R0llingTheme.textPrimary)
    }

    // MARK: - Error banner (mirror + dismiss-until-new-error)

    private func errorBanner(_ message: String, isDismissible: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold))
                .accessibilityHidden(true) // decorative — the message text carries the content
            Text(message)
                .font(.footnote.weight(.medium))
                .lineLimit(3)
            Spacer(minLength: 0)
            if isDismissible {
                Button {
                    viewModel.dismissError()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(viewModel.errorDismissAccessibilityLabel)
                .accessibilityIdentifier("capture.assistant.errorDismiss")
            }
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(captureErrorBannerFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Bottom controls (mic + snap + reset; contract elements 3 & 6)

    private var bottomControls: some View {
        HStack(spacing: 0) {
            Button {
                Task { await viewModel.requestReset() }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 17, weight: .medium))
                    Text("Επαναφορά") // UD-1
                        .font(.caption2.weight(.medium))
                }
                .foregroundStyle(R0llingTheme.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(viewModel.resetAccessibilityLabel)
            .accessibilityHint(viewModel.resetAccessibilityHint)
            .accessibilityIdentifier("capture.assistant.reset")

            Button {
                Task { await viewModel.toggleMic() }
            } label: {
                micLabel
            }
            .buttonStyle(.plain)
            .frame(width: 92)
            .accessibilityLabel(viewModel.micAccessibilityLabel)
            .accessibilityHint(viewModel.micAccessibilityHint)
            .accessibilityIdentifier("capture.assistant.mic")

            Button {
                Task { await viewModel.snap() }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "camera.shutter.button.fill")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(viewModel.isSnapEnabled ? R0llingTheme.textPrimary : R0llingTheme.textMuted)
                    Text("Σύλληψη HD") // UD-1 (HD kept — quality term, glossary consistency)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(R0llingTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!viewModel.isSnapEnabled)
            .accessibilityLabel(viewModel.snapAccessibilityLabel)
            .accessibilityHint(viewModel.snapAccessibilityHint)
            .accessibilityIdentifier("capture.assistant.snap")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(
            R0llingTheme.bgSurface.opacity(0.9),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
        .padding(.horizontal, 12)
    }

    private var micLabel: some View {
        VStack(spacing: 4) {
            ZStack {
                if viewModel.snapshot.state == .listening {
                    // LIVE pulse ring (oracle parity; reduced-motion honest fallback).
                    Circle()
                        .stroke(Color.red.opacity(reduceMotion ? 0.85 : 0.45), lineWidth: 3)
                        .frame(width: 80, height: 80)
                        .scaleEffect(reduceMotion ? 1.05 : (isMicPulsing ? 1.22 : 0.96))
                        .opacity(reduceMotion ? 0.9 : (isMicPulsing ? 0.0 : 0.85))
                        .onAppear { startMicPulse() }
                        .onDisappear { isMicPulsing = false }
                } else if viewModel.snapshot.isMicArmed {
                    Circle()
                        .stroke(Color.red.opacity(0.7), lineWidth: 2.5)
                        .frame(width: 78, height: 78)
                }

                Circle()
                    .fill(micGradient)
                    .frame(width: 70, height: 70)
                    .overlay(
                        Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
                    )

                Image(systemName: viewModel.micButtonIcon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Color.white)
            }

            Text(viewModel.micStatusCaption)
                // P6-T4 Dynamic Type fix: a fixed 10pt font never scales (WCAG 1.4.4);
                // the semantic .caption2 style grows with the environment (rounded design kept).
                .font(.system(.caption2, design: .rounded, weight: .bold))
                .foregroundStyle(
                    viewModel.snapshot.state == .listening || viewModel.snapshot.isMicArmed
                        ? captureAccessibleRed // pure Color.red measured ~3.4:1 on the capsule (P6-T4)
                        : R0llingTheme.textSecondary
                )
        }
    }

    private var micGradient: LinearGradient {
        if !viewModel.snapshot.isConnected {
            return LinearGradient(
                colors: [Color.gray.opacity(0.65), Color.gray.opacity(0.45)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        switch viewModel.snapshot.state {
        case .listening:
            // Honest LIVE affordance (oracle parity: red is reserved for the live mic).
            return LinearGradient(
                colors: [.red, Color(red: 0.8, green: 0.1, blue: 0.15)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        case .thinking, .speaking:
            return LinearGradient(
                colors: [R0llingTheme.accentPurple, R0llingTheme.accentPurple.opacity(0.75)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        default:
            return LinearGradient(
                colors: [Color.white.opacity(0.24), Color.white.opacity(0.14)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private func startMicPulse() {
        guard !reduceMotion, !isMicPulsing else { return }
        isMicPulsing = false
        withAnimation(.easeOut(duration: 1.15).repeatForever(autoreverses: false)) {
            isMicPulsing = true
        }
    }
}

// MARK: - Bubble text sanitization (F-P11T3-1 · UD-3)

/// Pure neutralizer for markdown link affordances in assistant transcript bubbles.
/// Contract (pinned by UD3RemediationTests):
/// - `[label](url)` and `![alt](url)` → `label (url)` — both pieces of information stay
///   visible as honest plain text; the tappable link STRUCTURE is gone. Empty label →
///   `(url)`; empty url → `label`.
/// - Bare URLs pass through unchanged: their neutralization is the `Text(verbatim:)`
///   render seam below (verbatim parses nothing → zero tappable link attributes; a
///   markdown parser would still autolink bare URLs, so string-mangling them would only
///   mangle honest display).
/// - Everything else is returned byte-identical.
enum AssistantBubbleText {
    static func sanitizeBubbleText(_ text: String) -> String {
        // Fast path: no link syntax at all → byte-identical (plain text stays honest).
        guard text.contains("](") else { return text }

        var result = ""
        var index = text.startIndex
        // An opening "[" must not precede this cursor: it stops a later, unpaired "]("
        // from re-consuming a link that was already converted.
        var scanStart = text.startIndex

        while index < text.endIndex {
            let after = text.index(after: index)
            guard text[index] == "]",
                  after < text.endIndex,
                  text[after] == "(",
                  let openBracket = text[scanStart..<index].lastIndex(of: "["),
                  let closeParen = text[text.index(after: after)...].firstIndex(of: ")")
            else {
                result.append(text[index])
                index = after
                continue
            }

            // The run [openBracket, index) ("[" + label, plus a leading "!" for the
            // image form) was appended verbatim while scanning — drop it before
            // appending the honest plain-text rendering.
            let consumed = text.distance(from: openBracket, to: index)
            result.removeSubrange(result.index(result.endIndex, offsetBy: -consumed)...)
            let isImage = openBracket > scanStart
                && text[text.index(before: openBracket)] == "!"
            if isImage, result.hasSuffix("!") { result.removeLast() }

            let label = String(text[text.index(after: openBracket)..<index])
            let url = String(text[text.index(after: after)..<closeParen])
            if url.isEmpty {
                result += label
            } else if label.isEmpty {
                result += "(\(url))"
            } else {
                result += "\(label) (\(url))"
            }

            index = text.index(after: closeParen)
            scanStart = index
        }
        return result
    }
}

// MARK: - Transcript bubble (adapted from the oracle MessageBubble — R0llingTheme surfaces)

/// Private as pinned by CaptureAssistantA11yTests.testTranscriptBubbleUsesAccessibleTokens
/// (existing contract — R8). UD-3 note: the G4 offscreen render artifact was produced at
/// the green step while a temporary test seam existed; the seam was reverted to keep that
/// pin green, and the PNG's provenance is documented in docs/merge-evidence/UD-3.
private struct CaptureAssistantMessageBubble: View {
    let entry: CaptureAssistantTranscriptEntry

    private var isUser: Bool { entry.isUser }

    private var bubbleShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 16,
            bottomLeadingRadius: isUser ? 16 : 4,
            bottomTrailingRadius: isUser ? 4 : 16,
            topTrailingRadius: 16,
            style: .continuous
        )
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            if isUser { Spacer(minLength: 48) }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 4) {
                // P6-T4 contrast fix: the sender label was accentPurple on the user bubble
                // (~1.8:1, WCAG 1.4.3 fail) — accessible text tokens on both bubble surfaces.
                // UD-1: Greek sender labels (glossary: Assistant→Βοηθός).
                Text(isUser ? "Εσύ" : "Βοηθός")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isUser ? R0llingTheme.textPrimary : R0llingTheme.textSecondary)
                    .textCase(.uppercase)

                // F-P11T3-1 (UD-3): verbatim render disables markdown parsing (no tappable
                // link attributes — bare URLs included); the pure sanitizer additionally
                // strips [text](url)/![alt](url) syntax so no link structure survives.
                Text(verbatim: AssistantBubbleText.sanitizeBubbleText(entry.text))
                    .font(.callout)
                    .foregroundStyle(R0llingTheme.textPrimary)
                    .multilineTextAlignment(isUser ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)

                if !entry.toolCallNames.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.caption2)
                            .foregroundStyle(R0llingTheme.accentPurple) // decorative; names carry meaning
                        ForEach(Array(entry.toolCallNames.prefix(2).enumerated()), id: \.offset) { _, tool in
                            Text(tool)
                                .font(.caption2)
                                .foregroundStyle(R0llingTheme.textPrimary) // was accentPurple (~2.8:1, P6-T4)
                        }
                        if entry.toolCallNames.count > 2 {
                            Text("+\(entry.toolCallNames.count - 2)")
                                .font(.caption2)
                                .foregroundStyle(R0llingTheme.textPrimary) // was textMuted (~3.6:1, P6-T4)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                bubbleShape.fill(
                    isUser ? R0llingTheme.bgSelectedControl.opacity(0.6) : R0llingTheme.bgElevated)
            )
            .overlay(
                bubbleShape.strokeBorder(R0llingTheme.borderSubtle, lineWidth: 0.5)
            )
            .accessibilityElement(children: .combine)
            // P6-T4 fix: the view-model entry label includes tool-call NAMES (the old inline
            // label dropped them — VoiceOver users never heard which tools ran).
            .accessibilityLabel(entry.accessibilityLabel)

            if !isUser { Spacer(minLength: 48) }
        }
        .padding(.horizontal, 8)
    }
}

// MARK: - Live preview surface (iOS-only; 1 Hz non-destructive frame peek)

#if canImport(UIKit)

/// Renders the latest preview frame JPEG. Polls the view-model's non-destructive
/// `latestPreviewFrame()` at 1 Hz (config parity: videoFrameInterval) and redraws ONLY
/// when the frame bytes change — the oracle's display-link redraw storm is deliberately
/// NOT replicated (single boolean + 1 Hz peek keeps memory bounded on the sim host).
private struct CaptureAssistantPreviewSurface: UIViewRepresentable {
    let viewModel: CaptureAssistantViewModel

    func makeUIView(context: Context) -> CaptureAssistantPreviewUIView {
        let view = CaptureAssistantPreviewUIView()
        view.attach(viewModel: viewModel)
        return view
    }

    func updateUIView(_ uiView: CaptureAssistantPreviewUIView, context: Context) {}
}

private final class CaptureAssistantPreviewUIView: UIView {
    private let imageView = UIImageView(frame: .zero)
    private var timer: Timer?
    private weak var viewModel: CaptureAssistantViewModel?
    private var lastFrame: Data?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.frame = bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // P6-T4 (WCAG 1.1.1): the camera feed is non-text content — give VoiceOver an
        // honest text alternative instead of silence. The frame itself stays unlabelled
        // per-pixel (no fabricated descriptions); the label names the surface.
        imageView.isAccessibilityElement = true
        // UD-1: Greek honest text alternative (WCAG 1.1.1 — the surface stays labelled).
        imageView.accessibilityLabel = "Ζωντανή προεπισκόπηση από την κάμερα των γυαλιών"
        addSubview(imageView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func attach(viewModel: CaptureAssistantViewModel) {
        self.viewModel = viewModel
        // scheduledTimer runs on the current (main) run loop — makeUIView is main-actor.
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshFrame() }
        }
        refreshFrame()
    }

    private func refreshFrame() {
        guard let data = viewModel?.latestPreviewFrame(), data != lastFrame else { return }
        lastFrame = data
        if let image = UIImage(data: data) {
            imageView.image = image
        }
    }

    deinit {
        timer?.invalidate()
    }
}

#endif