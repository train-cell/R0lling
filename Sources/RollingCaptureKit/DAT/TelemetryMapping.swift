import Foundation

// P3-T3 (master plan §8): "Πλήρης εμφάνιση Meta DAT telemetry (battery, thermal, hinges,
// donned) και σωστοί permission handlers" — full Meta DAT telemetry display and correct
// permission handlers. Contract: EVERY published DAT state has a UI mapping OR an explicit
// hidden-with-reason entry; permission-denial paths never crash and never fake "granted".
//
// This file is the PURE mapping layer: Foundation only, no MWDAT/UIKit dependencies, so
// every state is unit-testable on macOS (Tests/RollingCaptureKitTests/TelemetryMappingTests.swift).
// The iOS-only conversions from the real SDK types live in DATTelemetryBridge.swift.
//
// Source of truth (R9 — zero guessing): docs/MERGE_DAT_1_1_0_NOTES.md §5, cross-checked
// against the DAT 1.1.0 MWDATCore/MWDATCamera .swiftinterface in the package checkouts:
//   §5.1 PermissionStatus: granted / denied
//   §5.2 StreamError (12 cases): internalError, deviceNotFound, deviceNotConnected, timeout,
//       videoStreamingError, audioStreamingError, permissionDenied, hingesClosed, thermalHot,
//       batteryLow, peakPowerLimit, photoCaptureFailed. The §5.2 task discriminates
//       thermalHot / batteryLow / peakPowerLimit (and hingesClosed) into user-facing copy
//       instead of a raw localizedDescription. NOTE (§5.2 divergence warning): DeviceSessionError
//       keeps the OLD names (thermalCritical / thermalEmergency / peakPowerShutdown /
//       batteryCritical) and is intentionally NOT conflated with StreamError here — session
//       errors keep their generic errorDescription surfacing in RayBanManager.
//   §5.3 DeviceState surface: LinkState (disconnected/connecting/connected), ChargingState
//       (unknown/charging/notCharging), DonState (unknown/doffed/donned), HingeState
//       (unknown/closed/open), ThermalLevel (unknown/none/light/moderate/severe/critical/
//       emergency/shutdown), DeviceState struct fields (linkState, compatibility, batteryLevel:
//       Int?, chargingState, donState, hingeState, thermalLevel). Compatibility cases
//       (undefined/compatible/deviceUpdateRequired/sdkUpdateRequired) verified in the
//       MWDATCore swiftinterface.
//
// Display-language decision: labels are ENGLISH, matching the DAT layer's existing strings
// (RayBanManager thermalWarning "Glasses warm/hot/overheating", FrameSourceStatus.label
// "Disconnected"/"Connecting...") and the vision-bridge oracle (read-only reference).
// Localized product copy for embedded surfaces is a P7-T1 wiring decision.

// MARK: - Severity

/// User-facing severity of a telemetry value — drives UI color/emphasis only.
public enum GlassesTelemetrySeverity: String, Sendable, Equatable, CaseIterable {
    /// Healthy / no action needed.
    case normal
    /// Neutral information; no action required.
    case informational
    /// The user should be aware or take a mild action (e.g. low battery, closed hinges).
    case warning
    /// Streaming is blocked or the device is at risk (e.g. thermal refusal, permission denied).
    case critical
}

// MARK: - Display entry

/// One displayable telemetry value. Invariant (enforced by the factories, asserted by the
/// completeness probe): `isHidden ⇔ label == nil ⇔ hiddenReason != nil`. A hidden entry
/// ALWAYS carries a written reason — no silent drops.
public struct GlassesTelemetryDisplay: Sendable, Equatable {
    /// User-facing label; nil only for hidden states.
    public let label: String?
    /// SF Symbol name (always defined, even for hidden entries, so the mapping table is uniform).
    public let symbolName: String
    /// Severity bucket for UI emphasis.
    public let severity: GlassesTelemetrySeverity
    /// Why this state is hidden from the UI; non-nil only when `isHidden`.
    public let hiddenReason: String?

    public var isHidden: Bool { label == nil }

