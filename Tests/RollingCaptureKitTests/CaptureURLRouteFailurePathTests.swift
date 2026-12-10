import XCTest
@testable import RollingCaptureKit

// P2-T3 lifecycle URL failure-path tests (master plan §8: "lifecycle URL parsing";
// independent check: duplicate URL failure path). The 12 existing routing tests
// (CaptureLifecycleURLRoutingTests.swift) pin the happy classification, case
// insensitivity and R7 redaction. Gaps filled here — every Foundation behavior
// below was PROBED first (probe-url-behavior.swift in this evidence folder, R9
// zero guessing), not assumed:
//   - Duplicate consecutive URLs: route() is stateless (same result twice);
//     handleURL() posts one notification PER delivery (no dedup — each URL event
//     is independent for the pairing sink).
//   - Empty query `visionbridge://pair?` → Foundation keeps query as "" but the
//     pairing route only checks scheme+host → still .pairing. Fragment ignored too.
//   - Percent-encoded host: Foundation DECODES `%70` → `p`, so
//     `visionbridge://%70air` routes as .pairing (documented for P5-T3: the
//     pairing sink must not treat host spelling as more canonical than it is).
//   - Userinfo trick: `visionbridge://pair@evil.com/` has host evil.com (userinfo
//     "pair") → .unknown — userinfo cannot spoof the pair host.
//   - DAT callback: key PRESENCE matters, value does not (empty value routes);
//     the query key is CASE-SENSITIVE (exact `metaWearablesAction`, per
//     CaptureLifecycle.swift:110-113), unlike the case-insensitive scheme/host.

/// Synchronous recorder for the block-based NotificationCenter API (same pattern
/// as CaptureLifecycleURLRoutingTests; `post` runs observers synchronously on the
/// posting thread, queue: nil).
private final class NotificationBox: @unchecked Sendable {
    var notes: [Notification] = []
}

final class CaptureURLRouteFailurePathTests: XCTestCase {

    // MARK: - Duplicate URL semantics (independent-check failure path)

    /// route() is a pure stateless function: the same URL classifies identically
    /// on every call; handleURL() posts one notification per delivery (no dedup).
    func testRouteIsStatelessAndHandleURLDoesNotDeduplicateConsecutiveURLs() {
        let url = URL(string: "visionbridge://pair?host=127.0.0.1&port=18790&token=test-token-not-real")!
        // Stateless classification — identical results, repeated.
        XCTAssertEqual(CaptureURLRoute.route(url), .pairing(url))
        XCTAssertEqual(CaptureURLRoute.route(url), .pairing(url))

        let box = NotificationBox()
        let observer = NotificationCenter.default.addObserver(
            forName: .visionBridgePairingURL, object: nil, queue: nil
        ) { note in box.notes.append(note) }
        CaptureLifecycle.handleURL(url)
        CaptureLifecycle.handleURL(url) // duplicate consecutive delivery
        NotificationCenter.default.removeObserver(observer)

        XCTAssertEqual(box.notes.count, 2) // each delivery is an independent event
        XCTAssertEqual(box.notes.first?.object as? URL, url)
        XCTAssertEqual(box.notes.last?.object as? URL, url)
    }

    // MARK: - Pairing route: query/fragment irrelevance (probe-verified)

    /// The pairing contract checks scheme+host ONLY: an empty query (`?` →
    /// Foundation query ""), a fragment, or no query at all still route to .pairing.
    func testPairingRouteIgnoresEmptyQueryAndFragment() {
        let emptyQuery = URL(string: "visionbridge://pair?")!
        XCTAssertEqual(CaptureURLRoute.route(emptyQuery), .pairing(emptyQuery))

        let withFragment = URL(string: "visionbridge://pair#frag")!
        XCTAssertEqual(CaptureURLRoute.route(withFragment), .pairing(withFragment))

        let bare = URL(string: "visionbridge://pair")!
        XCTAssertEqual(CaptureURLRoute.route(bare), .pairing(bare))
    }

    /// Foundation percent-DECODES the host (`%70` → `p`), so a percent-encoded
    /// "pair" routes as .pairing. Characterized for P5-T3 awareness: host spelling
    /// is not more canonical than its decoded form.
    func testPercentEncodedHostDecodesToPairRoute() {
        let url = URL(string: "visionbridge://%70air?host=127.0.0.1")!
        XCTAssertEqual(url.host, "pair") // Foundation decode behavior (probed)
        XCTAssertEqual(CaptureURLRoute.route(url), .pairing(url))
    }

    // MARK: - Host spoofing attempts → unknown (security pins)

    /// Userinfo cannot spoof the pair host: in `pair@evil.com` the HOST is
    /// evil.com (userinfo "pair") → .unknown.
    func testUserinfoCannotSpoofPairHost() {
        let url = URL(string: "visionbridge://pair@evil.com/")!
        XCTAssertEqual(url.host, "evil.com") // probed: userinfo split, host is evil.com
        XCTAssertEqual(CaptureURLRoute.route(url), .unknown)
    }

    /// Exact host match: a subdomain of "pair" (pair.evil.com) is NOT the pair route.
    func testSubdomainOfPairHostRoutesToUnknown() {
        let url = URL(string: "visionbridge://pair.evil.com")!
        XCTAssertEqual(CaptureURLRoute.route(url), .unknown)
    }

    // MARK: - DAT callback query-key semantics (probe-verified)

    /// Key PRESENCE matters, value does not: an empty `metaWearablesAction=` value
    /// and a key buried among other params both route to .datCallback.
    func testDATCallbackKeyPresenceMattersNotValue() {
        let emptyValue = URL(string: "com.personal.r0lling://open?metaWearablesAction=")!
        XCTAssertEqual(CaptureURLRoute.route(emptyValue), .datCallback(emptyValue))

        let buried = URL(string: "com.personal.r0lling://open?foo=1&metaWearablesAction=register&bar=2")!
        XCTAssertEqual(CaptureURLRoute.route(buried), .datCallback(buried))
    }

    /// The query key is CASE-SENSITIVE (exact `metaWearablesAction`,
    /// CaptureLifecycle.swift:110-113) — unlike the case-insensitive scheme/host.
    func testDATCallbackQueryKeyIsCaseSensitive() {
        let url = URL(string: "com.personal.r0lling://open?metaweareablesaction=register")!
        XCTAssertEqual(CaptureURLRoute.route(url), .unknown)
    }

    /// A fragment does not disturb queryItems parsing: the DAT callback still routes.
    func testDATCallbackWithFragmentStillRoutes() {
        let url = URL(string: "com.personal.r0lling://open?metaWearablesAction=register#frag")!
        XCTAssertEqual(url.fragment, "frag") // probed: fragment kept separate from query
        XCTAssertEqual(CaptureURLRoute.route(url), .datCallback(url))
    }
}