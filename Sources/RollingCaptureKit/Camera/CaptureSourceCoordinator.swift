import Foundation

// P3-T2 (master plan §8): "Ένα ενεργό capture source· μετάβαση με ασφαλή τερματισμό
// του προηγούμενου· JPEG output" — ONE active capture source at a time; switching
// tears down the previous source safely (no double-start, no zombie session).
//
// Scope note: this coordinator owns CAMERA SOURCE switching (iPhone camera ↔
// Ray-Ban DAT camera) for capture/snap flows. It deliberately does NOT duplicate
// P3-T1's adapter selection (GlassesAdapterFactory chooses simulation vs live
// glasses adapters); wiring the coordinator into CaptureSessionViewModel /
// AppState is a P7-T1 handoff item (those files are not owned by P3-T2).
//
// Behavioral oracle: the current ad-hoc flow in CaptureSessionViewModel.swift —
// switchFrameSource() (:374-387) stops BOTH managers then starts the active one,
// and disconnect() (:313-323) stops both. The coordinator generalizes that
// pattern into an enforced invariant with a teardown-completeness guard the
// ad-hoc flow lacks. FrameSource lifecycle semantics pinned by
// FrameSourceContractTests.swift (idempotent start, synchronous stop).

/// Optional capability: a frame source that can produce a true high-resolution
/// snapshot. `RayBanManager` satisfies this structurally on DAT-linked builds
/// (`captureHighResPhoto()` — `stream.capturePhoto(format: .jpeg)` with the SDK's
/// 10s timeout and a 3.5s app-level fallback to `latestFrame`;
/// docs/MERGE_DAT_1_1_0_NOTES.md §2 B5 / §5.4). Sources without the capability
/// (e.g. `CameraManager`, whose pipeline frames are already JPEG-encoded) fall
/// back to `FrameSource.consumeFrame()`.
@MainActor
public protocol HighResPhotoSource: FrameSource {
    func captureHighResPhoto() async -> Data?
}

/// Single owner of the "exactly one active capture source" invariant.
///
/// Invariants enforced (pinned by Tests/RollingCaptureKitTests/CameraSourceSwitchingTests.swift):
/// - **No double-start:** activating the already-active, running source is a no-op.
/// - **Safe teardown on switch:** before a new source starts, EVERY registered
///   source that still reports `isRunning` is stopped and verified stopped; a
///   source whose `stop()` leaves it running (zombie) blocks the switch with
///   `.teardownIncomplete` instead of creating two concurrent sessions.
/// - **Known state on failure:** if the new source's `start()` throws, no source
///   is active afterwards (`activeSourceType == nil`) and the error propagates.
/// - **JPEG output:** `captureHighResPhoto()` returns the active source's photo
///   bytes verbatim (high-res path when available, otherwise the JPEG pipeline
///   frame); it never fabricates or re-encodes image data.
///
/// Bookkeeping semantics: `activeSourceType` records the SELECTED source; liveness
/// is the source's own `isRunning`/`connectionStatus` surface (a source whose
/// start() succeeded but failed internally — e.g. RayBanManager's not-registered
/// path — reports that through its status, exactly as the current app flow does).
@MainActor
public final class CaptureSourceCoordinator {

    public enum CoordinatorError: Error, Equatable, LocalizedError {
        /// The requested source type was not registered with this coordinator.
        case sourceNotRegistered(FrameSourceType)
        /// The previous source's stop() did not clear isRunning — refusing to start
        /// a second session while one may still be alive (zombie guard).
        case teardownIncomplete(FrameSourceType)

        public var errorDescription: String? {
            switch self {
            case .sourceNotRegistered(let type):
                return "Capture source '\(type.rawValue)' is not registered with the coordinator"
            case .teardownIncomplete(let type):
                return "Capture source '\(type.rawValue)' did not stop cleanly — switch refused to avoid two active sessions"
            }
        }
    }

    private let sourcesByType: [FrameSourceType: any FrameSource]

    /// The currently selected source type; nil when idle (nothing active).
    public private(set) var activeSourceType: FrameSourceType?

    /// The currently selected source, or nil when idle.
    public var activeSource: (any FrameSource)? {
        guard let type = activeSourceType else { return nil }
        return sourcesByType[type]
    }

    /// Registers the sources this coordinator enforces exclusivity over.
    /// Duplicate source types: the last entry wins (the app registers exactly one
    /// iPhone camera and one Ray-Ban DAT source — CaptureSessionViewModel.swift:75-76).
    public init(sources: [any FrameSource]) {
        var map: [FrameSourceType: any FrameSource] = [:]
        for source in sources {
            map[source.sourceType] = source
        }
        sourcesByType = map
    }

    /// Single entry point for source activation (the generalized switchFrameSource).
    ///
    /// - Idempotent when `type` is already active AND running (no double-start).
    /// - Otherwise stops every registered source still running, verifies the
    ///   teardown completed, then starts `type`. Throws `.teardownIncomplete` if a
    ///   zombie is detected (the new source is NEVER started in that case), or the
    ///   source's own start error (leaving a known idle state: nothing active).
    public func activate(_ type: FrameSourceType) throws {
        guard let source = sourcesByType[type] else {
            throw CoordinatorError.sourceNotRegistered(type)
        }
        // No double-start: target already active and running → no-op.
        if activeSourceType == type, source.isRunning { return }

        // Safe teardown FIRST: stop every registered source that still reports
        // running, and verify each one actually stopped. Checking ALL registered
        // sources (not just activeSourceType) also catches zombies left behind by
        // an earlier best-effort stopActive().
        for (otherType, otherSource) in sourcesByType where otherSource.isRunning {
            otherSource.stop()
            guard !otherSource.isRunning else {
                throw CoordinatorError.teardownIncomplete(otherType)
            }
        }

        do {
            try source.start()
            activeSourceType = type
        } catch {
            // Known state: the teardown above proved nothing is running, so an
            // idle bookkeeping value is honest — not half-active.
            activeSourceType = nil
            throw error
        }
    }

    /// Best-effort stop of the active source (mirrors FrameSource.stop() semantics
    /// and the app's disconnect flow). Never starts anything, so a zombie here
    /// cannot create two concurrent sessions: the next activate() re-checks every
    /// registered source and refuses on `.teardownIncomplete`.
    public func stopActive() {
        guard let type = activeSourceType, let source = sourcesByType[type] else { return }
        source.stop()
        activeSourceType = nil
    }

    /// Stops every registered source and clears bookkeeping — the disconnect()
    /// counterpart (CaptureSessionViewModel.swift:318-319 stops both managers).
    public func stopAll() {
        for source in sourcesByType.values {
            source.stop()
        }
        activeSourceType = nil
    }

    /// High-resolution snap from the ACTIVE source (the unified snapHighRes path).
    ///
    /// Routing: a source conforming to `HighResPhotoSource` (RayBanManager shape —
    /// SDK capturePhoto with its 10s timeout + 3.5s app-level fallback) answers
    /// with its own high-res photo; any other source (CameraManager shape) falls
    /// back to its JPEG pipeline frame via `consumeFrame()`. Returns nil only when
    /// no source is active. Bytes are passed through verbatim — the JPEG output
    /// contract is the sources' responsibility (pinned by CameraSourceSwitchingTests).
    public func captureHighResPhoto() async -> Data? {
        guard let active = activeSource else { return nil }
        if let highResSource = active as? HighResPhotoSource {
            return await highResSource.captureHighResPhoto()
        }
        return active.consumeFrame()
    }
}