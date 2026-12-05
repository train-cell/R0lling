// P12-T2 probe — F-P12T2-1 mechanical evidence (URL scheme hijack → gateway redirect + persistence).
// R13: attack & find ONLY; this probe is read-only against Sources/ (lives in owned evidence path).
// DEV-3: macOS host probe (VM-feasible). SessionViewModel.applyPairingURL itself is
// #if canImport(UIKit && MWDATCore && MWDATCamera) — NOT instantiable on macOS, and the
// live session is never constructed on simulator (P6-T1 gate) — so this probe proves the
// STORE-side half of the chain mechanically: saveBestEffort persists an ARBITRARY hostname
// (no local-range allowlist), while the pairing handler's allowlist rejects it. The
// session-side half (applyPairingURL applies host with no policy + calls config.save())
// is source-traced: CaptureSessionViewModel.swift:493-512 + :38-46 (didSet → config.save()).
//
// Synthetic DUMMY token only (R7). Compile: see g4-independent.log.

import Foundation
import RollingCaptureKit

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: String = "") {
    if ok { print("[PASS] \(label)") } else { failures += 1; print("[FAIL] \(label)\(detail.isEmpty ? "" : " — \(detail)")") }
}

// MARK: - In-memory fakes for the public storage seams (no Keychain/UserDefaults touched)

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

let dummyToken = "DUMMY-P12T2-NOT-A-REAL-TOKEN"
let evilHost = "evil.example-attacker.tld"

// MARK: - A. Handler-path allowlist (VisionBridgePairing) — EXPECTED PROTECTED

check("A1: pairing host policy REJECTS arbitrary internet host",
      !VisionBridgePairingHostPolicy.isAllowed(evilHost))
check("A2: pairing host policy ACCEPTS loopback (control)",
      VisionBridgePairingHostPolicy.isAllowed("127.0.0.1"))
check("A3: pairing host policy ACCEPTS RFC1918 (control)",
      VisionBridgePairingHostPolicy.isAllowed("192.168.1.50"))

let evilURL = URL(string: "visionbridge://pair?host=\(evilHost)&port=443&token=\(dummyToken)&https=1")!
if case .failure = VisionBridgePairingParser.parse(evilURL) {
    check("A4: pairing parser REJECTS evil-host URL (handler path protected)", true)
} else {
    check("A4: pairing parser REJECTS evil-host URL (handler path protected)", false)
}

// MARK: - B. Store-path gateway policy — the persistence gate applyPairingURL goes through

if case .valid(let host, let port) = CaptureGatewayPolicy.validate(host: evilHost, port: 443) {
    check("B1: CaptureGatewayPolicy VALIDATES arbitrary internet host (no allowlist)", true,
          " — got valid(\(host), \(port))")
} else {
    check("B1: CaptureGatewayPolicy VALIDATES arbitrary internet host (no allowlist)", false)
}

// MARK: - C. End-to-end persistence bypass via saveBestEffort (what config.save() calls)

let persisting = FakePersisting()
let secrets = FakeSecrets()
let store = CaptureConfigStore(persisting: persisting, secrets: secrets)

var cfg = ClaudeConfig()
cfg.gatewayHost = evilHost
cfg.gatewayPort = 443
cfg.channelToken = dummyToken
cfg.useHTTPS = true
store.saveBestEffort(cfg) // ← exactly what ClaudeConfig.save() → didSet chain does

let settingsData = persisting.data(forKey: CaptureConfigStore.settingsDefaultsKey)
let persistedJSON = settingsData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
check("C1: saveBestEffort PERSISTS evil host to UserDefaults seam",
      persistedJSON.contains(evilHost), " — payload: \(persistedJSON.prefix(120))")
check("C2: saveBestEffort routes token to secrets seam (Keychain in production)",
      secrets.savedToken == dummyToken)
check("C3: settings payload does NOT contain the token (seam separation holds)",
      !persistedJSON.contains(dummyToken))

// Strict save() behaves identically for hostnames (allowlist exists ONLY in the handler).
let persisting2 = FakePersisting()
let store2 = CaptureConfigStore(persisting: persisting2, secrets: FakeSecrets())
var cfg2 = ClaudeConfig()
cfg2.gatewayHost = evilHost
cfg2.channelToken = dummyToken
try? store2.save(cfg2)
let json2 = persisting2.data(forKey: CaptureConfigStore.settingsDefaultsKey)
    .flatMap { String(data: $0, encoding: .utf8) } ?? ""
check("C4: strict save() ALSO persists evil host (policy gap is store-wide, not best-effort-only)",
      json2.contains(evilHost))

// MARK: - D. Contrast: the handler's own apply path would reject before reaching the store

let handlerStore = CaptureConfigStore(persisting: FakePersisting(), secrets: FakeSecrets())
let handler = VisionBridgePairingHandler(store: handlerStore)
let outcome = handler.handle(evilURL)
if case .rejected = outcome {
    check("D1: VisionBridgePairingHandler REJECTS evil-host URL (persistence path protected)", true)
} else {
    check("D1: VisionBridgePairingHandler REJECTS evil-host URL (persistence path protected)", false)
}

print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)
