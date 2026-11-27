import XCTest
@testable import RollingCaptureKit

// P5-T4 · Reconnect / offline / token rotation (master plan §8: "Wi-Fi ↔ Tailscale
// ↔ offline· expired token → clear error, όχι silent loop· cancel in-flight").
//
// Scenario matrix (task contract a–f), all against the fake transport + fake retry
// scheduler seams (P5-T1 design requirement 1). Doubles are local to this file
// (TransportTests.swift is P5-T1's committed suite — read-only here, R12):
// ResilienceFakeTransport additionally PARKS handlers on cancel (supersession and
// manual-disconnect stale-delivery tests) and counts deliveries attempted without
// a live session (zombie detection). ResilienceRetryScheduler can fire ALL pending
// work (stale-retry no-op proofs).
//
// Honest TDD accounting (g2-tdd.log): new-API tests are red at compile level
// (RED-A) and assertion level (stub phase); behavior-change tests (auth no-retry,
// updateConfig rotation) are red against the PRE-P5-T4 client behavior; tests that
// pin already-correct committed behavior (rapid disconnect, deinit teardown) are
// labeled CHARACTERIZATION and never-failed ones do NOT count for G2 (protocol §2).
//
// R9 grounding for the auth classification (docs/merge-evidence/P5-T4/r9-error-shape.log):
// the real bridge answers a wrong-token WS handshake with HTTP 401 BEFORE upgrade;
// URLSessionWebSocketTask surfaces it as NSURLErrorDomain -1011 (no HTTP status in
// userInfo) — ambiguous, so the production transport confirms rejection with an
// authenticated /activity probe (server.py:543-569, :1007-1011). The client policy
// below reacts to the TYPED VisionBridgeAuthError any conformer delivers.
//
// Dummy tokens only (R7). No live network in unit tests.

final class TransportResilienceTests: XCTestCase {

    // MARK: - Helpers (file-private; P5-T1's are private to their class)

    private func makeConfig(token: String = "test-token-not-real",
                            host: String = "127.0.0.1",
                            port: Int = 18799) -> ClaudeConfig {
        var config = ClaudeConfig()
        config.gatewayHost = host
        config.gatewayPort = port
        config.channelToken = token
        return config
    }

