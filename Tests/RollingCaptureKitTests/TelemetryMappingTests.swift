import XCTest
@testable import RollingCaptureKit

// P3-T3 telemetry mapping tests (master plan §8: "Πλήρης εμφάνιση Meta DAT telemetry
// (battery, thermal, hinges, donned) και σωστοί permission handlers"). Contract:
// EVERY published DAT state has a UI mapping OR an explicit hidden-with-reason entry;
// permission-denial paths never crash and never report a fake "granted".
//
// Source of truth (R9 — zero guessing): the verified DAT 1.1.0 case lists in
// docs/MERGE_DAT_1_1_0_NOTES.md §5, cross-checked against the MWDATCore/MWDATCamera
// 1.1.0 .swiftinterface in the package checkouts:
//   - LinkState: disconnected / connecting / connected                      (§5.3)
//   - ChargingState: unknown / charging / notCharging                       (§5.3)
//   - DonState: unknown / doffed / donned                                   (§5.3)
//   - HingeState: unknown / closed / open                                   (§5.3)
//   - ThermalLevel: unknown / none / light / moderate / severe / critical /
//                   emergency / shutdown                                    (§5.3)
//   - DeviceState struct fields: linkState, compatibility, batteryLevel(Int?),
//     chargingState, donState, hingeState, thermalLevel                     (§5.3)
//   - Compatibility: undefined / compatible / deviceUpdateRequired /
//     sdkUpdateRequired                                                     (swiftinterface)
//   - StreamError: internalError, deviceNotFound, deviceNotConnected, timeout,
//     videoStreamingError, audioStreamingError, permissionDenied, hingesClosed,
//     thermalHot, batteryLow, peakPowerLimit, photoCaptureFailed            (§5.2)
//   - PermissionStatus: granted / denied                                    (§5.1)
//
// The mapping layer under test (Sources/RollingCaptureKit/DAT/TelemetryMapping.swift)
// is pure Foundation — no MWDAT/UIKit dependencies — so every state is testable on
// macOS. RayBanManager itself stays MWDAT-guarded (iOS-only) and is never instantiated here.

final class TelemetryMappingTests: XCTestCase {

    // MARK: - LinkState (§5.3 — 3 cases, all mapped)

    func testLinkStateAllCasesMapped() {
        XCTAssertEqual(DATLinkState.allCases.count, 3, "§5.3 verifies exactly 3 LinkState cases")
        for state in DATLinkState.allCases {
            let display = GlassesTelemetryMapping.linkDisplay(state)
            XCTAssertFalse(display.isHidden, "LinkState.\(state) must be user-visible")
            XCTAssertFalse(display.label?.isEmpty ?? true, "LinkState.\(state) needs a non-empty label")
            XCTAssertFalse(display.symbolName.isEmpty, "LinkState.\(state) needs an SF Symbol")
        }
        XCTAssertEqual(GlassesTelemetryMapping.linkDisplay(.disconnected).label, "Not connected")
        XCTAssertEqual(GlassesTelemetryMapping.linkDisplay(.connecting).label, "Connecting…")
        XCTAssertEqual(GlassesTelemetryMapping.linkDisplay(.connected).label, "Connected")
    }

    func testLinkDisplayNilDegradesGracefully() {
        // nil = the transport has not reported a link state yet (no crash, no fake value).
        let display = GlassesTelemetryMapping.linkDisplay(nil)
        XCTAssertTrue(display.isHidden)
        XCTAssertNotNil(display.hiddenReason)
        XCTAssertFalse(display.hiddenReason?.isEmpty ?? true)
    }

    // MARK: - ChargingState (§5.3 — 3 cases; unknown hidden-with-reason)

    func testChargingStateMapping() {
        XCTAssertEqual(DATChargingState.allCases.count, 3)
        let charging = GlassesTelemetryMapping.chargingDisplay(.charging)
        XCTAssertFalse(charging.isHidden)
        XCTAssertEqual(charging.label, "Charging")
        let notCharging = GlassesTelemetryMapping.chargingDisplay(.notCharging)
        XCTAssertFalse(notCharging.isHidden)
        XCTAssertEqual(notCharging.label, "Not charging")
        // unknown is the SDK pre-report sentinel → hidden WITH a written reason.
        let unknown = GlassesTelemetryMapping.chargingDisplay(.unknown)
        XCTAssertTrue(unknown.isHidden, "ChargingState.unknown must not imply a measurement")
        XCTAssertFalse(unknown.hiddenReason?.isEmpty ?? true, "hidden states carry a documented reason")
    }

