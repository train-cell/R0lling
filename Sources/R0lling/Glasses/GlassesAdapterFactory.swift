import Foundation
import RollingCaptureKit

// P3-T1 (master plan §8): adapter selection for the Meta glasses stack.
//
// Contract: "Conforms στο MetaGlassesAdapterProtocol · ο simulation adapter παραμένει
// ανέπαφος · επιλογή μέσω AppState.isSimulationMode/availability."
//   - simulationModeRequested mirrors the existing AppState.isSimulationMode flag
//     (AppState.swift:26, default true). AppState itself is NOT owned by P3-T1; wiring
//     this factory into AppState construction is a documented P7-T1 handoff item.
//   - Availability = DAT modules importable (LiveGlassesAvailability.isDATLinked, which
//     is false in macOS/non-DAT builds). Registration state is surfaced through
//     `registrationState` for UI/handoff use but does NOT gate selection: per the §4.3
//     reference pattern both `.available` and `.unavailable` start the registration flow,
//     and the live adapter's transport (RayBanManager) runs that flow inside connect —
//     gating selection on registration would strand users in simulation and diverge from
//     the proven bridge behavior (MetaDATStreamBridge.swift:209-223).
//   - D4: simulation remains the default fallback — MetaGlassesAdapter is untouched and
//     is returned whenever live selection is not possible or not requested.

public enum GlassesAdapterFactory {

    /// True when a live DAT glasses connection can be selected in this build
    /// (both MWDATCore and MWDATCamera linked). False on macOS test builds.
    public static var isLiveGlassesAvailable: Bool {
        LiveGlassesAvailability.isDATLinked
    }

    /// Normalized Meta AI registration state: "registered" / "registering" /
    /// "available" / "unavailable" (docs/MERGE_DAT_1_1_0_NOTES.md §4.1). Informational
    /// for the UI layer (P7-T1); never gates selection (see file header).
    public static var registrationState: String {
        LiveGlassesAvailability.normalizedRegistrationState
    }

    /// Selects the glasses adapter implementation.
    /// - Parameter simulationModeRequested: the existing simulation-mode flag
    ///   (AppState.isSimulationMode). `true` → the untouched simulation adapter.
    /// - Returns: `LiveMetaGlassesAdapter` only when live was requested AND the DAT
    ///   modules are linked; otherwise the simulation adapter (D4 default fallback).
    /// - Isolation: @MainActor because the real RayBanManager (a MainActor ObservableObject)
    ///   is constructed here on DAT-linked builds; the selection call site (AppState, P7-T1)
    ///   is MainActor anyway.
    @MainActor
    public static func makeAdapter(
        simulationModeRequested: Bool,
        bufferService: (any RollingBufferServiceProtocol)? = nil,
        initialBufferTargetSeconds: Double = 10.0
    ) -> any MetaGlassesAdapterProtocol {
        #if canImport(MWDATCore) && canImport(MWDATCamera)
        if !simulationModeRequested, LiveGlassesAvailability.isDATLinked {
            return LiveMetaGlassesAdapter(
                frameSource: RayBanManager(),
                bufferService: bufferService,
                initialBufferTargetSeconds: initialBufferTargetSeconds
            )
        }
        #endif
        // D4 default fallback: the simulation adapter (untouched, always available).
        return MetaGlassesAdapter(
            bufferService: bufferService,
            initialBufferTargetSeconds: initialBufferTargetSeconds
        )
    }
}