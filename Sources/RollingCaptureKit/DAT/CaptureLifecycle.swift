import Foundation
import OSLog
#if canImport(MWDATCore)
import MWDATCore
#endif

// P2-T2 (master plan §8): ONE lifecycle owner for the Meta DAT SDK and the app's
// URL schemes. Plan §3: both schemes are declared in Info.plist and routed by a
// single owner (CaptureLifecycle), and the DAT lifecycle is exactly one configure
// call plus one handleUrl entry point. Replaces the private MetaDATApplicationLifecycle
// enum formerly in Sources/R0lling/App/R0llingApp.swift. Behavioral oracle:
// vision-bridge/ios/ClaudeVisionApp.swift (read-only reference, R10).
// Platform note: the DAT parts are iOS-only (MWDATCore is an iOS-conditioned
// dependency, plan §3); route()/redactedLogString() and the pairing branch are
// pure Foundation, so macOS test builds can exercise them.

public enum CaptureLifecycle {

    private static let logger = Logger(subsystem: "com.personal.r0lling", category: "MetaDAT")

    // MARK: - DAT SDK lifecycle (exactly-once configuration)

    #if canImport(MWDATCore)
    // A host `App` may construct `R0llingApp` more than once; a second SDK
    // configure call only throws `.alreadyConfigured`, so run the setup exactly
    // once per process (static-let guard, mirrors the former
    // MetaDATApplicationLifecycle.configuration).
    private static let configuration: Void = {
        do {
            try Wearables.configure()
            logger.info("DAT SDK configured")
        } catch {
            // Keep the app usable in its explicitly labeled simulation mode if SDK setup fails.
            logger.error("DAT SDK configuration failed: \(String(describing: error), privacy: .private)")
        }
    }()

    public static func configure() {
        _ = configuration
    }
    #else
    public static func configure() {
        // The Meta DAT SDK is an iOS-conditioned dependency (plan §3); on macOS
        // (test builds) lifecycle configuration is a no-op and the app remains
        // usable in simulation mode.
    }
    #endif

    // MARK: - URL handling (single entry point for both schemes)

    /// Routes an incoming URL through `CaptureURLRoute.route(_:)`:
    /// - `.pairing` → posts `.visionBridgePairingURL` (object: url) and logs the
    ///   redacted scheme://host only (R7 — the pairing URL carries the token).
    /// - `.datCallback` → hands the URL to the DAT SDK (iOS only).
    /// - `.unknown` → ignored silently.
    public static func handleURL(_ url: URL) {
        switch CaptureURLRoute.route(url) {
        case .pairing(let pairingURL):
            logger.info("Received Vision Bridge pairing URI: \(redactedLogString(for: pairingURL), privacy: .public)")
            NotificationCenter.default.post(name: .visionBridgePairingURL, object: pairingURL)
        case .datCallback(let callbackURL):
            handleDATCallback(callbackURL)
        case .unknown:
            break
        }
    }

    /// R7-safe log form of a URL: `scheme://host` only — never query, fragment or
    /// userinfo. Pairing URLs carry the channel token in their query, so the full
    /// URL must never reach a log line. Pinned by CaptureLifecycleURLRoutingTests.
    public static func redactedLogString(for url: URL) -> String {
        "\(url.scheme ?? "?")://\(url.host ?? "")"
    }

    #if canImport(MWDATCore)
    private static func handleDATCallback(_ url: URL) {
        Task {
            do {
                _ = try await Wearables.shared.handleUrl(url)
            } catch {
                // R7: log the redacted scheme://host and the error only — never
                // the callback URL itself (its query carries SDK action parameters).
                logger.error("DAT callback handling failed for \(redactedLogString(for: url), privacy: .public): \(String(describing: error), privacy: .private)")
            }
        }
    }
    #else
    private static func handleDATCallback(_ url: URL) {
        // No Meta DAT SDK on this platform (macOS test builds): the route is
        // classified and unit-tested, but there is no SDK to hand the URL to.
    }
    #endif
}

/// Classification of an incoming URL by the single lifecycle owner. Pure parser:
/// no DAT dependency, testable on macOS (plan §8 P2-T2 TDD seam).
public enum CaptureURLRoute: Equatable {
    /// Meta DAT SDK callback: app-link scheme + `metaWearablesAction` query.
    case datCallback(URL)
    /// Vision Bridge pairing URI: `visionbridge` scheme + `pair` host.
    case pairing(URL)
    /// Anything else — the lifecycle owner ignores it silently.
    case unknown

    private static let pairingScheme = "visionbridge"
    private static let pairingHost = "pair"
    private static let appLinkScheme = "com.personal.r0lling"
    private static let datCallbackQueryKey = "metaWearablesAction"

    /// Scheme/host matching is case-insensitive (Foundation preserves the written
    /// case; the source oracle ClaudeVisionApp.swift lowercases both). The DAT
    /// callback additionally requires the `metaWearablesAction` query parameter
    /// (exact name, as in both previous owners).
    public static func route(_ url: URL) -> CaptureURLRoute {
        if url.scheme?.lowercased() == pairingScheme,
           url.host?.lowercased() == pairingHost {
            return .pairing(url)
        }
        if url.scheme?.lowercased() == appLinkScheme,
           let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           components.queryItems?.contains(where: { $0.name == datCallbackQueryKey }) == true {
            return .datCallback(url)
        }
        return .unknown
    }
}

// P2-T2: moved verbatim from Session/CaptureSessionViewModel.swift, where P2-T1
// had parked it (its comment said "P2-T2 may relocate it into CaptureLifecycle").
// The lifecycle owner that posts this notification now owns its name too. Raw
// value unchanged: "VisionBridgePairingURL" (pinned by the routing tests).
public extension Notification.Name {
    static let visionBridgePairingURL = Notification.Name("VisionBridgePairingURL")
}