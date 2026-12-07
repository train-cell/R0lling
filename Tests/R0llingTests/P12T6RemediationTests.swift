import XCTest
@testable import R0lling
import RollingCaptureKit
import Foundation

// P12-T6 remediation tests (master plan §8 P12-T6; CONTINUITY.md backlog).
//
// Stage-1 RED set — every test here compiles against the PRE-FIX public API and
// FAILS until the corresponding remediation lands (g2-tdd.log records red→green):
//   1. F-P12T2-1 (HIGH): applyPairingURL must route through the pairing host
//      policy gate (source contract — SessionViewModel is platform-guarded and
//      not instantiable on the macOS test host, P12-T2 ML-1; the ConfigMigration
//      F-KN-1 test establishes the source-contract pattern).
//   2. F-P12T2-2 (LOW): no journal-adjacent text / QR-barcode content in print()
//      of the owned sources (os_log .private is the required channel).
//   3. F-P12T5-1 (MEDIUM per dispatch): backup manifest v2 integrity —
//      same-size media tamper + manifest content injection must FAIL CLOSED;
//      v2 bundles carry integrity.json + mediaHashes; a v2 bundle missing its
//      integrity sidecar must fail closed; v1 bundles keep read-compat.
//
// R7: all fixture content is synthetic; no secrets, no personal data.

final class P12T6RemediationTests: XCTestCase {

    /// Restore-target dirs created by freshRestoreTarget (cleaned in tearDown —
    /// no test garbage left in the repo tree).
    private var createdTestDirs: [URL] = []

    override func tearDown() {
        for dir in createdTestDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        createdTestDirs.removeAll()
        // Best-effort removal of the (then empty) fixture root; fails harmlessly
        // if a parallel run still has fixtures there.
        try? FileManager.default.removeItem(
            at: packageRoot.appendingPathComponent(".p12t6-test-tmp")
        )
    }

    // MARK: - Source-scan helpers (ConfigMigrationTests F-KN-1 pattern)

