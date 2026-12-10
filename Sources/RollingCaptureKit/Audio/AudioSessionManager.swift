import Foundation
import AVFoundation

// P4-T1 (master plan §8 lines 442-450; §3 audio constraint line 99): ONE owner of
// the AVAudioSession at any moment. This file owns all audio-session configuration:
//   - AudioSessionProfile / AudioSessionConfigurationSnapshot: platform-independent
//     description of the configurations the app requests, plus a lossless capture of
//     the system configuration (restore fidelity for unknown system values).
//   - AudioSessionControlling: backend seam. The only production conformer is the
//     iOS-guarded AVAudioSessionBackend below — the ONLY type in the repository that
//     calls setCategory/setActive. Tests inject a recording fake, so sequence tests
//     run on macOS (Tests/RollingCaptureKitTests/AudioSessionSequenceTests.swift).
//   - AudioSessionOwner: single-owner sequencing logic (platform-independent):
//     snapshot-once, apply-per-profile-change, activate-once, interruption resume,
//     deactivate + restore. R0lling services request activate/deactivate through the
//     AudioSessionManager facade; they never touch AVAudioSession directly.
//
// Platform guard (P2-T1 adaptation kept): the real backend + facade are iOS-only;
// the platform-independent core and the Notification.Name extension compile on macOS.

// MARK: - Audio session profile (platform-independent)

/// Platform-independent description of an audio-session configuration requested by
/// the app. The iOS backend maps these values onto AVAudioSession types explicitly
/// (no raw-value guessing).
public struct AudioSessionProfile: Hashable, Sendable {
    public enum Category: Hashable, Sendable {
        case playAndRecord
        case record
        case playback
    }

    public enum Mode: Hashable, Sendable {
        case `default`
        case voiceChat
        case measurement
    }

    public struct Options: OptionSet, Hashable, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }

        public static let defaultToSpeaker = Options(rawValue: 1 << 0)
        public static let allowBluetooth = Options(rawValue: 1 << 1)
        public static let allowBluetoothA2DP = Options(rawValue: 1 << 2)
        public static let duckOthers = Options(rawValue: 1 << 3)
        public static let mixWithOthers = Options(rawValue: 1 << 4)
    }

    public let category: Category
    public let mode: Mode
    public let options: Options

    public init(category: Category, mode: Mode, options: Options) {
        self.category = category
        self.mode = mode
        self.options = options
    }
}

public extension AudioSessionProfile {
    /// Voice chat with Bluetooth mic support (Meta Ray-Ban glasses) — the assistant
    /// default, formerly hardcoded in configureForVoiceChat().
    static let voiceChatWithBluetooth = AudioSessionProfile(
        category: .playAndRecord,
        mode: .voiceChat,
        options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP])

    /// Dictation recording (R0lling SpeechTranscriptionService).
    static let dictationRecord = AudioSessionProfile(
        category: .record,
        mode: .measurement,
        options: [.duckOthers])

    /// Playback-only output mixed with other apps (R0lling BinauralFocusSynthesizer / TTS).
    static let playbackMixing = AudioSessionProfile(
        category: .playback,
        mode: .default,
        options: [.mixWithOthers])
}

/// Lossless capture of the system's current configuration, restored when the last
/// activation is released. Raw values keep unknown system settings intact — the two
/// R0lling services previously kept their own competing save/restore copies (the
/// triple-configuration bug P4-T1 eliminates).
public struct AudioSessionConfigurationSnapshot: Hashable, Sendable {
    public let categoryRawValue: String
    public let modeRawValue: String
    public let optionsRawValue: UInt

    public init(categoryRawValue: String, modeRawValue: String, optionsRawValue: UInt) {
        self.categoryRawValue = categoryRawValue
        self.modeRawValue = modeRawValue
        self.optionsRawValue = optionsRawValue
    }
}

// MARK: - Backend seam + single-owner core (platform-independent; macOS-testable)

/// Seam between the owner logic and a real audio session. The only production
/// conformer is the iOS-guarded AVAudioSessionBackend below.
protocol AudioSessionControlling: Sendable {
    /// Captures the current system configuration (nil when unavailable).
    func snapshotCurrentConfiguration() -> AudioSessionConfigurationSnapshot?
    /// Applies category/mode/options.
    func apply(_ profile: AudioSessionProfile) throws
    /// Re-applies a previously captured snapshot.
    func restore(_ snapshot: AudioSessionConfigurationSnapshot) throws
    /// Activates or deactivates the session.
    func setActive(_ active: Bool, notifyOthersOnDeactivation: Bool) throws
}