    private init(label: String?, symbolName: String, severity: GlassesTelemetrySeverity, hiddenReason: String?) {
        self.label = label
        self.symbolName = symbolName
        self.severity = severity
        self.hiddenReason = hiddenReason
    }

    static func visible(label: String, symbolName: String, severity: GlassesTelemetrySeverity) -> GlassesTelemetryDisplay {
        GlassesTelemetryDisplay(label: label, symbolName: symbolName, severity: severity, hiddenReason: nil)
    }

    static func hidden(reason: String, symbolName: String, severity: GlassesTelemetrySeverity) -> GlassesTelemetryDisplay {
        GlassesTelemetryDisplay(label: nil, symbolName: symbolName, severity: severity, hiddenReason: reason)
    }
}

// MARK: - Pure mirrors of the verified DAT 1.1.0 state enums (§5)

/// Mirror of MWDATCore `LinkState` (§5.3 — 3 verified cases).
public enum DATLinkState: String, Sendable, Equatable, CaseIterable {
    case disconnected
    case connecting
    case connected
}

/// Mirror of MWDATCore `ChargingState` (§5.3 — 3 verified cases).
public enum DATChargingState: String, Sendable, Equatable, CaseIterable {
    case unknown
    case charging
    case notCharging
}

/// Mirror of MWDATCore `DonState` (§5.3 — 3 verified cases).
public enum DATDonState: String, Sendable, Equatable, CaseIterable {
    case unknown
    case doffed
    case donned
}

/// Mirror of MWDATCore `HingeState` (§5.3 — 3 verified cases).
public enum DATHingeState: String, Sendable, Equatable, CaseIterable {
    case unknown
    case closed
    case open
}

/// Mirror of MWDATCore `ThermalLevel` (§5.3 — 8 verified cases).
public enum DATThermalLevel: String, Sendable, Equatable, CaseIterable {
    case unknown
    case none
    case light
    case moderate
    case severe
    case critical
    case emergency
    case shutdown
}

/// Mirror of MWDATCore `Compatibility` (DeviceState.compatibility — cases verified in the
/// 1.1.0 swiftinterface; the §5.3 notes table lists the field without a case list).
public enum DATCompatibility: String, Sendable, Equatable, CaseIterable {
    case undefined
    case compatible
    case deviceUpdateRequired
    case sdkUpdateRequired
}

/// Mirror of MWDATCamera `StreamError` (§5.2 — 12 verified cases). Associated-value payloads
/// (DeviceIdentifier on deviceNotFound/deviceNotConnected) are intentionally not mirrored:
/// the user-facing copy never needs them, and keeping the mirror payload-free keeps it pure.
public enum DATStreamErrorKind: String, Sendable, Equatable, CaseIterable {
    case internalError
    case deviceNotFound
    case deviceNotConnected
    case timeout
    case videoStreamingError
    case audioStreamingError
    case permissionDenied
    case hingesClosed
    case thermalHot
    case batteryLow
    case peakPowerLimit
    case photoCaptureFailed
}

/// Mirror of MWDATCore `PermissionStatus` (§5.1 — 2 verified cases).
public enum DATPermissionStatus: String, Sendable, Equatable, CaseIterable {
    case granted
    case denied
}

// MARK: - Mapping layer

/// Pure state → display mapping for the full DAT 1.1.0 telemetry surface (§5).
/// Every published state resolves to a visible label OR a hidden entry with a written
/// reason; nil inputs degrade gracefully (honest no-data, never fabricated values).
public enum GlassesTelemetryMapping {

    // MARK: LinkState (§5.3)

    /// `nil` = the transport has not emitted a DeviceState yet (honest no-data row).
    public static func linkDisplay(_ state: DATLinkState?) -> GlassesTelemetryDisplay {
        guard let state else {
            return .hidden(
                reason: "No DeviceState emitted yet — link state not reported.",
                symbolName: "eyeglasses",
                severity: .informational
            )
        }
        switch state {
        case .disconnected:
            return .visible(label: "Not connected", symbolName: "eyeglasses", severity: .normal)
        case .connecting:
            return .visible(label: "Connecting…", symbolName: "antenna.radiowaves.left.and.right", severity: .informational)
        case .connected:
            return .visible(label: "Connected", symbolName: "checkmark.circle", severity: .normal)
        }
    }