    /// Spins the current runloop until `condition` (ClaudeBridge marshals events
    /// to the main queue; same pattern as P5-T1's waitUntil).
    private func waitUntil(timeout: TimeInterval = 2.0, _ condition: @escaping () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func connectedFixture(token: String = "test-token-not-real") -> (ClaudeBridge, ResilienceFakeTransport, ResilienceRetryScheduler) {
        let fake = ResilienceFakeTransport()
        let scheduler = ResilienceRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(token: token), transport: fake, retryScheduler: scheduler.scheduler)
        bridge.connectWebSocket()
        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge.isConnected }
        return (bridge, fake, scheduler)
    }

    // MARK: - Scenario (a): offline → backoff schedule runs (no tight loop) → recovers

    /// Offline session loss PAUSES the reconnect (no retry scheduled at all —
    /// strongest form of "no tight loop"): attemptReconnect guards networkSatisfied.
    func testScenarioA_OfflinePausesReconnectUntilNetworkReturns() {
        let (bridge, fake, scheduler) = connectedFixture()
        var statuses: [String] = []
        bridge.onStatus = { statuses.append($0) }

        bridge.networkSatisfied = false
        fake.fail(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "offline drop"]))
        fake.deliver(#"{"type":"status","status":"canary"}"#) // drain marker
        waitUntil { statuses.contains("canary") }

        XCTAssertTrue(scheduler.delays.isEmpty, "offline must pause reconnects, got delays \(scheduler.delays)")
        XCTAssertFalse(bridge.isConnected)

        // Network returns: the production pathMonitor transition (extracted seam)
        // forces a fresh socket; recovery completes.
        bridge.networkSatisfied = true
        bridge.applyNetworkRecovery()
        XCTAssertEqual(fake.connectCalls.count, 2, "recovery must force a fresh connect")
        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge.isConnected }
        XCTAssertTrue(bridge.isConnected)
    }

    /// While online-but-unreachable the capped backoff schedule runs with strictly
    /// increasing delays (2s, 4s, 8s) and EXACTLY ONE pending retry per loss —
    /// no tight loop, no duplicate scheduling from racing failure+close events.
    func testScenarioA_BackoffScheduleRunsWhileUnreachable_NoTightLoop() {
        let (bridge, fake, scheduler) = connectedFixture()
        bridge.networkSatisfied = true

        let expectedDelays: [TimeInterval] = [2.0, 4.0, 8.0]
        for (index, expected) in expectedDelays.enumerated() {
            fake.fail(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "unreachable \(index)"]))
            fake.close() // same generation — must be deduplicated, not double-scheduled
            waitUntil { scheduler.delays.count == index + 1 }
            XCTAssertEqual(scheduler.delays, Array(expectedDelays.prefix(index + 1)),
                           "backoff must be the capped schedule, no tight loop")
            scheduler.fireAll() // retry fires → reconnect attempt on the (still unreachable) fake
            XCTAssertEqual(fake.connectCalls.count, index + 2)
        }
    }

    /// Recovery after a paused-offline period resets the attempt counter: the next
    /// loss schedules 2s again (not a stale mid-schedule delay), and a pending
    /// retry from before the transition is cancelled by the token re-check.
    func testScenarioA_RecoveryResetsBackoffAndCancelsStalePendingRetry() {
        let (bridge, fake, scheduler) = connectedFixture()

        // Burn attempts 1-2 so a stale mid-schedule delay (4s) would be observable.
        fake.fail(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "d1"]))
        waitUntil { scheduler.delays.count == 1 }
        scheduler.fireAll()
        fake.fail(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "d2"]))
        waitUntil { scheduler.delays.count == 2 }
        XCTAssertEqual(scheduler.delays, [2.0, 4.0])

        // Network transition: recovery forces a fresh connect AND clears the pending
        // retry; firing all stale work afterwards must not add connects.
        bridge.networkSatisfied = true
        bridge.applyNetworkRecovery()
        let connectsAfterRecovery = fake.connectCalls.count
        scheduler.fireAll()
        XCTAssertEqual(fake.connectCalls.count, connectsAfterRecovery,
                       "stale pending retry must no-op after recovery supersession")

        // Fresh schedule from attempt 1 (counter reset by the transition).
        fake.fail(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "d3"]))
        waitUntil { scheduler.delays.count == 3 }
        XCTAssertEqual(scheduler.delays[2], 2.0, "recovery must reset the attempt counter")
    }

    // MARK: - Scenario (b): network switch mid-session cancels in-flight, supersession holds

    /// A Wi-Fi ↔ Tailscale switch mid-session supersedes the in-flight session:
    /// stale events from the parked (superseded) handler are dropped by the
    /// generation guard, and the new session keeps working. No zombie callbacks.
    func testScenarioB_SwitchMidSessionSupersedes_DropsStaleEvents() {
        let (bridge, fake, scheduler) = connectedFixture()
        var statuses: [String] = []
        bridge.onStatus = { statuses.append($0) }

        // Switch: production pathMonitor transition → extracted seam.
        bridge.applyNetworkRecovery()
        XCTAssertEqual(fake.connectCalls.count, 2)

        // Stale events from the superseded session (parked handler): a "connected"
        // and a failure must BOTH be dropped for the new generation.
        fake.deliverViaParked(0, .message(#"{"type":"status","status":"connected"}"#))
        fake.deliverViaParked(0, .failure(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "stale drop"])))
        fake.deliver(#"{"type":"status","status":"canary"}"#) // drain marker
        waitUntil { statuses.contains("canary") }

        // CHARACTERIZATION (committed P5-T1/oracle parity): isConnected persists
        // across a PROACTIVE supersession (connectWebSocket does generation
        // bookkeeping only — no session-lost event precedes the switch); it
        // self-corrects on the new session's first event or failure. The supersession
        // proof is: stale events reach NO callback and schedule NO reconnect.
        XCTAssertEqual(statuses, ["canary"], "stale events must not reach callbacks")
        XCTAssertTrue(scheduler.delays.isEmpty, "stale failure from superseded session must not schedule reconnect")

        // The new session still works.
        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge.isConnected }
        XCTAssertTrue(bridge.isConnected)
    }

    /// Race ordering: the old socket dies FIRST (session-lost schedules a retry),
    /// THEN the switch transition runs. The recovery supersedes and cancels the
    /// pending retry — exactly ONE fresh connect results, no double-connect storm.
    func testScenarioB_LossThenSwitch_RacesToOneFreshConnect() {
        let (bridge, fake, scheduler) = connectedFixture()

        fake.fail(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "old route died"]))
        waitUntil { !scheduler.delays.isEmpty } // session-lost handling drained (retry pending)

        bridge.applyNetworkRecovery() // switch handler runs after the loss
        let connects = fake.connectCalls.count
        scheduler.fireAll() // stale retry fires late
        XCTAssertEqual(fake.connectCalls.count, connects, "stale retry after switch must no-op")
        XCTAssertEqual(connects, 2, "exactly one fresh connect from the switch")

        // The post-switch session is fully functional.
        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge.isConnected }
        XCTAssertTrue(bridge.isConnected)
    }

    // MARK: - Scenario (c): expired/invalid token → CLEAR typed error, NO silent retry loop

    /// The core contract: an auth-classified failure (typed VisionBridgeAuthError
    /// from the transport seam — production derives it via the /activity probe,
    /// R9: r9-error-shape.log) surfaces a CLEAR typed error and schedules NO
    /// reconnect. Retrying a rejected token is the forbidden silent loop.
    /// Production-faithful shape: the 401 lands at HANDSHAKE (before any
    /// status:connected), so wasConnected is false and no onDisconnect fires.
    func testScenarioC_AuthRejection_TypedError_NoRetryLoop() {
        let fake = ResilienceFakeTransport()
        let scheduler = ResilienceRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)
        bridge.connectWebSocket() // handshake in flight — NOT connected yet
        var authErrors: [VisionBridgeAuthError] = []
        var errorMessages: [String] = []
        var disconnectCount = 0
        bridge.onAuthFailure = { authErrors.append($0) }
        bridge.onError = { errorMessages.append($0) }
        bridge.onDisconnect = { disconnectCount += 1 }

        fake.fail(VisionBridgeAuthError.tokenRejected)
        fake.deliver(#"{"type":"status","status":"canary"}"#) // drain marker
        waitUntil { !authErrors.isEmpty }

        XCTAssertEqual(authErrors, [.tokenRejected], "exactly one typed auth error")
        XCTAssertFalse(errorMessages.isEmpty, "a human-readable clear error must also surface (no silence)")
        XCTAssertTrue(scheduler.delays.isEmpty, "auth rejection must NOT enter the reconnect backoff, got \(scheduler.delays)")
        XCTAssertFalse(bridge.isConnected)
        XCTAssertEqual(fake.cancelCalls, 1, "rejected session must be torn down (no zombie)")
        XCTAssertEqual(disconnectCount, 0, "handshake rejection — never connected, no disconnect callback")

        // Firing any stale scheduler work must not resurrect a loop.
        scheduler.fireAll()
        XCTAssertEqual(fake.connectCalls.count, 1)
        XCTAssertTrue(scheduler.delays.isEmpty)
    }

    /// Auth rejection + clean close for the SAME generation are deduplicated (the
    /// shared terminal-event guard): one typed error, still no retry.
    func testScenarioC_AuthRejection_DeduplicatedPerGeneration() {
        let (bridge, fake, scheduler) = connectedFixture()
        var authErrors: [VisionBridgeAuthError] = []
        bridge.onAuthFailure = { authErrors.append($0) }

        fake.fail(VisionBridgeAuthError.tokenRejected)
        fake.close() // same generation — must be deduplicated
        fake.deliver(#"{"type":"status","status":"canary"}"#)
        // Wire the canary AFTER the failure so the drain marker is observable.
        var statuses: [String] = []
        bridge.onStatus = { statuses.append($0) }
        fake.deliver(#"{"type":"status","status":"canary2"}"#)
        waitUntil { statuses.contains("canary2") }

        XCTAssertEqual(authErrors, [.tokenRejected], "dedup per generation")
        XCTAssertTrue(scheduler.delays.isEmpty, "deduplicated close must not schedule a retry either")
    }

    /// A stale auth failure arriving AFTER a manual disconnect is ignored (manual
    /// disconnect wins; no typed error, no retry).
    func testScenarioC_AuthRejection_StaleAfterManualDisconnect_Ignored() {
        let (bridge, fake, scheduler) = connectedFixture()
        var authErrors: [VisionBridgeAuthError] = []
        bridge.onAuthFailure = { authErrors.append($0) }

        bridge.disconnect() // parks the handler (ResilienceFakeTransport cancels-with-park)
        fake.deliverViaParked(0, .failure(VisionBridgeAuthError.tokenRejected))
        fake.deliverViaParked(0, .message(#"{"type":"status","status":"canary"}"#))
        // Drain: no callback can prove drain here, so spin briefly.
        waitUntil(timeout: 0.3) { false }

        XCTAssertTrue(authErrors.isEmpty, "stale auth failure after manual disconnect must be ignored")
        XCTAssertTrue(scheduler.delays.isEmpty)
    }

    /// R7: the typed auth error and its user-facing message are STATIC — no token
    /// material, no URL components (F-KN-4 discipline).
    func testScenarioC_AuthErrorMessage_TokenFree() {
        let token = "test-token-not-real"
        let description = VisionBridgeAuthError.tokenRejected.errorDescription ?? ""
        XCTAssertFalse(description.isEmpty)
        XCTAssertFalse(description.contains(token))
        XCTAssertFalse(description.contains("127.0.0.1"))

        let (bridge, fake, _) = connectedFixture(token: token)
        var errorMessages: [String] = []
        bridge.onError = { errorMessages.append($0) }
        fake.fail(VisionBridgeAuthError.tokenRejected)
        fake.deliver(#"{"type":"status","status":"canary"}"#)
        var statuses: [String] = []
        bridge.onStatus = { statuses.append($0) }
        fake.deliver(#"{"type":"status","status":"canary2"}"#)
        waitUntil { statuses.contains("canary2") }

        for message in errorMessages {
            XCTAssertFalse(message.contains(token), "token leaked into auth error message: \(message)")
        }
    }

    /// Pure derivation of the auth probe URL from the WS connect URL (production
    /// transport confirms a -1011 handshake failure with an authenticated /activity
    /// probe; R9: the 401 status is NOT visible in the URLSession error).
    func testScenarioC_AuthProbeURL_Derivation() {
        let ws = URL(string: "ws://127.0.0.1:18800/ws")!
        XCTAssertEqual(URLSessionVisionBridgeTransport.authProbeURL(from: ws),
                       URL(string: "http://127.0.0.1:18800/activity"))

        let wss = URL(string: "wss://host.ts.net:443/ws?token=x#f")!
        let derived = URLSessionVisionBridgeTransport.authProbeURL(from: wss)
        XCTAssertEqual(derived, URL(string: "https://host.ts.net:443/activity"))
        XCTAssertFalse(derived?.absoluteString.contains("token") == true, "probe URL must drop query material")

        XCTAssertNil(URLSessionVisionBridgeTransport.authProbeURL(from: URL(string: "http://127.0.0.1/ws")!),
                     "non-WS schemes have no probe derivation")
    }

    /// Recovery path after an auth rejection: token rotation (scenario d seam)
    /// reconnects with the new token — the rejection is NOT a persistent lock.
    func testScenarioC_AuthRejection_ThenTokenRotation_Recovers() {
        let (bridge, fake, scheduler) = connectedFixture(token: "old-token-not-real")
        var authErrors: [VisionBridgeAuthError] = []
        bridge.onAuthFailure = { authErrors.append($0) }

        fake.fail(VisionBridgeAuthError.tokenRejected)
        fake.deliver(#"{"type":"status","status":"canary"}"#)
        var statuses: [String] = []
        bridge.onStatus = { statuses.append($0) }
        fake.deliver(#"{"type":"status","status":"canary2"}"#)
        waitUntil { statuses.contains("canary2") }
        XCTAssertEqual(authErrors, [.tokenRejected])
        XCTAssertTrue(scheduler.delays.isEmpty)

        // Store seam delivers a rotated token → fresh connect with the new credential.
        var rotated = makeConfig(token: "rotated-token-not-real")
        rotated.gatewayHost = "127.0.0.1"
        rotated.gatewayPort = 18799
        bridge.updateConfig(rotated)
        XCTAssertEqual(fake.connectCalls.count, 2)
        guard fake.connectCalls.count == 2 else { return XCTFail("rotation must reconnect") }
        XCTAssertEqual(fake.connectCalls[1].headers["Authorization"], "Bearer rotated-token-not-real")

        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge.isConnected }
        XCTAssertTrue(bridge.isConnected, "rotation after auth rejection must recover")
    }

    // MARK: - Scenario (d): token rotation via store seam → new token used, old in-flight cancelled

    /// Rotation while connected: the in-flight session (old token) is superseded
    /// (cancel + parked handler), the new connect carries the NEW Bearer token, and
    /// stale events from the old session are dropped.
    func testScenarioD_TokenRotation_SupersedesInFlight_UsesNewToken() {
        let (bridge, fake, scheduler) = connectedFixture(token: "token-A-not-real")
        var statuses: [String] = []
        bridge.onStatus = { statuses.append($0) }

        var rotated = makeConfig(token: "token-B-not-real")
        bridge.updateConfig(rotated)

        XCTAssertEqual(fake.cancelCalls, 1, "old in-flight session must be cancelled on rotation")
        XCTAssertEqual(fake.connectCalls.count, 2)
        guard fake.connectCalls.count == 2 else { return XCTFail("rotation must reconnect") }
        XCTAssertEqual(fake.connectCalls[0].headers["Authorization"], "Bearer token-A-not-real")
        XCTAssertEqual(fake.connectCalls[1].headers["Authorization"], "Bearer token-B-not-real")

        // Stale events from session A are dropped by the generation guard.
        fake.deliverViaParked(0, .message(#"{"type":"status","status":"connected"}"#))
        fake.deliverViaParked(0, .failure(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "stale A drop"])))
        fake.deliver(#"{"type":"status","status":"canary"}"#)
        waitUntil { statuses.contains("canary") }
        XCTAssertTrue(scheduler.delays.isEmpty, "stale failure from rotated-out session must not schedule reconnect")

        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge.isConnected }
        XCTAssertTrue(bridge.isConnected)
    }

    /// Gateway coordinate change (host/port — e.g. moving Wi-Fi → Tailscale serve)
    /// supersedes and reconnects to the NEW gateway URL.
    func testScenarioD_GatewayChange_SupersedesAndReconnectsToNewGateway() {
        let (bridge, fake, _) = connectedFixture()

        var moved = makeConfig(token: "test-token-not-real", host: "r0lling.tailnet-1234.ts.net")
        moved.gatewayPort = 443
        bridge.updateConfig(moved)

        XCTAssertEqual(fake.connectCalls.count, 2)
        guard fake.connectCalls.count == 2 else { return XCTFail("gateway change must reconnect") }
        XCTAssertEqual(fake.connectCalls[1].url.scheme, "wss", "ts.net host must use TLS (effectiveUseTLS)")
        XCTAssertEqual(fake.connectCalls[1].url.host, "r0lling.tailnet-1234.ts.net")
        // Committed ClaudeConfig.wsURL behavior: TLS + port 443 omits the explicit
        // port (wss default) — URL.port is nil, the connection still targets 443.
        XCTAssertNil(fake.connectCalls[1].url.port)
    }

    /// Non-connection settings (model profile, TTS mode, frame options) must NOT
    /// churn the socket — updateConfig is called on EVERY config didSet in the
    /// Session consumer, so only credential/gateway changes may supersede.
    func testScenarioD_NonConnectionConfigChange_NoSocketChurn() {
        let (bridge, fake, scheduler) = connectedFixture()

        var changed = makeConfig(token: "test-token-not-real") // same token/host/port
        changed.modelProfile = "sage"
        changed.ttsMode = "ios"
        changed.videoFrameInterval = 2.0
        bridge.updateConfig(changed)

        XCTAssertEqual(fake.connectCalls.count, 1, "non-connection settings must not reconnect")
        XCTAssertEqual(fake.cancelCalls, 0, "non-connection settings must not cancel the session")
        XCTAssertTrue(scheduler.delays.isEmpty)
        XCTAssertTrue(bridge.isConnected, "live session survives non-connection config changes")
    }

    /// Manual disconnect wins over rotation: config swaps, but NO auto-connect
    /// (the user explicitly turned the connection off).
    func testScenarioD_RotationWhileManualDisconnect_StaysOff() {
        let (bridge, fake, _) = connectedFixture()
        bridge.disconnect()
        let connectsAfterDisconnect = fake.connectCalls.count

        var rotated = makeConfig(token: "token-B-not-real")
        bridge.updateConfig(rotated)

        XCTAssertEqual(fake.connectCalls.count, connectsAfterDisconnect, "manual disconnect must suppress rotation reconnect")
        XCTAssertFalse(bridge.isConnected)

        // The rotated token is still used by the NEXT explicit connect.
        bridge.connectWebSocket()
        XCTAssertEqual(fake.connectCalls.count, connectsAfterDisconnect + 1)
        guard fake.connectCalls.count == connectsAfterDisconnect + 1 else { return XCTFail("connect after rotation") }
        XCTAssertEqual(fake.connectCalls.last?.headers["Authorization"], "Bearer token-B-not-real")
    }

    /// Rotation BEFORE the first connect: no auto-connect (nothing in flight), but
    /// the next explicit connect uses the new token ("next connect uses new token").
    func testScenarioD_RotationBeforeFirstConnect_NextConnectUsesNewToken() {
        let fake = ResilienceFakeTransport()
        let scheduler = ResilienceRetryScheduler()
        let bridge = ClaudeBridge(config: makeConfig(token: "token-A-not-real"), transport: fake, retryScheduler: scheduler.scheduler)

        var rotated = makeConfig(token: "token-B-not-real")
        bridge.updateConfig(rotated)
        XCTAssertEqual(fake.connectCalls.count, 0, "cold client must not auto-connect on config change")

        bridge.connectWebSocket()
        XCTAssertEqual(fake.connectCalls.count, 1)
        XCTAssertEqual(fake.connectCalls[0].headers["Authorization"], "Bearer token-B-not-real")
    }

    /// Rotation while a retry is pending (loss under the OLD token): the pending
    /// retry is cancelled and the fresh connect uses the new token; firing stale
    /// scheduler work adds no connects.
    func testScenarioD_RotationCancelsPendingRetry_FreshSchedule() {
        let (bridge, fake, scheduler) = connectedFixture(token: "token-A-not-real")

        fake.fail(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "drop under A"]))
        waitUntil { !scheduler.delays.isEmpty }

        var rotated = makeConfig(token: "token-B-not-real")
        bridge.updateConfig(rotated)
        let connects = fake.connectCalls.count
        XCTAssertEqual(connects, 2, "rotation supersedes the pending-retry state immediately")
        guard connects == 2 else { return XCTFail("rotation must reconnect") }
        XCTAssertEqual(fake.connectCalls[1].headers["Authorization"], "Bearer token-B-not-real")

        scheduler.fireAll() // stale retry from the A-era fires late
        XCTAssertEqual(fake.connectCalls.count, connects, "stale A-era retry must no-op")
    }

    // MARK: - Scenario (e): cancel/reset idempotent under rapid fire

    /// CHARACTERIZATION extension of P5-T1's disconnect pins: 5× rapid disconnect
    /// fires onDisconnect per call (committed semantics), transport.cancel is
    /// idempotent-by-contract per call, and a pending retry fired afterwards adds
    /// no connects. State stays consistent throughout.
    func testScenarioE_RapidDisconnect_Idempotent_NoZombieReconnect() {
        let (bridge, fake, scheduler) = connectedFixture()
        var disconnectCount = 0
        bridge.onDisconnect = { disconnectCount += 1 }

        // Schedule a retry first, then rapid-fire disconnects over it.
        fake.fail(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "drop"]))
        waitUntil { !scheduler.delays.isEmpty }

        for _ in 0..<5 { bridge.disconnect() }
        XCTAssertEqual(disconnectCount, 6, "committed semantics: 1 session-lost (was connected) + onDisconnect per disconnect() call")
        XCTAssertEqual(fake.cancelCalls, 6, "session-lost teardown + 5 manual cancels (idempotent by contract)")
        XCTAssertFalse(bridge.isConnected)

        scheduler.fireAll() // stale retry after rapid disconnects
        XCTAssertEqual(fake.connectCalls.count, 1, "cancelled reconnect must not run")

        // Rapid-fire reset/cancel frames after disconnect take the no-session path
        // (total functions — no crash, no frame sent).
        bridge.sendCancel()
        bridge.sendReset()
        XCTAssertEqual(fake.sentTexts.count, 0)
    }

    /// Rapid-fire cancel/reset frames WHILE connected: every frame travels with
    /// the exact wire shape, session state stays consistent, and a subsequent
    /// disconnect tears down cleanly.
    func testScenarioE_RapidCancelResetFrames_StateConsistent() {
        let (bridge, fake, _) = connectedFixture()

        for _ in 0..<5 {
            bridge.sendCancel(source: "rayban")
            bridge.sendReset(source: "iphone")
        }
        XCTAssertEqual(fake.sentTexts.count, 10)
        for (index, text) in fake.sentTexts.enumerated() {
            let frame = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
            XCTAssertEqual(frame?["type"] as? String, index % 2 == 0 ? "cancel" : "reset", "frame \(index)")
        }
        XCTAssertTrue(bridge.isConnected, "cancel/reset frames must not disturb the session")

        bridge.disconnect()
        XCTAssertFalse(bridge.isConnected)
    }

    // MARK: - Scenario (f): deinit during backoff cancels pending reconnect

    /// CHARACTERIZATION (new pin — P5-T1 did not test deinit): releasing the
    /// bridge during a pending backoff retry cancels the transport (no zombie
    /// socket) and the stale retry closure no-ops via its weak-self guard — no
    /// connect after deinit.
    func testScenarioF_DeinitDuringBackoff_CancelsPendingReconnect_NoZombieConnect() {
        let fake = ResilienceFakeTransport()
        let scheduler = ResilienceRetryScheduler()
        var bridge: ClaudeBridge? = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)
        bridge?.connectWebSocket()
        fake.deliver(#"{"type":"status","status":"connected"}"#)
        waitUntil { bridge?.isConnected == true }

        fake.fail(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "drop"]))
        waitUntil { !scheduler.delays.isEmpty }
        let connectsBeforeDeinit = fake.connectCalls.count

        bridge = nil // deinit: transport.cancel + pendingReconnectToken clear
        XCTAssertGreaterThanOrEqual(fake.cancelCalls, 1, "deinit must cancel the transport")
        let cancelsAfterDeinit = fake.cancelCalls

        scheduler.fireAll() // stale retry fires after deinit
        XCTAssertEqual(fake.connectCalls.count, connectsBeforeDeinit, "no zombie connect after deinit")
        XCTAssertEqual(fake.cancelCalls, cancelsAfterDeinit, "firing stale work must not touch the transport")
    }

    /// Deinit while a handshake is still in flight (no events yet): transport
    /// cancelled, no further activity.
    func testScenarioF_DeinitWhileConnecting_CancelsTransport() {
        let fake = ResilienceFakeTransport()
        let scheduler = ResilienceRetryScheduler()
        var bridge: ClaudeBridge? = ClaudeBridge(config: makeConfig(), transport: fake, retryScheduler: scheduler.scheduler)
        bridge?.connectWebSocket()
        XCTAssertEqual(fake.connectCalls.count, 1)

        bridge = nil
        XCTAssertGreaterThanOrEqual(fake.cancelCalls, 1, "deinit during handshake must cancel the transport")
        scheduler.fireAll()
        XCTAssertEqual(fake.connectCalls.count, 1)
    }
}