/// Single owner of the audio-session configuration (master plan §3). All state is
/// guarded by a recursive lock: the iOS interruption/route notification handlers may
/// re-enter synchronously on the posting thread.
///
/// Semantics (pinned by AudioSessionSequenceTests + AudioSessionTests):
///   - activate(profile): snapshots the system config once (first activation), applies
///     the profile only when it differs from the active one, and activates the session
///     only when transitioning from idle. Re-activating the same active profile is a
///     complete no-op — this eliminates the redundant re-configuration (the "triple
///     audio-session configuration" bug). Exception (P4-T2 DEV-8 fixes): a NEUTRALIZED
///     claim (interruption ended without shouldResume, F-P4T3-3) forces a full
///     re-apply + re-activate; an activation during an interruption preserves the
///     pending resume (F-P4T3-2).
///   - deactivate(): releases the session and restores the snapshot exactly once;
///     no-op while idle.
///   - Interruption: began marks the owner interrupted (no session calls); ended with
///     shouldResume re-applies the active profile and re-activates once (parity with
///     the oracle's configureForVoiceChat-on-resume). Ended WITHOUT shouldResume
///     neutralizes the claim (F-P4T3-3). Interruption events on an idle owner never
///     activate the session — configuration requires an outstanding request.
///   - Media-services reset (F-P4T3-1): handleMediaServicesReset() clears the claim so
///     the next activation starts fresh; no backend calls (the system already tore
///     everything down).
final class AudioSessionOwner: @unchecked Sendable {
    private let backend: AudioSessionControlling
    private let lock = NSRecursiveLock()

    private var activeProfile: AudioSessionProfile?
    private var restoreSnapshot: AudioSessionConfigurationSnapshot?
    private var isInterrupted = false
    /// F-P4T3-3 (P4-T2 DEV-8 fix): set when an interruption ended WITHOUT shouldResume —
    /// the system tore the session down and will not hand it back, so the outstanding
    /// claim is NEUTRALIZED: a subsequent activation must re-apply + re-activate instead
    /// of no-opping against the torn-down session. activeProfile is kept for restore
    /// fidelity; the neutralization is transient (cleared by the next successful
    /// activation, a resume, a deactivate, or a media-services reset).
    private var claimIsStale = false

    init(backend: AudioSessionControlling) {
        self.backend = backend
    }

    func activate(_ profile: AudioSessionProfile) throws {
        lock.lock()
        defer { lock.unlock() }

        if activeProfile == nil && restoreSnapshot == nil {
            restoreSnapshot = backend.snapshotCurrentConfiguration()
        }

        let needsFullReactivation = claimIsStale // F-P4T3-3 fix: neutralized claim → fresh start
        let wasIdle = activeProfile == nil || needsFullReactivation
        var didApply = false
        do {
            if activeProfile != profile || needsFullReactivation {
                try backend.apply(profile)
                didApply = true
                activeProfile = profile
            }
            if wasIdle {
                try backend.setActive(true, notifyOthersOnDeactivation: false)
            }
        } catch {
            if didApply {
                // Undo the partial configuration so a failed activation never leaves
                // half-applied state behind; the next attempt re-snapshots.
                if let snapshot = restoreSnapshot {
                    try? backend.restore(snapshot)
                }
                restoreSnapshot = nil
                activeProfile = nil
                claimIsStale = false // claim released — nothing left to neutralize
            }
            // When apply itself failed the system is unchanged: keep the snapshot so
            // a retry does not re-snapshot (and no restore is needed). claimIsStale
            // stays set so the retry still performs the full re-activation.
            throw error
        }
        claimIsStale = false
        // F-P4T3-2 (P4-T2 DEV-8 fix): isInterrupted is deliberately NOT cleared here.
        // An activation during an interruption changes the requested profile, but the
        // pending resume must survive: ended(shouldResume: true) then re-applies +
        // re-activates the NEW profile. (Previously this line cleared the pending
        // resume, leaving the session configured-but-inactive after an OS-side
        // teardown — finding F-P4T3-2.)
    }

    func deactivate() {
        lock.lock()
        defer { lock.unlock() }
        guard activeProfile != nil else { return }

        try? backend.setActive(false, notifyOthersOnDeactivation: true)
        if let snapshot = restoreSnapshot {
            try? backend.restore(snapshot)
            restoreSnapshot = nil
        }
        activeProfile = nil
        isInterrupted = false
        claimIsStale = false // full release — no neutralized claim survives
    }

    func handleInterruptionBegan() {
        lock.lock()
        defer { lock.unlock() }
        guard activeProfile != nil else { return }
        isInterrupted = true
    }

