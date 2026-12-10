// P12-T6 G4 retest — F-P12T2-1 (HIGH): URL scheme hijack → ungated live gateway
// redirect via the Session double-consumer (applyPairingURL, no host policy).
//
// Original probe: P12-T2 probe_p12t2_pairing_bypass.swift (10/10 — handler path
// protected; store path accepts arbitrary hosts; the SESSION consumer applied
// host/port/token with NO policy = the bypass).
// Fix under test: applyPairingURL now routes through SessionPairingGate →
// VisionBridgePairingParser (scheme + credentials + port + token + host allowlist).
//
// Retest contract:
//   G4.1 SESSION-CONSUMER GATE (the fix seam): evil host → REJECTED (nil);
//        allowlisted hosts → accepted (controls). Pre-fix: no gate existed.
//   G4.2 handler path unchanged (original A1-A4/D1 — still protected).
//   G4.3 store-level syntax-only policy characteristics documented (original
//        B1/C1/C4 — CaptureGatewayPolicy remains syntax-only; the demonstrated
//        exploit chain is broken at the SESSION CONSUMER, the store gap stays a
//        documented defense-in-depth note in the closure report).
//
// Synthetic DUMMY token only (R7). Compile against .build-p12t6 HEAD libs:
//   xcrun swiftc -sdk "$(xcrun --show-sdk-path)" -target arm64-apple-macos14.0 \
//     -I .build-p12t6/out/Products/Debug <this file> \
//     .build-p12t6/debug/libR0lling.a .build-p12t6/debug/libRollingCaptureKit.a \
//     -o <tmpdir>/retest-pairing-gate
// Exit 0 = all retest checks PASS. Exit 1 = any FAIL.

import Foundation
import RollingCaptureKit

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: String = "") {
    if ok { print("[PASS] \(label)") } else { failures += 1; print("[FAIL] \(label)\(detail.isEmpty ? "" : " — \(detail)")") }
}

let dummyToken = "DUMMY-P12T6-G4-NOT-A-REAL-TOKEN"
let evilHost = "evil.example-attacker.tld"

// MARK: - G4.1 THE FIX: session-consumer gate rejects the exploit shape

let evilURL = URL(string: "visionbridge://pair?host=\(evilHost)&port=443&token=\(dummyToken)&https=1")!
check("G4.1a SESSION-CONSUMER-GATE REJECTS evil-host URL (F-P12T2-1 fixed — was: ungated apply)",
      SessionPairingGate.validatedRequest(from: evilURL) == nil,
      "gate returned a request for an evil host!")

let internetURL = URL(string: "visionbridge://pair?host=example.com&port=18790&token=\(dummyToken)")!
check("G4.1b SESSION-CONSUMER-GATE REJECTS public-internet host",
      SessionPairingGate.validatedRequest(from: internetURL) == nil)

let rfc1918URL = URL(string: "visionbridge://pair?host=192.168.1.50&port=18790&token=\(dummyToken)")!
check("G4.1c SESSION-CONSUMER-GATE ACCEPTS RFC1918 host (control)",
      SessionPairingGate.validatedRequest(from: rfc1918URL)?.host == "192.168.1.50")

let loopURL = URL(string: "visionbridge://pair?host=127.0.0.1&port=18790&token=\(dummyToken)")!
check("G4.1d SESSION-CONSUMER-GATE ACCEPTS loopback host (control)",
      SessionPairingGate.validatedRequest(from: loopURL)?.host == "127.0.0.1")

let tailscaleURL = URL(string: "visionbridge://pair?host=macbook.ts.net&port=18790&token=\(dummyToken)")!
check("G4.1e SESSION-CONSUMER-GATE ACCEPTS Tailscale MagicDNS host (control)",
      SessionPairingGate.validatedRequest(from: tailscaleURL)?.host == "macbook.ts.net")

let noTokenURL = URL(string: "visionbridge://pair?host=127.0.0.1&port=18790")!
check("G4.1f SESSION-CONSUMER-GATE REJECTS missing-token URL (parser contract)",
      SessionPairingGate.validatedRequest(from: noTokenURL) == nil)

// MARK: - G4.2 handler path unchanged (original probe A1-A4/D1)

check("G4.2a pairing host policy REJECTS arbitrary internet host",
      !VisionBridgePairingHostPolicy.isAllowed(evilHost))
check("G4.2b pairing host policy ACCEPTS loopback (control)",
      VisionBridgePairingHostPolicy.isAllowed("127.0.0.1"))
if case .failure = VisionBridgePairingParser.parse(evilURL) {
    check("G4.2c pairing parser REJECTS evil-host URL (handler path protected)", true)
} else {
    check("G4.2c pairing parser REJECTS evil-host URL (handler path protected)", false)
}

final class FakePersisting: CaptureSettingsPersisting {
    var store: [String: Data] = [:]
    func data(forKey key: String) -> Data? { store[key] }
    func set(_ data: Data?, forKey key: String) { store[key] = data }
    func removeObject(forKey key: String) { store[key] = nil }
}
final class FakeSecrets: CaptureSecretStoring {
    var savedToken = ""
    func save(_ token: String) { savedToken = token }
    func load() -> String { savedToken }
    func delete() { savedToken = "" }
}

let handlerStore = CaptureConfigStore(persisting: FakePersisting(), secrets: FakeSecrets())
let handler = VisionBridgePairingHandler(store: handlerStore)
if case .rejected = handler.handle(evilURL) {
    check("G4.2d VisionBridgePairingHandler REJECTS evil-host URL (unchanged)", true)
} else {
    check("G4.2d VisionBridgePairingHandler REJECTS evil-host URL (unchanged)", false)
}

// MARK: - G4.3 store-level characteristics (original B1/C1/C4 — documented, unchanged)

if case .valid(let host, let port) = CaptureGatewayPolicy.validate(host: evilHost, port: 443) {
    check("G4.3a CaptureGatewayPolicy VALIDATES arbitrary internet host (syntax-only — documented defense-in-depth note)",
          true, " — got valid(\(host), \(port))")
} else {
    check("G4.3a CaptureGatewayPolicy VALIDATES arbitrary internet host (syntax-only)", false)
}

let persisting = FakePersisting()
let secrets = FakeSecrets()
let store = CaptureConfigStore(persisting: persisting, secrets: secrets)
var cfg = ClaudeConfig()
cfg.gatewayHost = evilHost
cfg.gatewayPort = 443
cfg.channelToken = dummyToken
cfg.useHTTPS = true
store.saveBestEffort(cfg)
let persistedJSON = persisting.data(forKey: CaptureConfigStore.settingsDefaultsKey)
    .flatMap { String(data: $0, encoding: .utf8) } ?? ""
check("G4.3b saveBestEffort PERSISTS evil host (store-wide policy gap — documented; exploit chain broken at the consumer gate)",
      persistedJSON.contains(evilHost))
check("G4.3c settings payload does NOT contain the token (seam separation holds)",
      !persistedJSON.contains(dummyToken))

print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)