    // MARK: ChargingState (§5.3)

    public static func chargingDisplay(_ state: DATChargingState?) -> GlassesTelemetryDisplay {
        guard let state else {
            return .hidden(
                reason: "No charging state reported yet.",
                symbolName: "battery.100.bolt",
                severity: .informational
            )
        }
        switch state {
        case .unknown:
            // Hidden-with-reason: `.unknown` is the SDK pre-report sentinel (DeviceState init
            // default). `notCharging` already covers the actionable state; rendering "Unknown"
            // would imply a measurement that has not happened.
            return .hidden(
                reason: "ChargingState.unknown is the SDK pre-report sentinel; 'Not charging' covers the actionable state — hiding avoids implying an unperformed measurement.",
                symbolName: "battery.100.bolt",
                severity: .informational
            )
        case .charging:
            return .visible(label: "Charging", symbolName: "battery.100.bolt", severity: .normal)
        case .notCharging:
            return .visible(label: "Not charging", symbolName: "battery.75", severity: .normal)
        }
    }

    /// Bool-collapse convenience for the P3-T1 `LiveGlassesTransport` seam, which carries
    /// `isCharging: Bool` (RayBanManager: `chargingState == .charging`). `false` covers both
    /// `.notCharging` and `.unknown` — the seam's documented default; full fidelity needs a
    /// seam extension (P7-T1 handoff, see evidence README).
    public static func chargingDisplay(isCharging: Bool) -> GlassesTelemetryDisplay {
        isCharging ? chargingDisplay(.charging) : chargingDisplay(.notCharging)
    }

    // MARK: DonState (§5.3)

    public static func donDisplay(_ state: DATDonState?) -> GlassesTelemetryDisplay {
        guard let state else {
            return .hidden(
                reason: "No don state reported yet.",
                symbolName: "eyeglasses",
                severity: .informational
            )
        }
        switch state {
        case .unknown:
            // Hidden-with-reason: `.unknown` is the SDK pre-report sentinel. RayBanManager's
            // seam default treats it as donned (isDonned = true); the mapping hides the row
            // instead of claiming a wear state that was never reported.
            return .hidden(
                reason: "DonState.unknown is the SDK pre-report sentinel; the seam default assumes donned — hiding avoids claiming an unreported wear state.",
                symbolName: "eyeglasses",
                severity: .informational
            )
        case .doffed:
            return .visible(label: "Doffed (not worn)", symbolName: "eye.slash", severity: .normal)
        case .donned:
            return .visible(label: "Worn", symbolName: "eyeglasses", severity: .normal)
        }
    }

    /// Bool-collapse convenience for the P3-T1 seam (`isDonned: Bool`; unknown → donned
    /// default, matching RayBanManager.swift applyDeviceTelemetry).
    public static func donDisplay(isDonned: Bool) -> GlassesTelemetryDisplay {
        isDonned ? donDisplay(.donned) : donDisplay(.doffed)
    }

    // MARK: HingeState (§5.3)

    public static func hingeDisplay(_ state: DATHingeState?) -> GlassesTelemetryDisplay {
        guard let state else {
            return .hidden(
                reason: "No hinge state reported yet.",
                symbolName: "rectangle.compress.vertical",
                severity: .informational
            )
        }
        switch state {
        case .unknown:
            // Hidden-with-reason: `.unknown` is the SDK pre-report sentinel; the seam Bool
            // collapses it into "open" (hingesClosed = false). Hiding avoids claiming a
            // hinge position that was never reported.
            return .hidden(
                reason: "HingeState.unknown is the SDK pre-report sentinel; the seam Bool collapses it to open — hiding avoids claiming an unreported hinge position.",
                symbolName: "rectangle.compress.vertical",
                severity: .informational
            )
        case .closed:
            // Warning: closed hinges block streaming (StreamError.hingesClosed, §5.2) and
            // trigger the mic-disarm callback (RayBanManager.onHingesClosed).
            return .visible(label: "Hinges closed", symbolName: "rectangle.compress.vertical", severity: .warning)
        case .open:
            return .visible(label: "Hinges open", symbolName: "rectangle.expand.vertical", severity: .normal)
        }
    }