    func handleInterruptionEnded(shouldResume: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard isInterrupted else { return }
        isInterrupted = false
        if shouldResume, let profile = activeProfile {
            // Parity with the oracle (configureForVoiceChat on resume): re-apply the
            // category and re-activate even when the profile did not change — the system
            // may have torn the session down during the interruption.
            try? backend.apply(profile)
            try? backend.setActive(true, notifyOthersOnDeactivation: false)
            claimIsStale = false // resume re-established the session — claim is fresh
        } else {
            // F-P4T3-3 (P4-T2 DEV-8 fix): ended WITHOUT shouldResume — the system will
            // not hand the session back. Neutralize the claim (keep activeProfile for
            // restore fidelity) so a subsequent same-profile activation re-applies +
            // re-activates instead of no-opping against the torn-down session. No
            // backend calls: there is nothing safe to call on a session the system
            // already tore down (zombie-proof: no phantom re-activation either).
            claimIsStale = activeProfile != nil
        }
    }

    /// F-P4T3-1 (P4-T2 DEV-8 fix): AVAudioSessionMediaServicesWereResetNotification —
    /// the system reverted the configuration and invalidated the session. The outstanding
    /// claim is stale: clear it so the next activation starts fresh (re-snapshot + apply
    /// + activate). No backend calls: the system already tore everything down. The iOS
    /// facade observes the notification and calls this (macOS-testable seam).
    func handleMediaServicesReset() {
        lock.lock()
        defer { lock.unlock() }
        activeProfile = nil
        restoreSnapshot = nil
        isInterrupted = false
        claimIsStale = false
    }
}

// MARK: - iOS real backend + facade

#if os(iOS)
/// The ONLY type in the repository that calls AVAudioSession setCategory/setActive
/// (master plan §3 audio constraint). Owned by AudioSessionManager; all mapping is an
/// explicit switch (R9 — no raw-value guessing).
private struct AVAudioSessionBackend: AudioSessionControlling {
    func snapshotCurrentConfiguration() -> AudioSessionConfigurationSnapshot? {
        let session = AVAudioSession.sharedInstance()
        return AudioSessionConfigurationSnapshot(
            categoryRawValue: session.category.rawValue,
            modeRawValue: session.mode.rawValue,
            optionsRawValue: session.categoryOptions.rawValue)
    }

    func apply(_ profile: AudioSessionProfile) throws {
        try AVAudioSession.sharedInstance().setCategory(
            Self.category(profile.category),
            mode: Self.mode(profile.mode),
            options: Self.options(profile.options))
    }

    func restore(_ snapshot: AudioSessionConfigurationSnapshot) throws {
        try AVAudioSession.sharedInstance().setCategory(
            AVAudioSession.Category(rawValue: snapshot.categoryRawValue),
            mode: AVAudioSession.Mode(rawValue: snapshot.modeRawValue),
            options: AVAudioSession.CategoryOptions(rawValue: snapshot.optionsRawValue))
    }

    func setActive(_ active: Bool, notifyOthersOnDeactivation: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        if active {
            try session.setActive(true)
        } else {
            try session.setActive(false, options: notifyOthersOnDeactivation ? .notifyOthersOnDeactivation : [])
        }
    }

    private static func category(_ value: AudioSessionProfile.Category) -> AVAudioSession.Category {
        switch value {
        case .playAndRecord: return .playAndRecord
        case .record: return .record
        case .playback: return .playback
        }
    }

    private static func mode(_ value: AudioSessionProfile.Mode) -> AVAudioSession.Mode {
        switch value {
        case .default: return .default
        case .voiceChat: return .voiceChat
        case .measurement: return .measurement
        }
    }

    private static func options(_ value: AudioSessionProfile.Options) -> AVAudioSession.CategoryOptions {
        var result: AVAudioSession.CategoryOptions = []
        if value.contains(.defaultToSpeaker) { result.insert(.defaultToSpeaker) }
        if value.contains(.allowBluetooth) { result.insert(.allowBluetooth) }
        if value.contains(.allowBluetoothA2DP) { result.insert(.allowBluetoothA2DP) }
        if value.contains(.duckOthers) { result.insert(.duckOthers) }
        if value.contains(.mixWithOthers) { result.insert(.mixWithOthers) }
        return result
    }
}

public class AudioSessionManager {
    public static let shared = AudioSessionManager()

    /// Single-owner core; the only path to AVAudioSession configuration.
    private let owner: AudioSessionOwner

    private init() {
        owner = AudioSessionOwner(backend: AVAudioSessionBackend())
        setupNotifications()
    }

    /// P4-T1: request-based entry point for R0lling services — they obtain a
    /// configured session through here instead of touching AVAudioSession directly.
    public func activate(_ profile: AudioSessionProfile) throws {
        try owner.activate(profile)
    }

