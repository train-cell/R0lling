// Platform guard (P3-T3): conversions from the Meta DAT SDK types (MWDATCore + MWDATCamera,
// iOS-conditioned in Package.swift) to the PURE mirrors in TelemetryMapping.swift. Mirrors
// the RayBanManager.swift guard pattern; on macOS the file compiles to an empty translation
// unit and the module still builds. The mapping layer itself stays MWDAT-free so every state
// is unit-testable on macOS (Tests/RollingCaptureKitTests/TelemetryMappingTests.swift).
#if canImport(MWDATCore) && canImport(MWDATCamera)
import Foundation
import MWDATCore
import MWDATCamera

// Case lists verified against the DAT 1.1.0 .swiftinterface + docs/MERGE_DAT_1_1_0_NOTES.md §5
// (R9 — no invented states; see the notes doc for interface line references). The
// `@unknown default` arms are forward-compat fallbacks for FUTURE SDK versions: the 1.1.0
// lists are complete per the notes doc, and every fallback is the conservative sentinel —
// never a fabricated positive claim (e.g. an unknown future PermissionStatus maps to .denied,
// never .granted; an unknown future LinkState maps to .disconnected).

extension DATLinkState {
    init(mwdat state: LinkState) {
        switch state {
        case .disconnected: self = .disconnected
        case .connecting: self = .connecting
        case .connected: self = .connected
        @unknown default: self = .disconnected // conservative: never claim an unverifiable link
        }
    }
}

extension DATChargingState {
    init(mwdat state: ChargingState) {
        switch state {
        case .unknown: self = .unknown
        case .charging: self = .charging
        case .notCharging: self = .notCharging
        @unknown default: self = .unknown
        }
    }
}

extension DATDonState {
    init(mwdat state: DonState) {
        switch state {
        case .unknown: self = .unknown
        case .doffed: self = .doffed
        case .donned: self = .donned
        @unknown default: self = .unknown
        }
    }
}

extension DATHingeState {
    init(mwdat state: HingeState) {
        switch state {
        case .unknown: self = .unknown
        case .closed: self = .closed
        case .open: self = .open
        @unknown default: self = .unknown
        }
    }
}

extension DATThermalLevel {
    init(mwdat level: ThermalLevel) {
        switch level {
        case .unknown: self = .unknown
        case .none: self = DATThermalLevel.none // explicit — avoids Optional-.none pattern traps
        case .light: self = .light
        case .moderate: self = .moderate
        case .severe: self = .severe
        case .critical: self = .critical
        case .emergency: self = .emergency
        case .shutdown: self = .shutdown
        @unknown default: self = .unknown
        }
    }
}

extension DATCompatibility {
    init(mwdat compatibility: Compatibility) {
        switch compatibility {
        case .undefined: self = .undefined
        case .compatible: self = .compatible
        case .deviceUpdateRequired: self = .deviceUpdateRequired
        case .sdkUpdateRequired: self = .sdkUpdateRequired
        @unknown default: self = .undefined
        }
    }
}

extension DATStreamErrorKind {
    init(mwdat error: StreamError) {
        switch error {
        case .internalError: self = .internalError
        case .deviceNotFound: self = .deviceNotFound       // DeviceIdentifier payload not needed for user copy
        case .deviceNotConnected: self = .deviceNotConnected // DeviceIdentifier payload not needed for user copy
        case .timeout: self = .timeout
        case .videoStreamingError: self = .videoStreamingError
        case .audioStreamingError: self = .audioStreamingError
        case .permissionDenied: self = .permissionDenied
        case .hingesClosed: self = .hingesClosed
        case .thermalHot: self = .thermalHot               // §5.2 — NOT DeviceSessionError.thermalCritical (divergent enum, never conflate)
        case .batteryLow: self = .batteryLow               // §5.2 — NOT DeviceSessionError.batteryCritical
        case .peakPowerLimit: self = .peakPowerLimit       // §5.2 — NOT DeviceSessionError.peakPowerShutdown
        case .photoCaptureFailed: self = .photoCaptureFailed
        @unknown default: self = .internalError            // forward-compat: generic, never silently dropped
        }
    }
}

extension DATPermissionStatus {
    init(mwdat status: PermissionStatus) {
        switch status {
        case .granted: self = .granted
        case .denied: self = .denied
        @unknown default: self = .denied // conservative: never fabricate a grant
        }
    }
}
#endif