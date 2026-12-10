import Foundation

// P8-T1 G4 independent probe (R4: verification beyond unit tests).
//
// Compiled TOGETHER with the full production Sources/RollingCaptureKit sources
// (single-module swiftc invocation — same frontend as the package build), so this
// probe exercises the REAL production code, not test doubles:
//   - `matrix`    : the full AIRoutingPolicy decision table (8 rows) executed
//                  outside XCTest, straight from the production source file.
//   - `signal`    : live bridge reachability (GET /health) → production
//                  AIRoutingPolicy decisions for voice/vision — ties the real
//                  bridge state to the production decision code.
//   - `turnflow`  : the PRODUCTION ClaudeBridge (VisionBridgeClient) WS turn flow
//                  against a disposable bridge instance: connect (Bearer dummy
//                  token, header-only R7) → status connected → chat frame →
//                  thinking/reply frames from the bridge's Hermes leg.
//
// R14: disposable instance only (task-specified :18800 + dummy token); the live
// :18790 bridge is NEVER contacted. R7: dummy token only; no secrets in output.

@main
struct P8T1RoutingProbe {
    static func main() {
        let args = CommandLine.arguments
        guard args.count >= 2 else {
            print("usage: p8t1_routing_probe <matrix|signal|turnflow> [port] [token]")
            exit(2)
        }
        switch args[1] {
        case "matrix": matrix()
        case "signal":
            guard args.count >= 3, let port = Int(args[2]) else { usage("signal <port>"); exit(2) }
            signal(port: port)
        case "turnflow":
            guard args.count >= 4, let port = Int(args[2]) else { usage("turnflow <port> <token>"); exit(2) }
            turnFlow(port: port, token: args[3])
        default: usage("unknown mode"); exit(2)
        }
    }

    static func usage(_ hint: String) { print(hint) }

    // MARK: - matrix: production decision table, outside XCTest