    func testChargingDisplayBoolCollapseMatchesSeamDefault() {
        // The P3-T1 LiveGlassesTransport seam collapses ChargingState to Bool;
        // the convenience mapping must document and match that collapse.
        XCTAssertEqual(GlassesTelemetryMapping.chargingDisplay(isCharging: true).label, "Charging")
        XCTAssertEqual(GlassesTelemetryMapping.chargingDisplay(isCharging: false).label, "Not charging")
    }

    // MARK: - DonState (§5.3 — 3 cases; unknown hidden-with-reason)

    func testDonStateMapping() {
        XCTAssertEqual(DATDonState.allCases.count, 3)
        XCTAssertFalse(GlassesTelemetryMapping.donDisplay(.donned).isHidden)
        XCTAssertEqual(GlassesTelemetryMapping.donDisplay(.donned).label, "Worn")
        XCTAssertFalse(GlassesTelemetryMapping.donDisplay(.doffed).isHidden)
        XCTAssertEqual(GlassesTelemetryMapping.donDisplay(.doffed).label, "Doffed (not worn)")
        let unknown = GlassesTelemetryMapping.donDisplay(.unknown)
        XCTAssertTrue(unknown.isHidden, "DonState.unknown must not claim a wear state")
        XCTAssertFalse(unknown.hiddenReason?.isEmpty ?? true)
    }

    func testDonDisplayBoolCollapseMatchesSeamDefault() {
        // RayBanManager treats DonState.unknown as donned (default true) — the seam
        // collapse is documented here; false maps to the doffed display.
        XCTAssertEqual(GlassesTelemetryMapping.donDisplay(isDonned: true).label, "Worn")
        XCTAssertEqual(GlassesTelemetryMapping.donDisplay(isDonned: false).label, "Doffed (not worn)")
    }

    // MARK: - HingeState (§5.3 — 3 cases; unknown hidden-with-reason)

    func testHingeStateMapping() {
        XCTAssertEqual(DATHingeState.allCases.count, 3)
        let closed = GlassesTelemetryMapping.hingeDisplay(.closed)
        XCTAssertFalse(closed.isHidden)
        XCTAssertEqual(closed.label, "Hinges closed")
        XCTAssertEqual(closed.severity, .warning, "closed hinges block streaming (StreamError.hingesClosed)")
        let open = GlassesTelemetryMapping.hingeDisplay(.open)
        XCTAssertFalse(open.isHidden)
        XCTAssertEqual(open.label, "Hinges open")
        XCTAssertEqual(open.severity, .normal)
        let unknown = GlassesTelemetryMapping.hingeDisplay(.unknown)
        XCTAssertTrue(unknown.isHidden, "HingeState.unknown must not claim a hinge position")
        XCTAssertFalse(unknown.hiddenReason?.isEmpty ?? true)
    }

    func testHingeDisplayBoolCollapseMatchesSeamDefault() {
        XCTAssertEqual(GlassesTelemetryMapping.hingeDisplay(hingesClosed: true).label, "Hinges closed")
        XCTAssertEqual(GlassesTelemetryMapping.hingeDisplay(hingesClosed: false).label, "Hinges open")
    }

    // MARK: - ThermalLevel (§5.3 — 8 cases; unknown hidden-with-reason)

    func testThermalLevelAllEightCasesMapped() {
        XCTAssertEqual(
            DATThermalLevel.allCases.count, 8,
            "§5.3 verifies exactly 8 ThermalLevel cases (unknown…shutdown)"
        )
        for level in DATThermalLevel.allCases where level != .unknown {
            let display = GlassesTelemetryMapping.thermalDisplay(level)
            XCTAssertFalse(display.isHidden, "ThermalLevel.\(level) must be user-visible")
            XCTAssertFalse(display.label?.isEmpty ?? true, "ThermalLevel.\(level) needs a label")
        }
        let unknown = GlassesTelemetryMapping.thermalDisplay(.unknown)
        XCTAssertTrue(unknown.isHidden, "ThermalLevel.unknown must not fabricate a temperature reading")
        XCTAssertFalse(unknown.hiddenReason?.isEmpty ?? true)
    }