    private var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // R0llingTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // package root
    }

    private func sourceText(_ relativePath: String) throws -> String {
        try String(contentsOf: packageRoot.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// Extracts a function body by brace matching from its declaration line.
    private func functionBody(_ source: String, declaringWith declPrefix: String) -> String? {
        guard let start = source.range(of: declPrefix) else { return nil }
        var depth = 0
        var index = source.startIndex
        // advance to the first "{" of the declaration
        guard let brace = source[start.upperBound...].firstIndex(of: "{") else { return nil }
        index = brace
        while index < source.endIndex {
            let ch = source[index]
            if ch == "{" { depth += 1 } else if ch == "}" {
                depth -= 1
                if depth == 0 {
                    return String(source[brace...index])
                }
            }
            index = source.index(after: index)
        }
        return nil
    }

    // MARK: - 1. F-P12T2-1 (HIGH) — pairing host-policy gate on the Session consumer

    func testFP12T21ApplyPairingURLRoutesThroughHostPolicyGate() throws {
        let source = try sourceText("Sources/RollingCaptureKit/Session/CaptureSessionViewModel.swift")
        guard let body = functionBody(source, declaringWith: "public func applyPairingURL") else {
            return XCTFail("applyPairingURL not found in CaptureSessionViewModel.swift")
        }
        // The gate MUST be the shared pairing parser/policy (VisionBridgePairingHostPolicy
        // allowlist via VisionBridgePairingParser) — the same policy VisionBridgePairingHandler
        // enforces. A non-allowlisted host must never reach config apply / reconnect / save.
        let gated = body.contains("SessionPairingGate.validatedRequest")
            || body.contains("VisionBridgePairingParser.parse")
        XCTAssertTrue(gated, """
            F-P12T2-1: applyPairingURL applies pairing URLs with NO host-policy gate \
            (ungated double consumer → live gateway redirect + persistence of arbitrary hosts). \
            Route it through SessionPairingGate/VisionBridgePairingParser before applying config.
            """)
    }

    // MARK: - 2. F-P12T2-2 (LOW) — print() log-discipline bypass in owned sources

    func testFP12T22NoJournalTextPrintInSessionViewModel() throws {
        let source = try sourceText("Sources/RollingCaptureKit/Session/CaptureSessionViewModel.swift")
        let leakingLines = source.split(separator: "\n").filter { line in
            line.contains("print(") && line.contains("\\(text")
        }
        XCTAssertTrue(leakingLines.isEmpty, """
            F-P12T2-2: print() leaks journal-adjacent sent text to console/sysdiagnose \
            (untruncated). Route through os_log with privacy: .private or remove: \
            \(leakingLines.map { String($0.trimmingCharacters(in: .whitespaces)).prefix(80) })
            """)
    }

    func testFP12T22NoQRBarcodeContentPrintInCameraManager() throws {
        let source = try sourceText("Sources/RollingCaptureKit/Camera/CameraManager.swift")
        let leakingLines = source.split(separator: "\n").filter { line in
            line.contains("print(") && line.contains("\\(stringValue")
        }
        XCTAssertTrue(leakingLines.isEmpty, """
            F-P12T2-2: print() leaks detected QR/barcode content to console/sysdiagnose. \
            Route through os_log with privacy: .private or remove: \
            \(leakingLines.map { String($0.trimmingCharacters(in: .whitespaces)).prefix(80) })
            """)
    }

    // MARK: - 3. F-P12T5-1 — backup bundle integrity (manifest v2)

    private struct BackupFixture {
        let sourceDir: URL
        let storage: JSONFileStorageService
        let media: MediaStorageService
        let engine: BackupRestoreEngine
        let entryContent: String
        let mediaBytes: Data
    }

    /// Seeds a journal entry with one photo attachment through the REAL production
    /// persistence stack (P12-T5 probe pattern; synthetic bytes only).
    private func makeFixture(_ name: String) async throws -> BackupFixture {
        let base = packageRoot.appendingPathComponent(".p12t6-test-tmp", isDirectory: true)
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        let persistence = base.appendingPathComponent("R0lling", isDirectory: true)
        try FileManager.default.createDirectory(at: persistence, withIntermediateDirectories: true)
        let storage = JSONFileStorageService(storageURL: persistence.appendingPathComponent("journal_v1.json"))
        let media = MediaStorageService(
            baseDirectory: persistence.appendingPathComponent("Media"),
            paradekampseElegxoXorou: true
        )
        // Synthetic fixture bytes (64 B) — the backup path copies bytes, no image validation.
        let mediaBytes = Data((0..<64).map { UInt8($0 & 0xFF) })
        let attachment = try await media.saveMediaFile(
            data: mediaBytes, originalFilename: "frame.jpg", mediaType: .photo
        )
        var entry = JournalEntry(content: "P12T6 fixture entry — synthetic", source: .glasses)
        entry.attachments = [attachment]
        try await storage.saveEntry(entry)
        let engine = BackupRestoreEngine(storage: storage, mediaStorage: media)
        return BackupFixture(
            sourceDir: base, storage: storage, media: media, engine: engine,
            entryContent: "P12T6 fixture entry — synthetic", mediaBytes: mediaBytes
        )
    }

    private func freshRestoreTarget(_ name: String) throws -> (URL, JSONFileStorageService, MediaStorageService) {
        let base = packageRoot.appendingPathComponent(".p12t6-test-tmp", isDirectory: true)
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        createdTestDirs.append(base)
        let persistence = base.appendingPathComponent("R0lling", isDirectory: true)
        try FileManager.default.createDirectory(at: persistence, withIntermediateDirectories: true)
        return (
            base,
            JSONFileStorageService(storageURL: persistence.appendingPathComponent("journal_v1.json")),
            MediaStorageService(
                baseDirectory: persistence.appendingPathComponent("Media"),
                paradekampseElegxoXorou: true
            )
        )
    }

    private func bundledMediaFile(_ bundle: URL) throws -> URL {
        guard let en = FileManager.default.enumerator(
            at: bundle.appendingPathComponent("Media/Photos"), includingPropertiesForKeys: nil
        ) else { throw NSError(domain: "P12T6Test", code: 1) }
        for case let u as URL in en where u.pathExtension == "jpg" { return u }
        throw NSError(domain: "P12T6Test", code: 2)
    }

    /// T1 equivalent — SAME-SIZE byte flip inside bundled media must FAIL CLOSED
    /// (manifest v2 per-file hash verification). RED pre-fix: restore accepts.
    func testBackupV2SameSizeMediaTamperFailsClosed() async throws {
        let fixture = try await makeFixture("tamper-media")
        defer { try? FileManager.default.removeItem(at: fixture.sourceDir) }
        let bundle = try await fixture.engine.createBackupBundle()
        defer { try? FileManager.default.removeItem(at: bundle) }

        let mediaFile = try bundledMediaFile(bundle)
        var bytes = try Data(contentsOf: mediaFile)
        bytes[bytes.count / 2] ^= 0xFF // single-byte flip, size unchanged
        try bytes.write(to: mediaFile)

        let (_, storage, media) = try freshRestoreTarget("tamper-target")
        let engine = BackupRestoreEngine(storage: storage, mediaStorage: media)
        do {
            _ = try await engine.restoreFromBackupBundle(bundleURL: bundle)
            XCTFail("F-P12T5-1: same-size media tamper was ACCEPTED (fail-open) — manifest v2 per-file hash verification required")
        } catch {
            let ns = error as NSError
            XCTAssertEqual(ns.domain, AppErrorTaxonomy.backupDomain, "typed backup error expected, got \(ns)")
            // Tampered bytes must NOT be installed anywhere.
            let entries = try await storage.getAllEntries()
            for entry in entries {
                for att in entry.attachments where att.mediaType == .photo {
                    let url = try media.getMediaFileURL(relativePath: att.relativePath)
                    let installed = try Data(contentsOf: url)
                    XCTAssertNotEqual(installed, bytes, "tampered bytes installed")
                }
            }
        }
    }

    /// T3 equivalent — manifest CONTENT injection must FAIL CLOSED (device-bound
    /// HMAC over manifest bytes). RED pre-fix: injection accepted.
    func testBackupV2ManifestContentInjectionFailsClosed() async throws {
        let fixture = try await makeFixture("tamper-manifest")
        defer { try? FileManager.default.removeItem(at: fixture.sourceDir) }
        let bundle = try await fixture.engine.createBackupBundle()
        defer { try? FileManager.default.removeItem(at: bundle) }

        let manifestURL = bundle.appendingPathComponent("manifest.json")
        let injectedMarker = "P12T6-INJECTED-BY-ATTACKER"
        guard var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any],
              var entries = obj["entries"] as? [[String: Any]] else {
            return XCTFail("manifest parse failed")
        }
        guard let idx = entries.firstIndex(where: { ($0["source"] as? String) == "glasses" }) else {
            return XCTFail("no glasses entry in manifest")
        }
        entries[idx]["content"] = injectedMarker
        obj["entries"] = entries
        let reencoded = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
        try reencoded.write(to: manifestURL)

        let (_, storage, media) = try freshRestoreTarget("inject-target")
        let engine = BackupRestoreEngine(storage: storage, mediaStorage: media)
        do {
            _ = try await engine.restoreFromBackupBundle(bundleURL: bundle)
            let entries = try await storage.getAllEntries()
            let injected = entries.contains { $0.content == injectedMarker }
            XCTFail("F-P12T5-1: manifest content injection was ACCEPTED (injected=\(injected)) — device-bound HMAC over manifest required")
        } catch {
            let ns = error as NSError
            XCTAssertEqual(ns.domain, AppErrorTaxonomy.backupDomain, "typed backup error expected, got \(ns)")
            let entries = try await storage.getAllEntries()
            XCTAssertFalse(entries.contains { $0.content == injectedMarker }, "injected content imported")
        }
    }

    /// v2 structure — a fresh bundle must carry the integrity sidecar + per-file
    /// hashes. RED pre-fix: no integrity.json, no mediaHashes.
    func testBackupV2BundleCarriesIntegritySidecarAndMediaHashes() async throws {
        let fixture = try await makeFixture("v2-structure")
        defer { try? FileManager.default.removeItem(at: fixture.sourceDir) }
        let bundle = try await fixture.engine.createBackupBundle()
        defer { try? FileManager.default.removeItem(at: bundle) }

        let integrityURL = bundle.appendingPathComponent("integrity.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: integrityURL.path),
                      "F-P12T5-1: bundle lacks integrity.json sidecar (manifest v2 required)")
        let manifestData = try Data(contentsOf: bundle.appendingPathComponent("manifest.json"))
        guard let obj = try JSONSerialization.jsonObject(with: manifestData) as? [String: Any] else {
            return XCTFail("manifest parse failed")
        }
        XCTAssertEqual(obj["schemaVersion"] as? Int, 2, "new bundles must be schema v2")
        XCTAssertNotNil(obj["mediaHashes"] as? [String: String], "v2 manifest must carry per-file sha256 hashes")
    }

    /// A v2 bundle whose integrity sidecar is missing must FAIL CLOSED.
    /// RED pre-fix: no sidecar exists to delete and restore succeeds (v1 behavior).
    func testBackupV2MissingIntegrityFailsClosed() async throws {
        let fixture = try await makeFixture("v2-no-integrity")
        defer { try? FileManager.default.removeItem(at: fixture.sourceDir) }
        let bundle = try await fixture.engine.createBackupBundle()
        defer { try? FileManager.default.removeItem(at: bundle) }

        let integrityURL = bundle.appendingPathComponent("integrity.json")
        guard FileManager.default.fileExists(atPath: integrityURL.path) else {
            // Pre-fix world (v1 bundle): simulate the attack shape — force a v2 manifest
            // without the sidecar and require fail-closed.
            let manifestURL = bundle.appendingPathComponent("manifest.json")
            guard var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any] else {
                return XCTFail("manifest parse failed")
            }
            obj["schemaVersion"] = 2
            let reencoded = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
            try reencoded.write(to: manifestURL)
            let (_, storage, media) = try freshRestoreTarget("v2-no-integrity-target")
            let engine = BackupRestoreEngine(storage: storage, mediaStorage: media)
            do {
                _ = try await engine.restoreFromBackupBundle(bundleURL: bundle)
                XCTFail("F-P12T5-1: v2 manifest without integrity sidecar was ACCEPTED — must fail closed")
            } catch {
                let ns = error as NSError
                XCTAssertEqual(ns.domain, AppErrorTaxonomy.backupDomain)
            }
            return
        }
        try FileManager.default.removeItem(at: integrityURL)

        let (_, storage, media) = try freshRestoreTarget("v2-no-integrity-target")
        let engine = BackupRestoreEngine(storage: storage, mediaStorage: media)
        do {
            _ = try await engine.restoreFromBackupBundle(bundleURL: bundle)
            XCTFail("F-P12T5-1: v2 manifest without integrity sidecar was ACCEPTED — must fail closed")
        } catch {
            let ns = error as NSError
            XCTAssertEqual(ns.domain, AppErrorTaxonomy.backupDomain)
        }
    }

    /// v1 read-compat — a schema-v1 bundle (no integrity data) must still restore
    /// (warn-if-absent). Green pre- AND post-fix by design: compatibility guard.
    func testBackupV1BundleRestoreCompat() async throws {
        let fixture = try await makeFixture("v1-compat")
        defer { try? FileManager.default.removeItem(at: fixture.sourceDir) }
        let bundle = try await fixture.engine.createBackupBundle()
        defer { try? FileManager.default.removeItem(at: bundle) }

        // Downgrade to the v1 shape: schemaVersion 1, no mediaHashes, no sidecar.
        let manifestURL = bundle.appendingPathComponent("manifest.json")
        guard var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any] else {
            return XCTFail("manifest parse failed")
        }
        obj["schemaVersion"] = 1
        obj.removeValue(forKey: "mediaHashes")
        let reencoded = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
        try reencoded.write(to: manifestURL)
        let integrityURL = bundle.appendingPathComponent("integrity.json")
        if FileManager.default.fileExists(atPath: integrityURL.path) {
            try FileManager.default.removeItem(at: integrityURL)
        }

        let (_, storage, media) = try freshRestoreTarget("v1-compat-target")
        let engine = BackupRestoreEngine(storage: storage, mediaStorage: media)
        let result = try await engine.restoreFromBackupBundle(bundleURL: bundle)
        XCTAssertEqual(result.restoredEntries, 1, "v1 bundle must restore (read-compat)")
        XCTAssertEqual(result.restoredMedia, 1)
    }

    // MARK: - Post-implementation characterization (added after the F-P12T2-1 gate
    // landed — pins the new seam's semantics; the red→green proof for the wiring is
    // testFP12T21ApplyPairingURLRoutesThroughHostPolicyGate above, per g2-tdd.log)

    /// SessionPairingGate rejects non-allowlisted hosts (the F-P12T2-1 exploit shape:
    /// evil.example-attacker.tld from the P12-T2 probe) and accepts allowlisted ones.
    func testSessionPairingGateHostPolicy() throws {
        let dummyToken = "DUMMY-P12T6-NOT-A-REAL-TOKEN"
        let evilURL = URL(string: "visionbridge://pair?host=evil.example-attacker.tld&port=443&token=\(dummyToken)&https=1")!
        XCTAssertNil(SessionPairingGate.validatedRequest(from: evilURL), "evil host must be rejected by the gate")

        // Public-internet hostname (not in the allowlist) — rejected.
        let internetURL = URL(string: "visionbridge://pair?host=example.com&port=18790&token=\(dummyToken)")!
        XCTAssertNil(SessionPairingGate.validatedRequest(from: internetURL), "public-internet host must be rejected")

        // Allowlisted controls (same classes as VisionBridgePairingHostPolicyTests).
        for host in ["127.0.0.1", "192.168.1.50", "10.0.0.5", "macbook.ts.net"] {
            let url = URL(string: "visionbridge://pair?host=\(host)&port=18790&token=\(dummyToken)")!
            let request = SessionPairingGate.validatedRequest(from: url)
            XCTAssertNotNil(request, "allowlisted host \(host) must pass the gate")
            XCTAssertEqual(request?.host, host)
        }

        // Malformed / missing-parameter URLs are rejected (parser contract).
        let noToken = URL(string: "visionbridge://pair?host=127.0.0.1&port=18790")!
        XCTAssertNil(SessionPairingGate.validatedRequest(from: noToken), "missing token must be rejected")
        let wrongScheme = URL(string: "https://example.com/pair?host=127.0.0.1&port=18790&token=\(dummyToken)")!
        XCTAssertNil(SessionPairingGate.validatedRequest(from: wrongScheme), "wrong scheme must be rejected")
    }

    /// Hermetic integrity-key seam: a key provider that fails makes v2 restore FAIL
    /// CLOSED (typed backup error) — no silent fallback, no install.
    func testBackupV2RestoreFailsClosedWhenIntegrityKeyUnavailable() async throws {
        struct FailingKeys: BackupIntegrityKeyStoring {
            func integrityKey() throws -> Data {
                throw NSError(domain: AppErrorTaxonomy.backupDomain, code: AppErrorTaxonomy.backupInvalidManifest, userInfo: [
                    NSLocalizedDescriptionKey: "key unavailable (test)"
                ])
            }
        }

        let fixture = try await makeFixture("key-unavailable")
        defer { try? FileManager.default.removeItem(at: fixture.sourceDir) }
        // Export with a WORKING in-memory key, restore with a FAILING one.
        struct FixedKeys: BackupIntegrityKeyStoring {
            func integrityKey() throws -> Data { Data((0..<32).map { UInt8($0) }) }
        }
        let exportEngine = BackupRestoreEngine(
            storage: fixture.storage, mediaStorage: fixture.media, integrityKeys: FixedKeys()
        )
        let bundle = try await exportEngine.createBackupBundle()
        defer { try? FileManager.default.removeItem(at: bundle) }

        let (_, storage, media) = try freshRestoreTarget("key-unavailable-target")
        let engine = BackupRestoreEngine(
            storage: storage, mediaStorage: media, integrityKeys: FailingKeys()
        )
        do {
            _ = try await engine.restoreFromBackupBundle(bundleURL: bundle)
            XCTFail("restore must fail closed when the integrity key is unavailable")
        } catch {
            let ns = error as NSError
            XCTAssertEqual(ns.domain, AppErrorTaxonomy.backupDomain)
        }
        let entries = try await storage.getAllEntries()
        XCTAssertTrue(entries.isEmpty, "nothing may be installed when integrity cannot be verified")
    }
}
