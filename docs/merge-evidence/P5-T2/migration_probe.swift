// P5-T2 G4a/G4d independent probe — REAL on-disk UserDefaults suite (not fakes).
// VM substitution per task contract: "seed a fixture with OLD-format data (exact
// VB key layout from CaptureConfig.swift's save path) into an isolated UserDefaults
// suite → run migration → assert converted values + idempotent second run".
//
// Compile (from repo root, DEVELOPER_DIR set):
//   swiftc -target arm64-apple-macos14.0 -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
//     -I .build-p5t2/out/Products/Debug \
//     docs/merge-evidence/P5-T2/migration_probe.swift \
//     .build-p5t2/out/Products/Debug/libRollingCaptureKit.a \
//     -framework Security -o /tmp/p5t2-probe
// Run: /tmp/p5t2-probe  → exit 0 = all checks passed.
import Foundation
import RollingCaptureKit

/// Real UserDefaults suite wrapper (production protocol conformance, isolated suite).
final class SuitePersisting: CaptureSettingsPersisting {
    let defaults: UserDefaults
    init(suiteName: String) {
        guard let d = UserDefaults(suiteName: suiteName) else { fatalError("cannot open suite") }
        defaults = d
    }
    func data(forKey key: String) -> Data? { defaults.data(forKey: key) }
    func set(_ data: Data?, forKey key: String) { defaults.set(data, forKey: key) }
    func removeObject(forKey key: String) { defaults.removeObject(forKey: key) }
}

/// In-memory secrets fake — the probe never touches a real Keychain.
final class ProbeSecrets: CaptureSecretStoring {
    private var token = ""
    func save(_ t: String) { token = t }
    func load() -> String { token }
    func delete() { token = "" }
}

var failures = 0
func check(_ cond: Bool, _ label: String) {
    print("\(cond ? "PASS" : "FAIL"): \(label)")
    if !cond { failures += 1 }
}

let suiteName = "P5T2.migration.probe.\(UUID().uuidString)"
let persisting = SuitePersisting(suiteName: suiteName)
let secrets = ProbeSecrets()

// (a) Seed OLD-format data — exact VB layout from CaptureConfig.swift's save
// path: JSON of the non-secret fields under "VisionBridgeConfig"; the token was
// never part of this payload (CodingKeys excluded it).
let legacy: [String: Any] = [
    "gatewayHost": "10.0.0.5", "gatewayPort": 9000, "useHTTPS": false,
    "modelProfile": "sage", "ttsMode": "ios", "videoFrameInterval": 2.0,
    "videoJPEGQuality": 0.5, "speechPauseThreshold": 1.0,
    "useLocalServerSTT": false, "sttLocale": "en-US",
]
persisting.set(try! JSONSerialization.data(withJSONObject: legacy), forKey: "VisionBridgeConfig")

let store = CaptureConfigStore(persisting: persisting, secrets: secrets)
let o1 = store.migrateLegacyIfNeeded()
check(o1 == .migrated, "run 1 migrates legacy payload")
let c1 = store.load()
check(c1.gatewayHost == "10.0.0.5" && c1.gatewayPort == 9000, "values preserved (host/port)")
check(c1.modelProfile == "sage" && c1.ttsMode == "ios", "values preserved (profile/tts)")
check(c1.videoFrameInterval == 2.0 && c1.videoJPEGQuality == 0.5, "values preserved (frame/quality)")
check(c1.channelToken == "", "token empty after migration (old Keychain item orphaned — F-KN-1)")
check(persisting.data(forKey: "VisionBridgeConfig") == nil, "legacy key removed after cutover")
check(persisting.data(forKey: "r0lling.capture.settings") != nil, "unified key written")

// Idempotency: a late re-seed with DIFFERENT values must not be picked up.
let legacy2: [String: Any] = ["gatewayHost": "192.168.1.99", "gatewayPort": 1234]
persisting.set(try! JSONSerialization.data(withJSONObject: legacy2), forKey: "VisionBridgeConfig")
let o2 = store.migrateLegacyIfNeeded()
check(o2 == .alreadyMigrated, "run 2 is a no-op (migration flag)")
let c2 = store.load()
check(c2.gatewayHost == "10.0.0.5" && c2.gatewayPort == 9000, "run 2 values unchanged (first-run wins)")

// Token round-trip through the secrets seam + no plaintext leak into suite bytes.
var cfg = c1
cfg.channelToken = "probe-fake-token-abcdef"
try! store.save(cfg)
check(secrets.load() == "probe-fake-token-abcdef", "token travels via secrets seam only")
let allText = persisting.defaults.dictionaryRepresentation().values.map { "\($0)" }.joined()
check(!allText.contains("probe-fake-token"), "no token bytes in ANY defaults value (R7)")

// Strict save rejects invalid gateways (contract: invalid URL rejection).
var badPort = c1; badPort.gatewayPort = 0
do {
    try store.save(badPort)
    check(false, "strict save rejects port 0")
} catch CaptureConfigStoreError.invalidGateway {
    check(true, "strict save rejects port 0 (invalidGateway)")
} catch {
    check(false, "strict save port 0 threw unexpected error")
}

// (d) Invalid URL rejection probe table (malformed host/scheme/port).
let table: [(String, Int, Bool)] = [
    ("", 18790, true),                        // empty → loopback fallback (characterization parity)
    ("   ", 18790, true),                     // whitespace-only → loopback fallback
    ("127.0.0.1", 18790, true),               // loopback default
    ("gateway.example.com", 8080, true),      // non-loopback DNS (characterization parity)
    ("10.0.0.5", 18790, true),                // non-loopback IP (characterization parity)
    ("myhost.ts.net", 18790, true),           // Tailscale host (characterization parity)
    ("http://10.0.0.5:9000/base", 18790, true), // scheme/port/path stripped (characterization parity)
    ("ftp://host.example.com", 18790, true),  // arbitrary scheme normalized away
    ("bad host", 18790, false),               // interior space → malformed
    ("hos\tt", 18790, false),                 // interior control char → malformed
    ("host", 0, false),                       // port low boundary violation
    ("host", -1, false),                      // port negative
    ("host", 65536, false),                   // port high boundary violation
    ("host", 1, true),                        // port low boundary valid
    ("host", 65535, true),                    // port high boundary valid
    ("[::1]", 8080, false),                   // IPv6 literal unsupported (documented limitation)
]
for (h, p, expectValid) in table {
    let valid: Bool
    if case .valid = CaptureGatewayPolicy.validate(host: h, port: p) { valid = true } else { valid = false }
    check(valid == expectValid, "policy(\(h.debugDescription), \(p)) → \(valid ? "valid" : "invalid") (expected \(expectValid ? "valid" : "invalid"))")
}

// Cleanup the real suite.
persisting.defaults.removePersistentDomain(forName: suiteName)

print(failures == 0 ? "PROBE-OK (all checks passed)" : "PROBE-FAILED (\(failures) failures)")
exit(failures == 0 ? 0 : 1)