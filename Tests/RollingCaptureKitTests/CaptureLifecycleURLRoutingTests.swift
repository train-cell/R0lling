import XCTest
import RollingCaptureKit

// P2-T2 URL-routing tests (master plan §8 P2-T2 TDD requirement: routing tests
// for a DAT URL, a pairing URL and an unknown scheme — authored in English per
// user instruction). CaptureLifecycle is the single owner of the two URL schemes declared for the merged app (§3):
// the Meta DAT callback scheme `com.personal.r0lling` and the pairing scheme
// `visionbridge://pair`. These tests run on macOS: route()/redactedLogString()
// are pure Foundation, and the pairing branch of handleURL() only posts a
// NotificationCenter event — no DAT, no UIKit, no network. All token values
// below are obviously fake test fixtures (R7).

/// Synchronous recorder for the block-based NotificationCenter API.
/// `post` runs observers on the posting thread (queue: nil), so no real
/// cross-thread sharing happens; `@unchecked Sendable` only satisfies the
/// `@Sendable` closure signature under StrictConcurrency.
private final class NotificationBox: @unchecked Sendable {
    var notes: [Notification] = []
}

final class CaptureLifecycleURLRoutingTests: XCTestCase {

    // MARK: - route(): DAT callback classification

    /// The DAT callback contract: app-link scheme + `metaWearablesAction` query.
    func testDATCallbackURLWithMetaWearablesActionRoutesToDATCallback() {
        let url = URL(string: "com.personal.r0lling://open?metaWearablesAction=register")!
        XCTAssertEqual(CaptureURLRoute.route(url), .datCallback(url))
    }

    /// Right scheme but missing/foreign/empty query is NOT a DAT callback.
    func testDATCallbackRouteRequiresMetaWearablesActionQuery() {
        XCTAssertEqual(CaptureURLRoute.route(URL(string: "com.personal.r0lling://open?other=1")!), .unknown)
        XCTAssertEqual(CaptureURLRoute.route(URL(string: "com.personal.r0lling://open")!), .unknown)
        XCTAssertEqual(CaptureURLRoute.route(URL(string: "com.personal.r0lling://open?")!), .unknown)
    }

    // MARK: - route(): pairing classification

    /// The pairing contract: `visionbridge` scheme + `pair` host (query carries
    /// host/port/token — parsed later by the pairing sink, not by the router).
    func testPairingURLRoutesToPairing() {
        let url = URL(string: "visionbridge://pair?host=127.0.0.1&port=18790&token=dummy")!
        XCTAssertEqual(CaptureURLRoute.route(url), .pairing(url))
    }

    /// `visionbridge://` with a query but no host is not the pair route.
    func testPairingRouteRequiresHost() {
        let url = URL(string: "visionbridge://?host=127.0.0.1&port=18790&token=dummy")!
        XCTAssertEqual(CaptureURLRoute.route(url), .unknown)
    }

    /// Right scheme, wrong host → unknown (the pair route is host-specific).
    func testVisionBridgeWrongHostRoutesToUnknown() {
        let url = URL(string: "visionbridge://other?host=127.0.0.1")!
        XCTAssertEqual(CaptureURLRoute.route(url), .unknown)
    }

    // MARK: - route(): unknown scheme + case-insensitivity

    /// `metaWearablesAction` alone does not make a DAT callback: the scheme must match.
    func testWrongSchemeRoutesToUnknown() {
        let url = URL(string: "https://example.com?metaWearablesAction=1")!
        XCTAssertEqual(CaptureURLRoute.route(url), .unknown)
    }

    /// Foundation preserves scheme/host case as written (fixture-verified);
    /// the router must normalize before comparing (§3: both schemes are routed
    /// case-insensitively, mirroring the source ClaudeVisionApp.swift oracle).
    func testRouteSchemeAndHostMatchingIsCaseInsensitive() {
        let pairing = URL(string: "VisionBridge://Pair?host=127.0.0.1")!
        XCTAssertEqual(CaptureURLRoute.route(pairing), .pairing(pairing))
        let dat = URL(string: "COM.PERSONAL.R0LLING://open?metaWearablesAction=register")!
        XCTAssertEqual(CaptureURLRoute.route(dat), .datCallback(dat))
    }

    // MARK: - redactedLogString(): R7 token-free logging

    /// The pairing URL carries the channel token in its query; the log form must
    /// be scheme://host only (R7). Fixture token is obviously fake.
    func testRedactedLogStringOmitsTokenFromPairingURL() {
        let url = URL(string: "visionbridge://pair?host=127.0.0.1&port=18790&token=supersecret123-test-value")!
        let redacted = CaptureLifecycle.redactedLogString(for: url)
        XCTAssertEqual(redacted, "visionbridge://pair")
        XCTAssertFalse(redacted.contains("supersecret123-test-value"))
        XCTAssertFalse(redacted.contains("supersecret123"))
        XCTAssertFalse(redacted.contains("token"))
        XCTAssertFalse(redacted.contains("?"))
    }

    /// Uniform redaction for the DAT callback route as well: no query, no fragment.
    func testRedactedLogStringOmitsQueryFromDATCallbackURL() {
        let url = URL(string: "com.personal.r0lling://open?metaWearablesAction=register")!
        let redacted = CaptureLifecycle.redactedLogString(for: url)
        XCTAssertEqual(redacted, "com.personal.r0lling://open")
        XCTAssertFalse(redacted.contains("metaWearablesAction"))
        XCTAssertFalse(redacted.contains("?"))
    }

    // MARK: - Notification.Name raw-value stability (consumer contract)

    /// The SessionViewModel pairing sink subscribes by this name; the raw value
    /// is a wire contract (moved verbatim from CaptureSessionViewModel.swift in P2-T2).
    func testPairingNotificationRawValueIsStable() {
        XCTAssertEqual(Notification.Name.visionBridgePairingURL.rawValue, "VisionBridgePairingURL")
    }

    // MARK: - handleURL(): pairing posts the notification; unknown is silent

    /// Contract: `handleURL` for a pairing URL posts `.visionBridgePairingURL`
    /// with the URL as `object` (the sink at Session ~line 488 consumes it).
    func testHandleURLPairingPostsNotificationCarryingTheURL() {
        let box = NotificationBox()
        let url = URL(string: "visionbridge://pair?host=127.0.0.1&port=18790&token=dummy")!
        let observer = NotificationCenter.default.addObserver(
            forName: .visionBridgePairingURL, object: nil, queue: nil
        ) { note in box.notes.append(note) }
        CaptureLifecycle.handleURL(url)
        NotificationCenter.default.removeObserver(observer)
        XCTAssertEqual(box.notes.count, 1)
        XCTAssertEqual(box.notes.first?.object as? URL, url)
    }

    /// Contract: unknown routes are ignored silently — no notification posted.
    func testHandleURLUnknownRoutesPostNothing() {
        let box = NotificationBox()
        let observer = NotificationCenter.default.addObserver(
            forName: .visionBridgePairingURL, object: nil, queue: nil
        ) { note in box.notes.append(note) }
        CaptureLifecycle.handleURL(URL(string: "https://example.com/anything")!)
        CaptureLifecycle.handleURL(URL(string: "com.personal.r0lling://open?other=1")!)
        NotificationCenter.default.removeObserver(observer)
        XCTAssertTrue(box.notes.isEmpty)
    }
}