    static func matrix() {
        var failures = 0
        func check(_ name: String, _ got: AIRoutingDecision, _ want: AIRoutingDecision) {
            if got == want {
                print("PASS \(name) → \(got)")
            } else {
                failures += 1
                print("FAIL \(name): got \(got), want \(want)")
            }
        }
        func avail(_ hermes: Bool, _ direct: Bool, _ bridge: Bool) -> AIRoutingAvailability {
            AIRoutingAvailability(hermesTextAvailable: hermes, directTextAvailable: direct, bridgeReachable: bridge)
        }

        // The 8 contract rows (task DESIGN decision table).
        check("text+hermes-ok", AIRoutingPolicy.decide(modality: .text, availability: avail(true, true, false)), .hermes)
        check("text+hermes-ok+direct-down", AIRoutingPolicy.decide(modality: .text, availability: avail(true, false, false)), .hermes)
        check("text+hermes-down+direct-ok", AIRoutingPolicy.decide(modality: .text, availability: avail(false, true, false)), .direct)
        check("text+both-down", AIRoutingPolicy.decide(modality: .text, availability: avail(false, false, false)), .error(.noTextProviderConfigured))
        check("voice+bridge-ok", AIRoutingPolicy.decide(modality: .voice, availability: avail(false, false, true)), .bridgeVoice)
        check("voice+bridge-down", AIRoutingPolicy.decide(modality: .voice, availability: avail(true, true, false)), .error(.bridgeUnavailable))
        check("vision+bridge-ok", AIRoutingPolicy.decide(modality: .vision, availability: avail(false, false, true)), .bridgeVision)
        check("vision+bridge-down", AIRoutingPolicy.decide(modality: .vision, availability: avail(true, true, false)), .error(.bridgeUnavailable))

        // Modality isolation sweep (24 combinations): every modality stays in its family.
        for modality in AIRoutingModality.allCases {
            for hermes in [true, false] {
                for direct in [true, false] {
                    for bridge in [true, false] {
                        let d = AIRoutingPolicy.decide(modality: modality, availability: avail(hermes, direct, bridge))
                        let ok: Bool
                        switch modality {
                        case .text: ok = (d == .hermes || d == .direct || d == .error(.noTextProviderConfigured))
                        case .voice: ok = (d == .bridgeVoice || d == .error(.bridgeUnavailable))
                        case .vision: ok = (d == .bridgeVision || d == .error(.bridgeUnavailable))
                        }
                        if !ok { failures += 1; print("FAIL isolation \(modality)/\(hermes)/\(direct)/\(bridge) → \(d)") }
                    }
                }
            }
        }
        print("MATRIX: \(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: - signal: live bridge reachability → production decisions

    static func signal(port: Int) {
        let url = URL(string: "http://127.0.0.1:\(port)/health")!
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        let semaphore = DispatchSemaphore(value: 0)
        var reachable = false
        let task = URLSession.shared.dataTask(with: request) { data, response, _ in
            let http = response as? HTTPURLResponse
            reachable = (http?.statusCode == 200)
            semaphore.signal()
        }
        task.resume()
        semaphore.wait()
        print("SIGNAL: /health reachable=\(reachable)")

        let voice = AIRoutingPolicy.decide(
            modality: .voice,
            availability: AIRoutingAvailability(hermesTextAvailable: false, directTextAvailable: false, bridgeReachable: reachable))
        let vision = AIRoutingPolicy.decide(
            modality: .vision,
            availability: AIRoutingAvailability(hermesTextAvailable: false, directTextAvailable: false, bridgeReachable: reachable))
        print("SIGNAL: voice decision → \(voice)")
        print("SIGNAL: vision decision → \(vision)")

        let wantVoice: AIRoutingDecision = reachable ? .bridgeVoice : .error(.bridgeUnavailable)
        let wantVision: AIRoutingDecision = reachable ? .bridgeVision : .error(.bridgeUnavailable)
        let ok = (voice == wantVoice && vision == wantVision)
        print(ok ? "SIGNAL: PASS (live state → production decision consistent)" : "SIGNAL: FAIL")
        exit(ok ? 0 : 1)
    }

    // MARK: - turnflow: production ClaudeBridge WS turn flow vs disposable bridge

    static func turnFlow(port: Int, token: String) {
        var config = ClaudeConfig()
        config.gatewayHost = "127.0.0.1"
        config.gatewayPort = port
        config.channelToken = token // dummy (R7); travels header-only inside the client (P5-T1 contract)
        config.ttsMode = "ios"

        let bridge = ClaudeBridge(config: config) // PRODUCTION init → URLSessionVisionBridgeTransport
        var sawConnected = false
        var sawThinking = false
        var replyText: String?

        bridge.onStatus = { [weak bridge] status in
            if status == "connected", !sawConnected {
                sawConnected = true
                print("TURNFLOW: status connected → sending chat frame (source=iphone)")
                bridge?.sendMessage(text: "P8-T1 routing probe turn", source: "iphone")
            }
        }
        bridge.onThinking = { _ in
            if !sawThinking { sawThinking = true; print("TURNFLOW: thinking frame received") }
        }
        bridge.onReply = { text, _ in
            replyText = text
            print("TURNFLOW: reply frame received (\(text.count) chars): \(text.prefix(70))")
            bridge.disconnect() // strong local capture — probe exits right after
        }
        bridge.onError = { message in print("TURNFLOW: error event: \(message)") }
        bridge.onDisconnect = { print("TURNFLOW: disconnected") }

        bridge.connectWebSocket()

        // Hard-bound the wait (mock Hermes answers in <2s; 25s is generous).
        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline, replyText == nil {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1))
        }

        let ok = sawConnected && replyText != nil && !(replyText?.isEmpty ?? true)
        print("TURNFLOW: connected=\(sawConnected) thinking=\(sawThinking) reply=\(replyText != nil ? "yes" : "no")")
        print(ok ? "TURNFLOW: PASS (production client → bridge → Hermes leg)" : "TURNFLOW: FAIL")
        bridge.disconnect()
        exit(ok ? 0 : 1)
    }
}