    /// Configure for voice chat with Bluetooth mic support (Meta Ray-Ban glasses)
    public func configureForVoiceChat() throws {
        try owner.activate(.voiceChatWithBluetooth)

        // If Ray-Ban glasses are connected via Bluetooth, prefer their mic
        routeToBluetoothMicIfAvailable()
    }

    /// Route audio input to Bluetooth mic (glasses) if available
    public func routeToBluetoothMicIfAvailable() {
        let session = AVAudioSession.sharedInstance()
        guard let availableInputs = session.availableInputs else {
            print("[Audio] No available inputs found")
            return
        }

        // Log all available inputs for debugging
        for input in availableInputs {
            print("[Audio] Available input: \(input.portName) type=\(input.portType.rawValue) uid=\(input.uid)")
        }

        // Log current route
        let currentRoute = session.currentRoute
        for input in currentRoute.inputs {
            print("[Audio] Current input route: \(input.portName) type=\(input.portType.rawValue)")
        }
        for output in currentRoute.outputs {
            print("[Audio] Current output route: \(output.portName) type=\(output.portType.rawValue)")
        }

        // Priority order: HFP first (best for mic), then any Bluetooth input
        let bluetoothTypes: [AVAudioSession.Port] = [.bluetoothHFP, .bluetoothA2DP, .bluetoothLE]
        for btType in bluetoothTypes {
            for input in availableInputs {
                if input.portType == btType {
                    do {
                        try session.setPreferredInput(input)
                        print("[Audio] ✅ Routed mic to Bluetooth: \(input.portName) (\(btType.rawValue))")
                        return
                    } catch {
                        print("[Audio] Failed to route to \(input.portName): \(error)")
                    }
                }
            }
        }

        // Also check for Ray-Ban by name as fallback
        for input in availableInputs {
            if input.portName.lowercased().contains("ray-ban") || input.portName.lowercased().contains("meta") {
                do {
                    try session.setPreferredInput(input)
                    print("[Audio] ✅ Routed mic to glasses by name: \(input.portName)")
                    return
                } catch {
                    print("[Audio] Failed to route to \(input.portName): \(error)")
                }
            }
        }

        print("[Audio] No Bluetooth mic found — using iPhone mic")
    }

    public func deactivate() {
        owner.deactivate()
    }

    private func setupNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )

        // Monitor audio route changes (glasses connect/disconnect)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange),
            name: AVAudioSession.routeChangeNotification,
            object: nil
        )

        // F-P4T3-1 (P4-T2 DEV-8 fix): a media-services reset reverts the configuration
        // and invalidates the session — clear the owner's claim so the next activation
        // starts fresh instead of no-opping against a stale claim.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMediaServicesReset),
            name: AVAudioSession.mediaServicesWereResetNotification,
            object: nil
        )
    }

    @objc private func handleRouteChange(notification: Notification) {
        guard let userInfo = notification.userInfo,
              let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else {
            return
        }

        switch reason {
        case .newDeviceAvailable:
            // New Bluetooth device connected — try to route mic to it
            print("[Audio] New audio device connected")
            routeToBluetoothMicIfAvailable()
        case .oldDeviceUnavailable:
            print("[Audio] Audio device disconnected — falling back to iPhone mic")
        default:
            break
        }
    }

    @objc private func handleInterruption(notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }

        switch type {
        case .began:
            owner.handleInterruptionBegan()
            NotificationCenter.default.post(name: .audioInterruptionBegan, object: nil)
        case .ended:
            if let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                let shouldResume = options.contains(.shouldResume)
                owner.handleInterruptionEnded(shouldResume: shouldResume)
                if shouldResume {
                    // Parity with the oracle: resume re-ran configureForVoiceChat,
                    // which included Bluetooth mic routing.
                    routeToBluetoothMicIfAvailable()
                }
                // F-P4T3-3 (P4-T2 DEV-8 fix): post the ended notification for BOTH
                // outcomes — consumers must be able to react to a non-resumed end too
                // (previously posted only in the resume branch).
                NotificationCenter.default.post(name: .audioInterruptionEnded, object: nil)
            }
        @unknown default:
            break
        }
    }

    /// F-P4T3-1 (P4-T2 DEV-8 fix): media-services reset → clear the owner's claim so
    /// the next activation starts fresh (no stale claim / silent-failure zombie state).
    @objc private func handleMediaServicesReset() {
        print("[Audio] Media services reset — clearing audio-session claim")
        owner.handleMediaServicesReset()
    }
}
#endif

public extension Notification.Name {
    static let audioInterruptionBegan = Notification.Name("audioInterruptionBegan")
    static let audioInterruptionEnded = Notification.Name("audioInterruptionEnded")
}