// MARK: - Test doubles (local to this file — TransportTests.swift is read-only, R12)

/// Fake transport implementing the VisionBridgeTransport contract. Differences
/// vs P5-T1's double: handlers are PARKED on both supersession and cancel (so
/// stale-delivery tests can push events through dead sessions), and deliveries
/// attempted without a live session are counted (zombie detection).
final class ResilienceFakeTransport: VisionBridgeTransport {
    private(set) var connectCalls: [VisionBridgeConnectRequest] = []
    private(set) var cancelCalls = 0
    private(set) var sentTexts: [String] = []
    private(set) var pingCalls = 0
    private(set) var sessionActive = false
    /// Events delivered while no session is live (must stay 0 in healthy flows).
    private(set) var deliveriesWithoutSession = 0
    var pingError: Error?

    private var currentHandler: ((VisionBridgeTransportEvent) -> Void)?
    /// Handlers parked by superseding connects OR cancels — stale-event drivers.
    private(set) var parkedHandlers: [(VisionBridgeTransportEvent) -> Void] = []

    func connect(request: VisionBridgeConnectRequest, handler: @escaping (VisionBridgeTransportEvent) -> Void) {
        connectCalls.append(request)
        if let old = currentHandler {
            // Production fidelity: URLSessionVisionBridgeTransport.connect tears the
            // superseded session down (teardownSession → oldTask.cancel) before
            // establishing the new one — emulated as a cancel + park.
            parkedHandlers.append(old)
            cancelCalls += 1
        }
        currentHandler = handler
        sessionActive = true
    }