    /// Bool-collapse convenience for the P3-T1 seam (`hingesClosed: Bool`).
    public static func hingeDisplay(hingesClosed: Bool) -> GlassesTelemetryDisplay {
        hingesClosed ? hingeDisplay(.closed) : hingeDisplay(.open)
    }

    // MARK: ThermalLevel (§5.3)

    public static func thermalDisplay(_ level: DATThermalLevel?) -> GlassesTelemetryDisplay {
        guard let level else {
            return .hidden(
                reason: "No thermal reading reported yet.",
                symbolName: "thermometer.medium",
                severity: .informational
            )
        }
        switch level {
        case .unknown:
            // Hidden-with-reason: `.unknown` is the SDK pre-report sentinel; no temperature
            // reading exists yet, so neither a label nor a warning (RayBanManager default branch).
            return .hidden(
                reason: "ThermalLevel.unknown is the SDK pre-report sentinel — no reading exists yet, so no label and no warning.",
                symbolName: "thermometer.medium",
                severity: .informational
            )
        case .none:
            return .visible(label: "Normal temperature", symbolName: "thermometer.medium", severity: .normal)
        case .light:
            // Visible but NOT a warning: `thermalWarningText` stays nil for light (conservative
            // warning channel, backward compatible), while the telemetry row still surfaces it.
            return .visible(label: "Slightly warm", symbolName: "thermometer.medium", severity: .informational)
        case .moderate:
            return .visible(label: "Warm", symbolName: "thermometer.medium", severity: .warning)
        case .severe:
            return .visible(label: "Hot", symbolName: "thermometer.medium", severity: .warning)
        case .critical:
            return .visible(label: "Critically hot", symbolName: "thermometer.medium", severity: .critical)
        case .emergency:
            return .visible(label: "Emergency heat level", symbolName: "thermometer.medium", severity: .critical)
        case .shutdown:
            return .visible(label: "Thermal shutdown", symbolName: "thermometer.medium", severity: .critical)
        }
    }

    /// Backward-compatible warning channel — the exact strings RayBanManager has published
    /// as `thermalWarning` since P2-T1 (vision-bridge oracle parity). `light`/`none`/`unknown`
    /// produce no WARNING (light remains visible via `thermalDisplay`). Single source of truth:
    /// RayBanManager now calls this instead of its own inline switch.
    public static func thermalWarningText(_ level: DATThermalLevel?) -> String? {
        // Guard-let first: in a non-optional switch `.none` unambiguously binds to
        // DATThermalLevel.none (in an optional switch it would bind to Optional.none).
        guard let level else { return nil }
        switch level {
        case .moderate: return "Glasses warm"
        case .severe: return "Glasses hot"
        case .critical, .emergency, .shutdown: return "Glasses overheating"
        case .none, .light, .unknown: return nil
        }
    }

    /// Maps the P3-T1 seam's thermal WARNING channel (`LiveGlassesTelemetry.thermalWarning:
    /// String?`) to a display for the telemetry UI. `nil` = "no thermal warning reported"
    /// (honest — the seam's Bool/String collapse cannot distinguish none/light/unknown;
    /// full fidelity is published by RayBanManager.thermalLevel, P7-T1 seam-extension
    /// handoff documented in the evidence README).
    public static func thermalWarningDisplay(_ warning: String?) -> GlassesTelemetryDisplay {
        guard let warning else {
            return .visible(label: "No thermal warning", symbolName: "thermometer.medium", severity: .informational)
        }
        return .visible(label: warning, symbolName: "thermometer.medium", severity: .warning)
    }

    // MARK: Compatibility (DeviceState.compatibility — §5.3 field)

