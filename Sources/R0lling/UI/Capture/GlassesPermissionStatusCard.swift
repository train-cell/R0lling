import SwiftUI
import RollingCaptureKit

// P3-T3 (master plan §8): correct permission handlers — the honest camera-permission UI
// state. Contract: denial paths never crash and never report a fake "granted"; every state
// (granted / denied / not-verified) renders through mapping.permissionDisplay (§5.1).
//
// The DAT permission FLOWS live in RayBanManager (RollingCaptureKit/DAT — owned by P3-T3):
//   - start() checks/requests camera permission before attaching the stream and publishes
//     `cameraPermissionStatus` (nil = not checked yet, honest);
//   - the denial path sets connectionStatus = .error with the mapping's denial copy and
//     returns cleanly (no crash);
//   - `requestCameraPermission()` is the additive seam method for re-checks/re-requests.
// LiveMetaGlassesAdapter.requestCameraPermissionAfterUserConfirmation() is a documented
// no-op (Glasses/** not owned by P3-T3) — wiring it to RayBanManager.requestCameraPermission()
// is a P7-T1 handoff (documented in docs/merge-evidence/P3-T3/README.md).
// DAT `.microphone` permission is never requested anywhere in R0lling (no DAT audio
// streaming wired) — finding documented in the evidence README; this card is camera-only.

/// Honest camera-permission status card: granted (normal), denied (visible + actionable
/// guidance + optional re-check action), or not-verified (nil — honest, never assumed).
public struct GlassesPermissionStatusCard: View {
    private let status: DATPermissionStatus?
    private var onRetry: (() -> Void)?

    public init(status: DATPermissionStatus?, onRetry: (() -> Void)? = nil) {
        self.status = status
        self.onRetry = onRetry
    }

    public var body: some View {
        let display = GlassesTelemetryMapping.permissionDisplay(status)
        HStack(spacing: 10) {
            Image(systemName: display.symbolName)
                .foregroundStyle(glassesTelemetrySeverityColor(display.severity))
            VStack(alignment: .leading, spacing: 2) {
                Text(display.label ?? "")
                    .font(.subheadline.weight(.medium))
                if status == .denied {
                    // Actionable guidance — the denial is honest AND recoverable. UD-1: Greek.
                    Text("Ανοίξτε την εφαρμογή Meta AI για να παραχωρήσετε πρόσβαση στην κάμερα, μετά επανασυνδέστε τα γυαλιά.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if status == .denied, let onRetry {
                Button("Επανέλεγχος", action: onRetry) // UD-1
                    .font(.caption)
            }
        }
        .accessibilityElement(children: .combine)
    }
}