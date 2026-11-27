import Foundation
import OSLog

// P5-T3 pairing sink (master plan §8: "Ασφαλές pairing χωρίς token leaks").
//
// Flow (notification-observer design — NO edits outside owned paths):
//   R0llingApp.onOpenURL → CaptureLifecycle.handleURL (P2-T2, single owner)
//     → routes `visionbridge://pair` → posts .visionBridgePairingURL (object: url)
//     → THIS handler observes the same notification, enforces the pairing host
//       policy, and persists through the P5-T2 CaptureConfigStore seams
//       (token → CaptureSecretStoring/Keychain only; settings → namespaced key).
//   The Session consumer (CaptureSessionViewModel.applyPairingURL, NOT owned)
//   also observes the notification for its live in-memory apply + reconnect;
//   gating it with this policy is a documented P6-T1 handoff (see evidence).
//
// Threat model (docs/MERGE_THREAT_MODEL.md §5):
// - F-KN-2 (Foundation percent-decodes URL hosts, %70air → pair): the parser
//   validates the DECODED host value only (same normalization as the pinned
//   CaptureURLRoute.route), never the raw spelling; double-encoded spellings
//   and userinfo/subdomain tricks are rejected.
// - F-KN-4 (token-in-URL pairing design): strict host allowlist below, token
//   stored ONLY via the secrets seam, and every rejection reason is a STATIC
//   UI-safe string — no URL component (host/port/token) is ever interpolated
//   into a reason, log line or error message.
//
// Host policy decision (evidence docs/merge-evidence/P5-T3/README.md):
// allowlist = loopback + RFC1918 + link-local + CGNAT (the Hermes cleartext
// allowlist precedent) + Tailscale MagicDNS/serve suffixes (.ts.net/.tailnet —
// the oracle's documented use case; cf. ClaudeConfig.effectiveUseTLS). The
// oracle (bridge/status.html) builds URIs for arbitrary hosts; F-KN-4 hardening
// rejects everything else. IPv6 literals are rejected: P5-T2's CaptureGatewayPolicy
// documents them as an unsupported limitation, and the pairing sink must not be
// more permissive than the store it feeds.

// MARK: - Parsed request & outcomes

/// A validated pairing request. `token` is secret material: never log it, never
/// put it in a reason/error string (R7 / F-KN-4 contract).
public struct VisionBridgePairingRequest: Equatable {
    public let host: String
    public let port: Int
    public let token: String
    public let useHTTPS: Bool
}

/// Result of pure parsing + policy validation. `failure` carries a static,
/// UI-safe reason that never contains any URL component.
public enum VisionBridgePairingResult: Equatable {
    case success(VisionBridgePairingRequest)
    case failure(reason: String)
}

/// Result of applying a pairing URL to the store. `paired` carries only the
/// (non-secret) gateway coordinates; the token is never part of any outcome.
public enum VisionBridgePairingOutcome: Equatable {
    case paired(host: String, port: Int)
    case rejected(reason: String)
}

// MARK: - Host policy (F-KN-4 hardening)

/// Allowlist for the gateway host carried by a pairing URL. Operates ONLY on
/// the decoded, lowercased value (F-KN-2): raw spellings such as `%70air` are
/// normalized by Foundation before this runs, and any residue (`%`, unicode,
/// spaces, underscores, leading-zero octets) is rejected by the character and
/// octet policies.
public enum VisionBridgePairingHostPolicy {

    /// Tailscale suffixes (MagicDNS + serve). The oracle's documented use case.
    private static let tailscaleSuffixes = [".ts.net", ".tailnet"]

    public static func isAllowed(_ host: String) -> Bool {
        let candidate = host.lowercased()
        guard !candidate.isEmpty else { return false }

        // Character policy: ASCII lowercase letters, digits, dot, hyphen only.
        // Rejects unicode hosts, percent residue, spaces, underscores, colons.
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
        guard candidate.rangeOfCharacter(from: allowed.inverted) == nil else { return false }

        // Tailscale MagicDNS/serve names: require a non-empty, well-formed prefix.
        for suffix in tailscaleSuffixes where candidate.hasSuffix(suffix) {
            let prefix = String(candidate.dropLast(suffix.count))
            return !prefix.isEmpty && !prefix.hasSuffix(".") && !prefix.contains("..")
        }

        // IPv4 literal in an allowed range (Hermes cleartext precedent).
        return isAllowedIPv4(candidate)
    }

    private static func isAllowedIPv4(_ candidate: String) -> Bool {
        let parts = candidate.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }

        var octets: [Int] = []
        octets.reserveCapacity(4)
        for part in parts {
            // Reject leading zeros (octal-style resolver confusion, e.g. 010.1.1.1).
            if part.count > 1 && part.first == "0" { return false }
            guard part.count <= 3, part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let octet = Int(part), octet <= 255 else { return false }
            octets.append(octet)
        }

        let a = octets[0]
        let b = octets[1]
        if a == 127 { return true }                       // loopback 127.0.0.0/8
        if a == 10 { return true }                        // RFC1918 10.0.0.0/8
        if a == 172, (16...31).contains(b) { return true } // RFC1918 172.16.0.0/12
        if a == 192, b == 168 { return true }             // RFC1918 192.168.0.0/16
        if a == 169, b == 254 { return true }             // link-local 169.254.0.0/16
        if a == 100, (64...127).contains(b) { return true } // CGNAT 100.64.0.0/10
        return false
    }
}