    public static func compatibilityDisplay(_ compatibility: DATCompatibility?) -> GlassesTelemetryDisplay {
        guard let compatibility else {
            return .hidden(
                reason: "DeviceState.compatibility not reported (diagnostic field; both repos log-only per notes §5.3).",
                symbolName: "questionmark.circle",
                severity: .informational
            )
        }
        switch compatibility {
        case .undefined:
            return .visible(label: "Compatibility unknown", symbolName: "questionmark.circle", severity: .informational)
        case .compatible:
            return .visible(label: "Compatible device", symbolName: "checkmark.circle", severity: .normal)
        case .deviceUpdateRequired:
            // Actionable: the glasses-side DAT app needs an update (mirrors the existing
            // needsGlassesAppUpdate flow in RayBanManager).
            return .visible(label: "Glasses app update required", symbolName: "arrow.down.circle.fill", severity: .warning)
        case .sdkUpdateRequired:
            return .visible(label: "DAT SDK update required", symbolName: "arrow.down.app", severity: .warning)
        }
    }

    // MARK: Battery (DeviceState.batteryLevel: Int? — §5.3)

    /// Honest battery display: `nil` is hidden-with-reason (never fabricate a percent —
    /// CQ-P0-006 pattern). Severity: ≤ 20% warning, matching the vision-bridge precedent
    /// (VB SettingsView.swift:546 renders ≤ 20 red).
    public static func batteryDisplay(_ percent: Int?) -> GlassesTelemetryDisplay {
        guard let percent else {
            return .hidden(
                reason: "DeviceState.batteryLevel is Int? — no report yet; never fabricate a percent.",
                symbolName: "battery.100",
                severity: .informational
            )
        }
        let clamped = min(max(percent, 0), 100)
        return .visible(
            label: "\(clamped)%",
            symbolName: "battery.100",
            severity: clamped <= 20 ? .warning : .normal
        )
    }

    // MARK: StreamError (§5.2 — discriminated user-facing copy)

    /// User-facing copy per StreamError case. The §5.2 task replaces the raw
    /// `localizedDescription` with discriminated copy for thermalHot / batteryLow /
    /// peakPowerLimit / hingesClosed (and keeps the existing permission-denied copy).
    public static func streamErrorDisplay(_ kind: DATStreamErrorKind) -> GlassesTelemetryDisplay {
        switch kind {
        case .internalError:
            return .visible(label: "Glasses reported an internal error. Try reconnecting.", symbolName: "exclamationmark.triangle.fill", severity: .critical)
        case .deviceNotFound:
            return .visible(label: "Glasses not found. Make sure they are powered on and in range.", symbolName: "exclamationmark.triangle.fill", severity: .warning)
        case .deviceNotConnected:
            return .visible(label: "Glasses disconnected. Reconnect them in the Meta AI app.", symbolName: "exclamationmark.triangle.fill", severity: .warning)
        case .timeout:
            return .visible(label: "The glasses did not respond in time. Try again.", symbolName: "exclamationmark.triangle.fill", severity: .warning)
        case .videoStreamingError:
            return .visible(label: "Video streaming failed on the glasses. Restart the stream.", symbolName: "exclamationmark.triangle.fill", severity: .warning)
        case .audioStreamingError:
            return .visible(label: "Audio streaming failed on the glasses. Restart the stream.", symbolName: "exclamationmark.triangle.fill", severity: .warning)
        case .permissionDenied:
            // Exact preservation of RayBanManager's existing denial copy (behavior parity).
            return .visible(label: "Camera permission denied. Grant in Meta AI app.", symbolName: "lock.fill", severity: .warning)
        case .hingesClosed:
            // §5.2 optional discrimination — actionable copy (open the hinges to stream).
            return .visible(label: "Glasses hinges are closed. Open them to stream.", symbolName: "rectangle.compress.vertical", severity: .warning)
        case .thermalHot:
            // §5.2 heat warning — distinct from DeviceSessionError.thermalCritical (never conflate).
            return .visible(label: "Glasses are too hot to stream. Let them cool down.", symbolName: "thermometer.medium", severity: .critical)
        case .batteryLow:
            // §5.2 battery-low copy (retry/charge policy signal, not a raw description).
            return .visible(label: "Glasses battery is low. Charge them before streaming resumes.", symbolName: "battery.100.bolt", severity: .warning)
        case .peakPowerLimit:
            // §5.2 distinct copy — device-protection pause.
            return .visible(label: "Glasses hit a power limit. Streaming paused to protect the device.", symbolName: "bolt.slash.fill", severity: .critical)
        case .photoCaptureFailed:
            return .visible(label: "Photo capture failed on the glasses. Try again.", symbolName: "camera.fill", severity: .warning)
        }
    }