    func testThermalLabelsAreDistinctAndSeverityEscalates() {
        // Distinct user-facing copy per level (no two levels share a label).
        let labels = DATThermalLevel.allCases
            .filter { $0 != .unknown }
            .map { GlassesTelemetryMapping.thermalDisplay($0).label }
        XCTAssertEqual(Set(labels).count, labels.count, "every thermal level needs distinct copy")
        // Severity escalates with heat: none < light < moderate/severe < critical+.
        // Explicit DATThermalLevel.none — bare `.none` at an optional-typed argument binds
        // to Optional.none (nil), not the enum case.
        XCTAssertEqual(GlassesTelemetryMapping.thermalDisplay(DATThermalLevel.none).severity, .normal)
        XCTAssertEqual(GlassesTelemetryMapping.thermalDisplay(.light).severity, .informational)
        XCTAssertEqual(GlassesTelemetryMapping.thermalDisplay(.moderate).severity, .warning)
        XCTAssertEqual(GlassesTelemetryMapping.thermalDisplay(.severe).severity, .warning)
        for level: DATThermalLevel in [.critical, .emergency, .shutdown] {
            XCTAssertEqual(
                GlassesTelemetryMapping.thermalDisplay(level).severity, .critical,
                "ThermalLevel.\(level) is a critical device-protection state"
            )
        }
    }

    func testThermalWarningTextPreservesRayBanManagerSemantics() {
        // Backward compatibility: RayBanManager's published thermalWarning strings
        // (RayBanManager.swift applyDeviceTelemetry) must stay byte-identical —
        // the mapping layer is now their single source of truth.
        XCTAssertEqual(GlassesTelemetryMapping.thermalWarningText(.moderate), "Glasses warm")
        XCTAssertEqual(GlassesTelemetryMapping.thermalWarningText(.severe), "Glasses hot")
        XCTAssertEqual(GlassesTelemetryMapping.thermalWarningText(.critical), "Glasses overheating")
        XCTAssertEqual(GlassesTelemetryMapping.thermalWarningText(.emergency), "Glasses overheating")
        XCTAssertEqual(GlassesTelemetryMapping.thermalWarningText(.shutdown), "Glasses overheating")
        // light/none/unknown produce no WARNING (light stays visible via thermalDisplay).
        XCTAssertNil(GlassesTelemetryMapping.thermalWarningText(.light))
        XCTAssertNil(GlassesTelemetryMapping.thermalWarningText(.none))
        XCTAssertNil(GlassesTelemetryMapping.thermalWarningText(.unknown))
        XCTAssertNil(GlassesTelemetryMapping.thermalWarningText(nil))
    }

    func testThermalWarningDisplayMapsSeamWarningChannel() {
        // The P3-T1 seam carries the thermal WARNING string (LiveGlassesTelemetry.thermalWarning).
        // A non-nil warning renders as-is with .warning severity; nil renders the honest
        // "no warning reported" state (the seam cannot distinguish none/light/unknown —
        // full fidelity via RayBanManager.thermalLevel, P7-T1 seam-extension handoff).
        let warning = GlassesTelemetryMapping.thermalWarningDisplay("Glasses warm")
        XCTAssertFalse(warning.isHidden)
        XCTAssertEqual(warning.label, "Glasses warm")
        XCTAssertEqual(warning.severity, .warning)
        let none = GlassesTelemetryMapping.thermalWarningDisplay(nil)
        XCTAssertFalse(none.isHidden, "no-warning is an honest visible state, not a crash")
        XCTAssertEqual(none.severity, .informational)
        XCTAssertFalse(none.label?.isEmpty ?? true)
    }

    // MARK: - Battery (DeviceState.batteryLevel: Int? — §5.3)