// MARK: - Parser (pure; no store, no logging)

/// Parses a `visionbridge://pair?host=…&port=…&token=…` URL (the exact shape the
/// Mac status page builds — bridge/status.html:341, read-only oracle). All three
/// parameters are required; `https=1|true` is an optional passthrough.
public enum VisionBridgePairingParser {

    private static let pairingScheme = "visionbridge"
    private static let pairingHost = "pair"

    public static func parse(_ url: URL) -> VisionBridgePairingResult {
        // Scheme/host matching mirrors CaptureURLRoute.route (case-insensitive,
        // decoded-value normalization per F-KN-2 — `url.host` is the DECODED host).
        guard url.scheme?.lowercased() == pairingScheme else {
            return .failure(reason: "Not a Vision Bridge pairing URL.")
        }
        guard url.host?.lowercased() == pairingHost else {
            return .failure(reason: "Not a Vision Bridge pairing URL.")
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return .failure(reason: "Malformed pairing URL.")
        }
        // F-KN-4 defense in depth: credentials in the authority (u:p@pair) are
        // rejected even though the decoded host may still be `pair`.
        guard components.user == nil, components.password == nil else {
            return .failure(reason: "Pairing URL must not contain credentials.")
        }

        let items = components.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first(where: { $0.name == name })?.value
        }

        guard let hostParam = value("host"), !hostParam.isEmpty else {
            return .failure(reason: "Pairing URL is missing the host parameter.")
        }
        guard let portParam = value("port"), !portParam.isEmpty,
              let port = Int(portParam), (1...65535).contains(port) else {
            return .failure(reason: "Pairing URL has an invalid port parameter.")
        }
        guard let token = value("token"), !token.isEmpty else {
            return .failure(reason: "Pairing URL is missing the token parameter.")
        }
        guard VisionBridgePairingHostPolicy.isAllowed(hostParam) else {
            return .failure(reason: "Pairing host is not an allowed local or Tailscale address.")
        }

        let httpsValue = value("https")?.lowercased()
        let useHTTPS = httpsValue == "1" || httpsValue == "true"
        return .success(VisionBridgePairingRequest(host: hostParam, port: port, token: token, useHTTPS: useHTTPS))
    }
}

// MARK: - Handler (store application + notification observer)

/// Applies validated pairing URLs to the unified P5-T2 store and observes the
/// `.visionBridgePairingURL` notification posted by CaptureLifecycle (P2-T2).
///
/// R7/F-KN-4: the token reaches ONLY `CaptureSecretStoring.save` (Keychain in
/// production). Log lines carry the redacted `scheme://host` and the outcome;
/// no log, reason or error string ever contains the token.
public final class VisionBridgePairingHandler {

    private static let logger = Logger(subsystem: "com.personal.r0lling", category: "VisionBridgePairing")

    private let store: CaptureConfigStore

    public init(store: CaptureConfigStore) {
        self.store = store
    }

    /// Validate + persist one pairing URL. Idempotent: re-pairing with the same
    /// URL converges to the same stored state.
    @discardableResult
    public func handle(_ url: URL) -> VisionBridgePairingOutcome {
        switch VisionBridgePairingParser.parse(url) {
        case .failure(let reason):
            // Redacted form only (scheme://host) — the full URL carries the token.
            Self.logger.error("Vision Bridge pairing rejected (\(reason, privacy: .public)) for \(CaptureLifecycle.redactedLogString(for: url), privacy: .public)")
            return .rejected(reason: reason)
        case .success(let request):
            // Load-then-modify: preserves non-pairing settings (model profile,
            // STT/TTS, frame settings) exactly like the SettingsView path.
            var config = store.load()
            config.gatewayHost = request.host
            config.gatewayPort = request.port
            config.useHTTPS = request.useHTTPS
            config.channelToken = request.token
            do {
                try store.save(config) // strict: validates gateway; token → secrets seam only
                Self.logger.info("Vision Bridge pairing applied: host=\(request.host, privacy: .public) port=\(request.port, privacy: .public)")
                return .paired(host: request.host, port: request.port)
            } catch {
                // store.save throws invalidGateway with a STATIC UI-safe reason
                // (never the token). Defensive: the pairing policy is stricter
                // than the store's gateway policy, so this path is not expected.
                let reason = (error as? CaptureConfigStoreError)?.errorDescription
                    ?? "Pairing could not be saved."
                Self.logger.error("Vision Bridge pairing save failed (\(reason, privacy: .public))")
                return .rejected(reason: reason)
            }
        }
    }

    /// Observes `.visionBridgePairingURL` (posted by CaptureLifecycle.handleURL).
    /// Returns the observer token for `stopObserving(_:)`.
    @discardableResult
    public func startObserving() -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: .visionBridgePairingURL, object: nil, queue: nil) { [weak self] note in
            guard let self, let url = note.object as? URL else { return }
            _ = self.handle(url)
        }
    }

    public func stopObserving(_ observer: NSObjectProtocol) {
        NotificationCenter.default.removeObserver(observer)
    }

    // MARK: Production wiring (idempotent; called from R0llingApp.init)

    private static let productionHandler = VisionBridgePairingHandler(store: CaptureConfigStore())
    private static let productionInstallation: Void = { _ = productionHandler.startObserving() }()

    /// Installs the production observer exactly once per process (static-let
    /// guard, mirrors CaptureLifecycle.configure).
    public static func start() {
        _ = productionInstallation
    }
}