import Foundation
import Combine
import RollingCaptureKit

// P6-T1 (master plan §8): the PRODUCTION session seam conformers for the assistant
// destination. Entirely #if-guarded on the same condition as RollingCaptureKit's
// SessionViewModel (UIKit + MWDATCore + MWDATCamera — all iOS-conditioned in
// Package.swift), so the macOS test host skips this TU and exercises the seams with fakes.
//
// Handoff integration (read from predecessor evidence, R9):
//   - P4-T2 production activation point: inject HTTPBridgeSTTClient via
//     SpeechManager.configureServerSTT so the pipeline runs server STT → Apple fallback.
//     The .textOnly outcome is consumed INSIDE SpeechManager.playRemoteAudio (isSpeaking
//     reset + completion; never fake audio). A UI-visible text-only signal would need an
//     Audio/** seam that does not exist — re-documented as a handoff item (Audio owner).
//   - P5-T3 handoff: SessionViewModel.applyPairingURL ALSO observes
//     .visionBridgePairingURL and persists via config.save() WITHOUT the
//     VisionBridgePairingHandler host policy. Session/** is NOT owned by P6-T1 (R12) —
//     gating that double consumer is re-documented for the Session/AppState owner (P7-T1).
//   - P3-T1/P3-T3: telemetry + cameraPermissionStatus come from the DAT layer's
//     full-fidelity mirrors; isSimulationMode is AppState-owned → P7-T1 handoff.

#if canImport(UIKit) && canImport(MWDATCore) && canImport(MWDATCamera)

@MainActor
public final class CaptureAssistantLiveSession: CaptureAssistantSessioning {
    private let viewModel: SessionViewModel
    private var cancellables = Set<AnyCancellable>()
    private var snapshotHandler: ((CaptureAssistantSnapshot) -> Void)?

    public init(viewModel: SessionViewModel = SessionViewModel()) {
        self.viewModel = viewModel
        // P4-T2 handoff: activate server STT → Apple fallback with the production client.
        // Token travels ONLY via the P5-T2 config/Keychain seam into the Authorization
        // header (R7); it never reaches logs, UI copy or the snapshot. The timeout uses
        // configureServerSTT's pinned default (ServerSTTPipeline.defaultTimeout).
        let config = viewModel.config
        viewModel.speechManager.configureServerSTT(
            client: HTTPBridgeSTTClient(baseURL: config.baseURL, token: config.channelToken))
        // F-P5T4-2 (P5-T4 G5 handoff, typed auth rejection): SessionViewModel wires
        // bridge.onError/onDisconnect but NOT onAuthFailure — the typed slot is unused, so
        // consuming it here clobbers nothing. Route the typed VisionBridgeAuthError message
        // ("re-pair or update it in Settings") into the session's honest error channel; the
        // assistant status strip surfaces it via the error banner. Same main-actor hopping
        // pattern as SessionViewModel's own onError handler. HANDOFF: onAuthFailure is a
        // single callback slot — whoever owns Session wiring should consolidate (route it in
        // Session and drop this conformer hook) rather than have two writers.
        viewModel.bridge.onAuthFailure = { [weak viewModel] error in
            Task { @MainActor in
                guard let viewModel else { return }
                viewModel.errorMessage = error.errorDescription
            }
        }
    }

    /// The session's RayBanManager — shared with the device-state provider so exactly one
    /// DAT registration exists per assistant destination.
    public var rayBanManager: RayBanManager { viewModel.rayBanManager }

    public var snapshot: CaptureAssistantSnapshot { Self.buildSnapshot(from: viewModel) }

    public func startObserving(handler: @escaping (CaptureAssistantSnapshot) -> Void) {
        snapshotHandler = handler
        // One sink per published input; each push rebuilds the snapshot from the source of
        // truth (same mirroring pattern as SessionViewModel's own bindings).
        bind(viewModel.$isConnected)
        bind(viewModel.$state)
        bind(viewModel.$isProcessing)
        bind(viewModel.$transcript)
        bind(viewModel.$currentTranscription)
        bind(viewModel.$thinkingStatus)
        bind(viewModel.$errorMessage)
        bind(viewModel.$isMicArmed)
        bind(viewModel.$hasRayBanFrame)
        bind(viewModel.$activeFrameSource)
    }

    private func bind<P: Publisher>(_ publisher: P) where P.Failure == Never {
        publisher
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                // receive(on: RunLoop.main) guarantees main-actor delivery at runtime.
                MainActor.assumeIsolated { self?.pushSnapshot() }
            }
            .store(in: &cancellables)
    }

    private func pushSnapshot() {
        snapshotHandler?(Self.buildSnapshot(from: viewModel))
    }

    public func connect() async {
        // Oracle parity (ContentView .task): request mic authorization once, then connect.
        _ = await viewModel.speechManager.requestAuthorization()
        await viewModel.connect()
    }

    public func toggleListening() { viewModel.toggleListening() }

    public func interruptSpeaking() { viewModel.interruptSpeaking() }

    public func snapHighRes() async { await viewModel.snapHighResAndAsk() }

    public func resetConversation() async { await viewModel.resetConversation() }

    public func latestPreviewFrame() -> Data? {
        // Non-destructive peek (latestFrame) — the session's own vision path keeps
        // consumeFrame(); parity with the oracle's separate preview/render flow.
        viewModel.activeFrameSource == .rayBan
            ? viewModel.rayBanManager.latestFrame
            : viewModel.cameraManager.latestFrame
    }

    @MainActor
    private static func buildSnapshot(from vm: SessionViewModel) -> CaptureAssistantSnapshot {
        CaptureAssistantSnapshot(
            isConnected: vm.isConnected,
            state: vm.state,
            isProcessing: vm.isProcessing,
            transcript: vm.transcript.map { message in
                CaptureAssistantTranscriptEntry(
                    isUser: Self.isUser(message.role),
                    text: message.text,
                    toolCallNames: message.toolCalls.map { $0.name })
            },
            liveTranscription: vm.currentTranscription,
            statusMessage: vm.thinkingStatus,
            errorMessage: vm.errorMessage,
            isMicArmed: vm.isMicArmed,
            hasPreviewFrames: vm.activeFrameSource == .rayBan
                ? vm.rayBanManager.hasReceivedFrame
                : vm.cameraManager.latestFrame != nil,
            frameSourceLabel: vm.activeFrameSource.rawValue)
    }

    private static func isUser(_ role: TranscriptMessage.Role) -> Bool {
        if case .user = role { return true }
        return false
    }
}

@MainActor
public final class CaptureAssistantLiveDeviceStateProvider: CaptureAssistantDeviceStateProviding {
    private let rayBanManager: RayBanManager

    public init(rayBanManager: RayBanManager) {
        self.rayBanManager = rayBanManager
    }

    public func currentDeviceState() -> CaptureAssistantDeviceState {
        CaptureAssistantDeviceState(
            // P3-T1/P3-T3: full-fidelity telemetry + honest permission state from the DAT
            // layer (nil permission = "not verified", never a fake "granted").
            telemetry: rayBanManager.telemetry,
            // isSimulationMode is AppState-owned (glassesAdapter.isSimulationMode);
            // AppState/** is NOT owned by P6-T1 — honest default + P7-T1 handoff. With nil
            // telemetry the embedded panel renders its no-data rows (never fabricated).
            isSimulationMode: false,
            cameraPermissionStatus: rayBanManager.cameraPermissionStatus)
    }
}

#endif