    func testBatteryDisplayNilIsHiddenWithReasonNeverFabricated() {
        let display = GlassesTelemetryMapping.batteryDisplay(nil)
        XCTAssertTrue(display.isHidden, "no battery report → honest no-data, never a fake percent")
        XCTAssertFalse(display.hiddenReason?.isEmpty ?? true)
    }

    func testBatteryDisplayValuesAndSeverity() {
        XCTAssertEqual(GlassesTelemetryMapping.batteryDisplay(100).label, "100%")
        XCTAssertEqual(GlassesTelemetryMapping.batteryDisplay(100).severity, .normal)
        XCTAssertEqual(GlassesTelemetryMapping.batteryDisplay(54).label, "54%")
        // vision-bridge precedent: battery ≤ 20 renders red/warning (VB SettingsView.swift:546).
        XCTAssertEqual(GlassesTelemetryMapping.batteryDisplay(20).severity, .warning)
        XCTAssertEqual(GlassesTelemetryMapping.batteryDisplay(5).severity, .warning)
        XCTAssertEqual(GlassesTelemetryMapping.batteryDisplay(0).label, "0%")
    }

    // MARK: - Compatibility (DeviceState.compatibility — §5.3 field; cases verified in swiftinterface)

    func testCompatibilityAllCasesMapped() {
        XCTAssertEqual(DATCompatibility.allCases.count, 4)
        for compat in DATCompatibility.allCases {
            let display = GlassesTelemetryMapping.compatibilityDisplay(compat)
            XCTAssertFalse(display.isHidden, "Compatibility.\(compat) must be user-visible")
            XCTAssertFalse(display.label?.isEmpty ?? true)
        }
        XCTAssertEqual(
            GlassesTelemetryMapping.compatibilityDisplay(.deviceUpdateRequired).severity, .warning,
            "a required glasses-app update is actionable for the user"
        )
    }

    // MARK: - StreamError (§5.2 — 12 verified cases; thermalHot/batteryLow/peakPowerLimit/hingesClosed discriminated)

    func testStreamErrorAllTwelveCasesMappedWithDistinctCopy() {
        XCTAssertEqual(
            DATStreamErrorKind.allCases.count, 12,
            "§5.2 verifies exactly 12 StreamError cases (MWDATCamera swiftinterface:458-470)"
        )
        var labels: [String] = []
        for kind in DATStreamErrorKind.allCases {
            let display = GlassesTelemetryMapping.streamErrorDisplay(kind)
            XCTAssertFalse(display.isHidden, "StreamError.\(kind) must surface to the user")
            let label = try? XCTUnwrap(display.label)
            XCTAssertFalse(label?.isEmpty ?? true, "StreamError.\(kind) needs user-facing copy")
            labels.append(label ?? "")
        }
        // Distinct copy per case — the §5.2 task replaces raw localizedDescription
        // with discriminated UX copy, so no two cases may share a label.
        XCTAssertEqual(Set(labels).count, 12, "every StreamError case needs distinct copy")
    }

    func testStreamErrorSectionFiveTwoDiscriminatedCases() {
        // §5.2: thermalHot / batteryLow / peakPowerLimit (and optionally hingesClosed)
        // must be discriminated into user-facing telemetry instead of a raw description.
        let thermalHot = GlassesTelemetryMapping.streamErrorDisplay(.thermalHot)
        XCTAssertFalse(thermalHot.isHidden)
        XCTAssertEqual(thermalHot.severity, .critical, "thermal refusal blocks streaming — critical copy")
        let batteryLow = GlassesTelemetryMapping.streamErrorDisplay(.batteryLow)
        XCTAssertFalse(batteryLow.isHidden)
        XCTAssertEqual(batteryLow.severity, .warning)
        let peakPower = GlassesTelemetryMapping.streamErrorDisplay(.peakPowerLimit)
        XCTAssertFalse(peakPower.isHidden)
        XCTAssertEqual(peakPower.severity, .critical)
        let hingesClosed = GlassesTelemetryMapping.streamErrorDisplay(.hingesClosed)
        XCTAssertFalse(hingesClosed.isHidden)
        XCTAssertEqual(hingesClosed.severity, .warning, "actionable: open the hinges to stream")
        // The four discriminated labels must be distinct from each other.
        let discriminated = [thermalHot, batteryLow, peakPower, hingesClosed].compactMap(\.label)
        XCTAssertEqual(Set(discriminated).count, 4)
    }