    func send(text: String, completion: @escaping (Error?) -> Void) {
        guard sessionActive else { completion(VisionBridgeTransportError.noActiveSession); return }
        sentTexts.append(text)
        completion(nil)
    }

    func ping(completion: @escaping (Error?) -> Void) {
        pingCalls += 1
        guard sessionActive else { completion(VisionBridgeTransportError.noActiveSession); return }
        if let pingError { completion(pingError); return }
        completion(nil)
    }

    func cancel() {
        cancelCalls += 1
        if let handler = currentHandler { parkedHandlers.append(handler) }
        currentHandler = nil
        sessionActive = false
    }

    // Test drivers
    func deliver(_ text: String) { deliverEvent(.message(text)) }
    func fail(_ error: Error) { deliverEvent(.failure(error)) }
    func close() { deliverEvent(.closed) }

    /// Push an event through a parked (superseded/cancelled) handler — the stale
    /// callback path every generation guard must drop.
    func deliverViaParked(_ index: Int, _ event: VisionBridgeTransportEvent) {
        guard parkedHandlers.indices.contains(index) else { return }
        parkedHandlers[index](event)
    }

    private func deliverEvent(_ event: VisionBridgeTransportEvent) {
        guard let handler = currentHandler else {
            deliveriesWithoutSession += 1
            return
        }
        handler(event)
    }
}

/// Fake retry scheduler capturing (work, delay) pairs; fires ALL pending work
/// synchronously (stale-retry no-op proofs need every entry, not just the latest).
final class ResilienceRetryScheduler {
    private(set) var delays: [TimeInterval] = []
    private var pending: [() -> Void] = []

    var scheduler: RetryScheduler {
        { [weak self] work, delay in
            self?.delays.append(delay)
            self?.pending.append(work)
        }
    }

    var pendingCount: Int { pending.count }

    func fireAll() {
        let toFire = pending
        pending.removeAll()
        for work in toFire { work() }
    }
}