    // MARK: PermissionStatus (§5.1 — honest permission states)

    /// `nil` = the flow has not checked/requested yet (or errored) — honest "not verified",
    /// never a fabricated granted/denied claim. Denial is always visible and honest; the
    /// denial path never crashes (no traps in this pure layer) and never renders "granted".
    public static func permissionDisplay(_ status: DATPermissionStatus?) -> GlassesTelemetryDisplay {
        guard let status else {
            return .visible(label: "Permission not verified", symbolName: "questionmark.circle", severity: .informational)
        }
        switch status {
        case .granted:
            return .visible(label: "Camera permission granted", symbolName: "checkmark.circle", severity: .normal)
        case .denied:
            // Exact preservation of RayBanManager's existing denial copy (behavior parity).
            return .visible(label: "Camera permission denied. Grant in Meta AI app.", symbolName: "lock.fill", severity: .warning)
        }
    }
}

// MARK: - DeviceState aggregate (§5.3 struct surface)

/// One mapped row of the DeviceState aggregate: the field name + its display entry.
public struct GlassesDeviceTelemetryRow: Sendable, Equatable {
    /// DeviceState field name (stable row key for UI ForEach).
    public let field: String
    public let display: GlassesTelemetryDisplay
}

/// Platform-neutral mirror of the DAT 1.1.0 `DeviceState` struct (§5.3): every published
/// field is accounted for — the aggregate's `rows` cover all 7 fields, and unknown-valued
/// fields hide with written reasons through the same mapping layer. This is the shape a
/// future seam extension can carry end-to-end (P7-T1 handoff); today the live UI consumes
/// the P3-T1 `LiveGlassesTelemetry` snapshot plus the Bool conveniences above.
public struct GlassesDeviceTelemetrySnapshot: Sendable, Equatable {
    public var linkState: DATLinkState?
    public var compatibility: DATCompatibility?
    public var batteryLevel: Int?
    public var chargingState: DATChargingState?
    public var donState: DATDonState?
    public var hingeState: DATHingeState?
    public var thermalLevel: DATThermalLevel?

    public init(
        linkState: DATLinkState? = nil,
        compatibility: DATCompatibility? = nil,
        batteryLevel: Int? = nil,
        chargingState: DATChargingState? = nil,
        donState: DATDonState? = nil,
        hingeState: DATHingeState? = nil,
        thermalLevel: DATThermalLevel? = nil
    ) {
        self.linkState = linkState
        self.compatibility = compatibility
        self.batteryLevel = batteryLevel
        self.chargingState = chargingState
        self.donState = donState
        self.hingeState = hingeState
        self.thermalLevel = thermalLevel
    }

    /// One row per published DeviceState field, in §5.3 struct order — no silent drops.
    public var rows: [GlassesDeviceTelemetryRow] {
        [
            GlassesDeviceTelemetryRow(field: "linkState", display: GlassesTelemetryMapping.linkDisplay(linkState)),
            GlassesDeviceTelemetryRow(field: "compatibility", display: GlassesTelemetryMapping.compatibilityDisplay(compatibility)),
            GlassesDeviceTelemetryRow(field: "batteryLevel", display: GlassesTelemetryMapping.batteryDisplay(batteryLevel)),
            GlassesDeviceTelemetryRow(field: "chargingState", display: GlassesTelemetryMapping.chargingDisplay(chargingState)),
            GlassesDeviceTelemetryRow(field: "donState", display: GlassesTelemetryMapping.donDisplay(donState)),
            GlassesDeviceTelemetryRow(field: "hingeState", display: GlassesTelemetryMapping.hingeDisplay(hingeState)),
            GlassesDeviceTelemetryRow(field: "thermalLevel", display: GlassesTelemetryMapping.thermalDisplay(thermalLevel)),
        ]
    }
}