    func testStreamErrorPermissionDeniedKeepsExistingCopy() {
        // Behavior preservation: RayBanManager's existing denial copy stays the
        // mapping's source of truth (no user-visible churn on this path).
        let display = GlassesTelemetryMapping.streamErrorDisplay(.permissionDenied)
        XCTAssertEqual(display.label, "Camera permission denied. Grant in Meta AI app.")
    }

    // MARK: - PermissionStatus (§5.1 — granted / denied; denial never crashes, never fake-granted)

    func testPermissionStatusMapping() {
        XCTAssertEqual(DATPermissionStatus.allCases.count, 2)
        let granted = GlassesTelemetryMapping.permissionDisplay(.granted)
        XCTAssertFalse(granted.isHidden)
        XCTAssertEqual(granted.label, "Camera permission granted")
        XCTAssertEqual(granted.severity, .normal)

        let denied = GlassesTelemetryMapping.permissionDisplay(.denied)
        XCTAssertFalse(denied.isHidden, "denial must be an honest visible state")
        XCTAssertEqual(denied.label, "Camera permission denied. Grant in Meta AI app.")
        XCTAssertNotEqual(denied.label, granted.label, "denial must never report a fake granted state")
        XCTAssertEqual(denied.severity, .warning)
    }

    func testPermissionDisplayNilMeansNotVerified() {
        // nil = the flow has not checked/requested yet (or errored) — honest "not verified",
        // never a fabricated granted/denied claim.
        let display = GlassesTelemetryMapping.permissionDisplay(nil)
        XCTAssertFalse(display.isHidden)
        XCTAssertEqual(display.severity, .informational)
        XCTAssertFalse(display.label?.isEmpty ?? true)
    }

    // MARK: - Denial-path no-crash proof (in-suite; G4(c) substitution for the blocked manual matrix)

    func testDenialPathsNeverCrashAndStayHonest() {
        // Simulated denial inputs through every mapping entry point that can receive
        // one: no traps, no throws, honest labels. (The real RayBanManager denial path
        // sets connectionStatus = .error and returns — it never force-unwraps or traps;
        // that code is MWDAT-guarded and covered by the sim-build compile gate.)
        let denialDisplays: [GlassesTelemetryDisplay] = [
            GlassesTelemetryMapping.permissionDisplay(.denied),
            GlassesTelemetryMapping.streamErrorDisplay(.permissionDenied),
        ]
        for display in denialDisplays {
            XCTAssertFalse(display.isHidden)
            let label = display.label ?? ""
            XCTAssertFalse(label.isEmpty)
            XCTAssertTrue(
                label.lowercased().contains("denied") || label.lowercased().contains("permission"),
                "denial copy must be honest about the denial: \(label)"
            )
            XCTAssertFalse(
                label == GlassesTelemetryMapping.permissionDisplay(.granted).label,
                "a denial must never render as granted"
            )
        }
    }

    // MARK: - Mapping-completeness probe (G4(a) — no silent drops; every §5 state accounted for)

