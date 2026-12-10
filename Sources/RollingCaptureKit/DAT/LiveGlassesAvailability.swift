import Foundation

#if canImport(MWDATCore) && canImport(MWDATCamera)
import MWDATCore

/// P3-T1 (master plan §8): DAT availability probe for the R0lling Glasses selection factory.
///
/// The Meta Wearables SDK types must not cross the CaptureKit boundary (plan §4: R0lling
/// never imports MWDATCore/MWDATCamera directly), so registration state is normalized to a
/// platform-neutral string here. The vocabulary mirrors `RegistrationState`
/// (docs/MERGE_DAT_1_1_0_NOTES.md §4.1: unavailable / available / registering / registered —
/// identical in DAT 1.0.1 and 1.1.0) and the RayBanManager registration mapping
/// (RayBanManager.swift `applyRegistrationState`).
public enum LiveGlassesAvailability {

    /// True when both DAT modules (MWDATCore + MWDATCamera) are linked into this build.
    /// Inside the `canImport` guard below this is always true; the macOS branch returns false.
    public static var isDATLinked: Bool { true }

    /// Current Meta AI registration state, normalized: "registered" / "registering" /
    /// "available" / "unavailable". Exhaustive switch per the §4.3 reference pattern.
    public static var normalizedRegistrationState: String {
        switch Wearables.shared.registrationState {
        case .registered: return "registered"
        case .registering: return "registering"
        case .available: return "available"
        case .unavailable: return "unavailable"
        @unknown default: return "unavailable"
        }
    }

    /// Convenience: true only when the app is fully registered with Meta AI.
    public static var isRegistered: Bool {
        normalizedRegistrationState == "registered"
    }
}

#else

/// macOS / non-DAT build: no Meta Wearables SDK is linked, so live glasses are never
/// available and the selection factory keeps simulation as the default fallback (D4).
public enum LiveGlassesAvailability {

    public static var isDATLinked: Bool { false }

    public static var normalizedRegistrationState: String { "unavailable" }

    public static var isRegistered: Bool { false }
}

#endif