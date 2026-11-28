import Foundation
import RollingCaptureKit

// P5-T4 G4 independent black-box client (R4: independent of the unit-test suite —
// exercises the PRODUCTION ClaudeBridge(config:) + URLSessionVisionBridgeTransport
// path against a REAL disposable bridge instance). Dummy tokens only (R7);
// port :18800 only (R14 — the live :18790 bridge is NEVER contacted).
//
// Modes:
//   wrongtoken <port> <wrong-token> <right-token>
//       Token-mismatch battery: (1) wrong token, (2) empty token, (3) correct-token
//       control. Asserts the typed auth rejection surfaces and NO retry loop runs
//       (10s observation window > first two backoff delays).
//   restart <port> <token> <duration-seconds>
//       Bridge-restart sequence: connect → (orchestrator kills the bridge) →
//       observe session-lost + backoff attempts → (orchestrator restarts it) →
//       observe recovery. Timestamped event log with MARKER lines for the harness.

let args = CommandLine.arguments
guard args.count >= 3 else {
    FileHandle.standardError.write("usage: g4_client <wrongtoken|restart> <port> ...\n".data(using: .utf8)!)
    exit(2)
}
let mode = args[1]
let port = args[2]
let start = Date()

func ts() -> String {
    String(format: "t=%5.2fs", Date().timeIntervalSince(start))
}

func makeBridge(token: String) -> ClaudeBridge {
    var config = ClaudeConfig()
    config.gatewayHost = "127.0.0.1"
    config.gatewayPort = Int(port) ?? 18800
    config.channelToken = token
    return ClaudeBridge(config: config)
}

func spin(_ seconds: TimeInterval, onTick: (() -> Void)? = nil) {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        onTick?()
    }
}

// MARK: - Mode: wrongtoken battery

if mode == "wrongtoken" {
    guard args.count >= 5 else { exit(2) }
    let wrongToken = args[3]
    let rightToken = args[4]
    var failures = 0

    func runProbe(label: String, token: String, expectConnected: Bool) {
        print("\n[\(ts())] === probe \(label): token=\(token.isEmpty ? "<empty>" : "present") expectConnected=\(expectConnected)")
        let bridge = makeBridge(token: token)
        var authErrors = 0
        var connectionLostCount = 0
        var otherErrors: [String] = []
        var statuses: [String] = []
        bridge.onAuthFailure = { _ in authErrors += 1 }
        bridge.onError = { message in
            if message.contains("Connection lost") { connectionLostCount += 1 } else { otherErrors.append(message) }
        }
        bridge.onStatus = { statuses.append($0) }
        bridge.connectWebSocket()

        let observationWindow: TimeInterval = expectConnected ? 5.0 : 10.0
        spin(observationWindow)

        let connected = statuses.contains("connected")
        print("[\(ts())] probe \(label) RESULT: authErrors=\(authErrors) connectionLost=\(connectionLostCount) connected=\(connected) statuses=\(statuses)")
        for message in otherErrors { print("[\(ts())] probe \(label) error message: \(message)") }

        if expectConnected {
            if connected && authErrors == 0 {
                print("MARKER \(label): PASS (control connected)")
            } else {
                failures += 1
                print("MARKER \(label): FAIL (control did not connect)")
            }
        } else {
            // No-retry-loop proof: exactly one typed auth rejection, zero transport
            // retries across a 10s window (longer than the 2s+4s first backoff delays).
            let noTokenLeak = otherErrors.allSatisfy { !$0.contains(token) || token.isEmpty }
            if authErrors == 1 && connectionLostCount == 0 && !connected && noTokenLeak {
                print("MARKER \(label): PASS (typed auth rejection, NO retry loop in 10s)")
            } else {
                failures += 1
                print("MARKER \(label): FAIL (authErrors=\(authErrors) connectionLost=\(connectionLostCount) connected=\(connected))")
            }
        }
    }

    runProbe(label: "wrong-token", token: wrongToken, expectConnected: false)
    runProbe(label: "empty-token", token: "", expectConnected: false)
    runProbe(label: "correct-token-control", token: rightToken, expectConnected: true)

    print(failures == 0 ? "\nMARKER battery: PASS (0 failures)" : "\nMARKER battery: FAIL (\(failures) failures)")
    exit(failures == 0 ? 0 : 1)
}

// MARK: - Mode: restart sequence

if mode == "restart" {
    guard args.count >= 5 else { exit(2) }
    let token = args[3]
    let duration = TimeInterval(args[4]) ?? 30.0

    let bridge = makeBridge(token: token)
    var sawConnected = false
    var sawSessionLost = false
    var recovered = false
    var reconnectErrors = 0

    bridge.onStatus = { status in
        if status == "connected" {
            if sawSessionLost && !recovered {
                recovered = true
                print("[\(ts())] MARKER recovered (status connected after session loss)")
            } else if !sawConnected {
                sawConnected = true
                print("[\(ts())] MARKER connected (initial session established)")
            }
        }
    }
    bridge.onError = { message in
        if message.contains("Connection lost") {
            reconnectErrors += 1
            if !sawSessionLost {
                sawSessionLost = true
                print("[\(ts())] MARKER session-lost (\(message))")
            } else {
                print("[\(ts())] reconnect attempt failed (#\(reconnectErrors)): \(message)")
            }
        } else {
            print("[\(ts())] error: \(message)")
        }
    }
    bridge.onAuthFailure = { print("[\(ts())] MARKER auth-rejection (unexpected in restart mode): \($0)") }

    print("[\(ts())] connecting to ws://127.0.0.1:\(port)/ws (token present, dummy)")
    bridge.connectWebSocket()
    spin(duration)

    print("[\(ts())] FINAL: sawConnected=\(sawConnected) sawSessionLost=\(sawSessionLost) recovered=\(recovered) reconnectErrors=\(reconnectErrors)")
    if sawConnected && sawSessionLost && recovered {
        print("MARKER restart-sequence: PASS (connect → kill → backoff attempts → restart → recovery)")
        exit(0)
    } else {
        print("MARKER restart-sequence: FAIL (sequence incomplete)")
        exit(1)
    }
}

FileHandle.standardError.write("unknown mode: \(mode)\n".data(using: .utf8)!)
exit(2)