    func testMappingCompletenessProbeEveryStateAccountedFor() throws {
        // Standalone-probe semantics as an in-suite test: EVERY case of EVERY mirror
        // enum (the verified §5 surface) must produce either a non-empty display label
        // or a documented hidden reason. A silent drop fails this probe.
        func assertAccountedFor(_ display: GlassesTelemetryDisplay, context: String) throws {
            // Invariant: hidden ⇔ label == nil ⇔ hiddenReason non-empty.
            XCTAssertEqual(display.isHidden, display.label == nil, "\(context): label/hidden invariant")
            if display.isHidden {
                let reason = display.hiddenReason ?? ""
                XCTAssertFalse(reason.isEmpty, "\(context): hidden state must carry a written reason")
            } else {
                XCTAssertFalse(display.label?.isEmpty ?? true, "\(context): visible state must carry a label")
            }
        }

        var accountedCount = 0
        for state in DATLinkState.allCases {
            try assertAccountedFor(GlassesTelemetryMapping.linkDisplay(state), context: "LinkState.\(state)")
            accountedCount += 1
        }
        for state in DATChargingState.allCases {
            try assertAccountedFor(GlassesTelemetryMapping.chargingDisplay(state), context: "ChargingState.\(state)")
            accountedCount += 1
        }
        for state in DATDonState.allCases {
            try assertAccountedFor(GlassesTelemetryMapping.donDisplay(state), context: "DonState.\(state)")
            accountedCount += 1
        }
        for state in DATHingeState.allCases {
            try assertAccountedFor(GlassesTelemetryMapping.hingeDisplay(state), context: "HingeState.\(state)")
            accountedCount += 1
        }
        for level in DATThermalLevel.allCases {
            try assertAccountedFor(GlassesTelemetryMapping.thermalDisplay(level), context: "ThermalLevel.\(level)")
            accountedCount += 1
        }
        for compat in DATCompatibility.allCases {
            try assertAccountedFor(GlassesTelemetryMapping.compatibilityDisplay(compat), context: "Compatibility.\(compat)")
            accountedCount += 1
        }
        for kind in DATStreamErrorKind.allCases {
            try assertAccountedFor(GlassesTelemetryMapping.streamErrorDisplay(kind), context: "StreamError.\(kind)")
            accountedCount += 1
        }
        for status in DATPermissionStatus.allCases {
            try assertAccountedFor(GlassesTelemetryMapping.permissionDisplay(status), context: "PermissionStatus.\(status)")
            accountedCount += 1
        }
        // Pinned totals: the verified §5/§5.1/§5.2 surface is 38 enum cases
        // (3+3+3+3+8+4+12+2). Any mirror drift fails the count assertion.
        XCTAssertEqual(accountedCount, 38, "mapping table must account for all 38 verified enum cases")

        // Nil-input degradation is part of the surface: every optional entry point
        // answers without crashing.
        _ = GlassesTelemetryMapping.linkDisplay(nil)
        _ = GlassesTelemetryMapping.chargingDisplay(nil)
        _ = GlassesTelemetryMapping.donDisplay(nil)
        _ = GlassesTelemetryMapping.hingeDisplay(nil)
        _ = GlassesTelemetryMapping.thermalDisplay(nil)
        _ = GlassesTelemetryMapping.compatibilityDisplay(nil)
        _ = GlassesTelemetryMapping.batteryDisplay(nil)
        _ = GlassesTelemetryMapping.permissionDisplay(nil)
    }

    // MARK: - DeviceState aggregate (struct surface — §5.3)

    func testDeviceStateSnapshotCoversEveryField() {
        // The DeviceState struct (§5.3) exposes 6 telemetry fields + compatibility.
        // The aggregate snapshot mirrors them and its rows account for every field —
        // no published DeviceState field may be silently dropped.
        let snapshot = GlassesDeviceTelemetrySnapshot(
            linkState: .connected,
            compatibility: .compatible,
            batteryLevel: 82,
            chargingState: .notCharging,
            donState: .donned,
            hingeState: .open,
            thermalLevel: DATThermalLevel.none // explicit — bare `.none` would bind to Optional.none
        )
        let rows = snapshot.rows
        // One row per DeviceState field (6) — compatibility included.
        XCTAssertEqual(rows.count, 7, "DeviceState has 7 published fields (incl. compatibility)")
        let visibleLabels = rows.compactMap { $0.display.label }
        XCTAssertTrue(visibleLabels.contains("Connected"))
        XCTAssertTrue(visibleLabels.contains("82%"))
        XCTAssertTrue(visibleLabels.contains("Worn"))
        XCTAssertTrue(visibleLabels.contains("Hinges open"))
        XCTAssertTrue(visibleLabels.contains("Normal temperature"), "thermalLevel .none must render, not bind to nil")
        // Unknown-valued fields hide with reasons inside the aggregate too.
        let unknownSnapshot = GlassesDeviceTelemetrySnapshot()
        XCTAssertTrue(unknownSnapshot.rows.contains { $0.display.isHidden })
    }
}