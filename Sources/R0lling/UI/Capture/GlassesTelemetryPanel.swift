import SwiftUI
import RollingCaptureKit

// P3-T3 (master plan §8): "Πλήρης εμφάνιση Meta DAT telemetry (battery, thermal, hinges,
// donned) και σωστοί permission handlers" — the full Meta DAT telemetry display surface.
//
// Design contract:
//   - EVERY label/severity comes from the PURE mapping layer (RollingCaptureKit
//     DAT/TelemetryMapping.swift), so the §5 state coverage is unit-tested on macOS
//     (Tests/RollingCaptureKitTests/TelemetryMappingTests.swift — 23 tests incl. the
//     mapping-completeness probe). The view itself is a thin, honest renderer.
//   - Simulation-safe (D4): with nil telemetry (simulation mode / no device) every row
//     renders its honest no-data state — never a fabricated value (CQ-P0-006 pattern).
//   - Permission denial renders an honest card via mapping.permissionDisplay(.denied) —
//     never a fake "granted", never a crash.
//   - The live path consumes the P3-T1 LiveGlassesTelemetry seam; its Bool/String collapse
//     (isCharging/hingesClosed/isDonned/thermalWarning) is mapped through the documented
//     Bool-convenience + thermalWarningDisplay entries. Full-fidelity DeviceState mirrors
//     are published by RayBanManager (P3-T3); extending the seam to carry them end-to-end
//     is a P7-T1 handoff (Glasses/** + AppState.swift are not owned by P3-T3 — R12).
//   - Embedding into AppState/TodayView is P7-T1 wiring; this panel is the ready surface.

/// Accessible bright red for SMALL TEXT / critical emphasis on dark capture surfaces.
/// P6-T4 contrast audit: pure `Color.red` (#FF0000) measures ~3.4:1 on R0llingTheme
/// surfaces — below the WCAG 1.4.3 4.5:1 small-text threshold; this tint measures ≥5:1
/// on bgPrimary/bgSurface composites. Used for critical telemetry values, the permission-
/// card denial icon and the mic live/armed caption. (Rings/fills that are redundant
/// decoration keep pure red — state is never conveyed by colour alone.)
let captureAccessibleRed = Color(red: 1.0, green: 0.45, blue: 0.45)

/// Severity → system color for telemetry emphasis (shared by the capture UI files).
func glassesTelemetrySeverityColor(_ severity: GlassesTelemetrySeverity) -> Color {
    switch severity {
    case .normal, .informational: return .secondary
    case .warning: return .orange
    case .critical: return captureAccessibleRed // was .red (~4.1:1 on bgPrimary, P6-T4)
    }
}

/// Full Meta DAT telemetry panel: link state, battery, charging, hinges, worn state and
/// thermal — every row mapped through GlassesTelemetryMapping (hidden states render an
/// honest no-data row with the mapping's written reason as accessibility label; nothing is
/// silently dropped). UD-1: row titles/labels are Greek literals (repo convention).
public struct GlassesTelemetryPanel: View {
    private let telemetry: LiveGlassesTelemetry?
    private let isSimulationMode: Bool
    private let cameraPermissionStatus: DATPermissionStatus?

    public init(
        telemetry: LiveGlassesTelemetry?,
        isSimulationMode: Bool = false,
        cameraPermissionStatus: DATPermissionStatus? = nil
    ) {
        self.telemetry = telemetry
        self.isSimulationMode = isSimulationMode
        self.cameraPermissionStatus = cameraPermissionStatus
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isSimulationMode {
                simulationBanner
            }
            if cameraPermissionStatus == .denied {
                // Denial path: honest, visible, actionable — never a crash, never "granted".
                GlassesPermissionStatusCard(status: .denied)
            }
            VStack(alignment: .leading, spacing: 8) {
                // UD-1: Greek row titles (the mapped display VALUES come from the
                // CaptureKit-owned GlassesTelemetryMapping — documented residual).
                row(title: "Σύνδεση", display: linkDisplay)
                row(title: "Μπαταρία", display: batteryDisplayValue)
                row(title: "Φόρτιση", display: chargingDisplayValue)
                row(title: "Αρθρώσεις", display: hingeDisplayValue)
                row(title: "Φόρεση", display: donDisplayValue)
                row(title: "Θερμοκρασία", display: thermalDisplayValue)
            }
        }
    }

    // MARK: Mapped displays (all decisions live in the pure mapping layer)

    private var linkDisplay: GlassesTelemetryDisplay {
        guard let telemetry else { return GlassesTelemetryMapping.linkDisplay(nil) }
        // GlassesLinkStateSnapshot.unknown has no DATLinkState raw value → nil mirror
        // (honest no-data), matching the P3-T1 snapshot's documented .unknown semantics.
        return GlassesTelemetryMapping.linkDisplay(DATLinkState(rawValue: telemetry.linkState.rawValue))
    }

    private var batteryDisplayValue: GlassesTelemetryDisplay {
        GlassesTelemetryMapping.batteryDisplay(telemetry?.batteryPercent)
    }

    private var chargingDisplayValue: GlassesTelemetryDisplay {
        guard let telemetry else { return GlassesTelemetryMapping.chargingDisplay(nil) }
        return GlassesTelemetryMapping.chargingDisplay(isCharging: telemetry.isCharging)
    }

    private var hingeDisplayValue: GlassesTelemetryDisplay {
        guard let telemetry else { return GlassesTelemetryMapping.hingeDisplay(nil) }
        return GlassesTelemetryMapping.hingeDisplay(hingesClosed: telemetry.hingesClosed)
    }

    private var donDisplayValue: GlassesTelemetryDisplay {
        guard let telemetry else { return GlassesTelemetryMapping.donDisplay(nil) }
        return GlassesTelemetryMapping.donDisplay(isDonned: telemetry.isDonned)
    }

    private var thermalDisplayValue: GlassesTelemetryDisplay {
        guard let telemetry else { return GlassesTelemetryMapping.thermalDisplay(nil) }
        // The seam carries the warning STRING channel; full thermal fidelity (none/light/…)
        // is published by RayBanManager.thermalLevel — P7-T1 seam-extension handoff.
        return GlassesTelemetryMapping.thermalWarningDisplay(telemetry.thermalWarning)
    }

    // MARK: Subviews

    private var simulationBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "eyeglasses")
                .accessibilityHidden(true) // decorative — the banner text carries the content
            // UD-1: Greek simulation banner (honest no-data disclosure kept).
            Text("Λειτουργία προσομοίωσης — δεν υπάρχει συνδεδεμένη συσκευή γυαλιών. Οι γραμμές τηλεμετρίας εμφανίζουν ειλικρινείς καταστάσεις χωρίς δεδομένα.")
                .font(.caption)
        }
        .foregroundStyle(.secondary)
    }

    private func row(title: String, display: GlassesTelemetryDisplay) -> some View {
        HStack(spacing: 8) {
            Image(systemName: display.symbolName)
                .foregroundStyle(glassesTelemetrySeverityColor(display.severity))
                .frame(width: 20)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if display.isHidden {
                // Hidden-with-reason states: honest no-data label + the mapping's written
                // reason exposed to accessibility (no silent drops). UD-1: Greek.
                Text("Δεν αναφέρθηκε")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel("\(title): δεν αναφέρθηκε. \(display.hiddenReason ?? "")")
            } else {
                Text(display.label ?? "")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(glassesTelemetrySeverityColor(display.severity))
            }
        }
        .accessibilityElement(children: .combine)
    }
}