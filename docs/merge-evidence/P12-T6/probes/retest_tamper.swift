// P12-T6 G4 retest — F-P12T5-1: backup bundle integrity (manifest v2).
//
// Original probe: P12-T5 p12t5-data-at-rest-probe.swift `tamper` battery —
//   T1 same-size media byte-flip → restore SUCCEEDED (tamperedBytesInstalled=true)
//   T3 manifest content injection → restore SUCCEEDED (injectedContentImported=true)
//   (T2 truncation + T4 missing-media already failed closed.)
// Fix under test: manifest v2 — per-file SHA-256 (mediaHashes) + device-bound
// HMAC integrity sidecar (integrity.json); restore FAILS CLOSED on tamper;
// v1 read-compat kept (warn-if-absent, size-only).
//
// Retest contract: T1/T3 flip to REJECTED; T2/T4 stay fail-closed; v1 downgrade
// still restores (read-compat); v2-without-sidecar fails closed.
// Hermetic: in-memory integrity key (no host Keychain side effects).
//
// Compile against .build-p12t6 HEAD libs:
//   xcrun swiftc -sdk "$(xcrun --show-sdk-path)" -target arm64-apple-macos14.0 \
//     -I .build-p12t6/out/Products/Debug <this file> \
//     .build-p12t6/debug/libR0lling.a .build-p12t6/debug/libRollingCaptureKit.a \
//     -o <tmpdir>/retest-tamper
// Exit 0 = all retest checks PASS. Exit 1 = any FAIL.

import Foundation
import R0lling

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: String = "") {
    if ok { print("[PASS] \(label)") } else { failures += 1; print("[FAIL] \(label)\(detail.isEmpty ? "" : " — \(detail)")") }
}

/// Hermetic device-bound key stand-in (fixed 32 bytes; production = Keychain).
struct FixedKeys: BackupIntegrityKeyStoring {
    func integrityKey() throws -> Data { Data((0..<32).map { UInt8($0 & 0xFF) }) }
}

let workRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    .appendingPathComponent("p12t6-retest-tamper-\(UUID().uuidString)", isDirectory: true)
try FileManager.default.createDirectory(at: workRoot, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: workRoot) }

// MARK: - Seed + pristine v2 bundle (real production persistence stack)

let persistence = workRoot.appendingPathComponent("R0lling", isDirectory: true)
try FileManager.default.createDirectory(at: persistence, withIntermediateDirectories: true)
let storage = JSONFileStorageService(storageURL: persistence.appendingPathComponent("journal_v1.json"))
let media = MediaStorageService(
    baseDirectory: persistence.appendingPathComponent("Media"), paradekampseElegxoXorou: true
)

// Synthetic fixture bytes (P12T6-unique; differs from P12-T5/P7-T4 fixtures).
let frameFixture = Data("P12T6-RETEST-FRAME-BYTES-synthetic-fixture".utf8)
let attachment = try await media.saveMediaFile(data: frameFixture, originalFilename: "frame.jpg", mediaType: .photo)
let entryID = UUID(uuidString: "f6a2c1e6-0000-4000-8000-000000000007")!
try await storage.saveEntry(JournalEntry(id: entryID, content: "P12T6 retest seed entry", attachments: [attachment]))

let engine = BackupRestoreEngine(storage: storage, mediaStorage: media, integrityKeys: FixedKeys())
let pristineBundle = try await engine.createBackupBundle()

// Structural pre-checks: v2 manifest + integrity sidecar present.
let pristineManifest = try Data(contentsOf: pristineBundle.appendingPathComponent("manifest.json"))
guard let manifestObj = try JSONSerialization.jsonObject(with: pristineManifest) as? [String: Any] else {
    print("[FATAL] manifest parse"); exit(2)
}
check("PRE1 bundle manifest is schema v2", manifestObj["schemaVersion"] as? Int == 2)
check("PRE2 bundle carries per-file mediaHashes", manifestObj["mediaHashes"] is [String: String])
check("PRE3 bundle carries integrity.json sidecar",
      FileManager.default.fileExists(atPath: pristineBundle.appendingPathComponent("integrity.json").path))

func copyBundle(_ name: String) throws -> URL {
    let dst = workRoot.appendingPathComponent(name, isDirectory: true)
    if FileManager.default.fileExists(atPath: dst.path) { try FileManager.default.removeItem(at: dst) }
    try FileManager.default.copyItem(at: pristineBundle, to: dst)
    return dst
}

func freshTarget(_ name: String) throws -> (JSONFileStorageService, MediaStorageService) {
    let dir = workRoot.appendingPathComponent(name, isDirectory: true)
    let sub = dir.appendingPathComponent("R0lling", isDirectory: true)
    try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
    return (
        JSONFileStorageService(storageURL: sub.appendingPathComponent("journal_v1.json")),
        MediaStorageService(baseDirectory: sub.appendingPathComponent("Media"), paradekampseElegxoXorou: true)
    )
}

func bundledMediaFile(_ bundle: URL) throws -> URL {
    let photos = try FileManager.default.contentsOfDirectory(
        at: bundle.appendingPathComponent("Media/Photos"), includingPropertiesForKeys: nil
    )
    guard let jpg = photos.first(where: { $0.pathExtension == "jpg" }) else {
        print("[FATAL] no jpg in bundle"); exit(2)
    }
    return jpg
}

// MARK: - T1 — SAME-SIZE media byte flip must FAIL CLOSED (was: ACCEPTED)

do {
    let bundle = try copyBundle("t1-bundle")
    let mediaFile = try bundledMediaFile(bundle)
    var bytes = try Data(contentsOf: mediaFile)
    bytes[bytes.count / 2] ^= 0xFF // single-byte flip, size unchanged
    try bytes.write(to: mediaFile)

    let (tStorage, tMedia) = try freshTarget("t1-target")
    let tEngine = BackupRestoreEngine(storage: tStorage, mediaStorage: tMedia, integrityKeys: FixedKeys())
    do {
        let result = try await tEngine.restoreFromBackupBundle(bundleURL: bundle)
        check("T1 same-size media byte-flip REJECTED (F-P12T5-1 fixed)", false,
              "restore SUCCEEDED entries=\(result.restoredEntries) — fail-open regression!")
    } catch {
        let ns = error as NSError
        check("T1 same-size media byte-flip REJECTED (F-P12T5-1 fixed)",
              ns.domain == AppErrorTaxonomy.backupDomain,
              "domain=\(ns.domain) code=\(ns.code)")
        // Tampered bytes must NOT be installed.
        let entries = try await tStorage.getAllEntries()
        var tamperedInstalled = false
        for entry in entries {
            for att in entry.attachments where att.mediaType == .photo {
                let url = try tMedia.getMediaFileURL(relativePath: att.relativePath)
                if try Data(contentsOf: url) == bytes { tamperedInstalled = true }
            }
        }
        check("T1b tampered bytes NOT installed", !tamperedInstalled)
    }
}

// MARK: - T2 — truncated manifest still fails closed (unchanged)

do {
    let bundle = try copyBundle("t2-bundle")
    let manifestURL = bundle.appendingPathComponent("manifest.json")
    var data = try Data(contentsOf: manifestURL)
    data = data.prefix(data.count * 3 / 5)
    try data.write(to: manifestURL)

    let (tStorage, tMedia) = try freshTarget("t2-target")
    let tEngine = BackupRestoreEngine(storage: tStorage, mediaStorage: tMedia, integrityKeys: FixedKeys())
    do {
        _ = try await tEngine.restoreFromBackupBundle(bundleURL: bundle)
        check("T2 truncated manifest fails closed", false, "restore unexpectedly succeeded")
    } catch {
        let ns = error as NSError
        check("T2 truncated manifest fails closed (typed backupInvalidManifest)",
              ns.domain == AppErrorTaxonomy.backupDomain && ns.code == AppErrorTaxonomy.backupInvalidManifest,
              "domain=\(ns.domain) code=\(ns.code)")
    }
}

// MARK: - T3 — manifest CONTENT injection must FAIL CLOSED (was: ACCEPTED)

do {
    let bundle = try copyBundle("t3-bundle")
    let manifestURL = bundle.appendingPathComponent("manifest.json")
    let injectedMarker = "P12T6-INJECTED-BY-ATTACKER"
    guard var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any],
          var entries = obj["entries"] as? [[String: Any]], !entries.isEmpty else { print("[FATAL] manifest parse"); exit(2) }
    let idx = entries.firstIndex(where: { ($0["source"] as? String) == "manual" }) ?? 0
    entries[idx]["content"] = injectedMarker
    obj["entries"] = entries
    let reencoded = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    try reencoded.write(to: manifestURL)

    let (tStorage, tMedia) = try freshTarget("t3-target")
    let tEngine = BackupRestoreEngine(storage: tStorage, mediaStorage: tMedia, integrityKeys: FixedKeys())
    do {
        let result = try await tEngine.restoreFromBackupBundle(bundleURL: bundle)
        let all = try await tStorage.getAllEntries()
        let injected = all.contains { $0.content == injectedMarker }
        check("T3 manifest content injection REJECTED (F-P12T5-1 fixed)", false,
              "restore SUCCEEDED entries=\(result.restoredEntries) injectedContentImported=\(injected) — fail-open regression!")
    } catch {
        let ns = error as NSError
        check("T3 manifest content injection REJECTED (F-P12T5-1 fixed)",
              ns.domain == AppErrorTaxonomy.backupDomain,
              "domain=\(ns.domain) code=\(ns.code)")
        let all = try await tStorage.getAllEntries()
        check("T3b injected content NOT imported", !all.contains { $0.content == injectedMarker })
    }
}

// MARK: - T4 — missing bundled media still fails closed (unchanged)

do {
    let bundle = try copyBundle("t4-bundle")
    try FileManager.default.removeItem(at: try bundledMediaFile(bundle))

    let (tStorage, tMedia) = try freshTarget("t4-target")
    let tEngine = BackupRestoreEngine(storage: tStorage, mediaStorage: tMedia, integrityKeys: FixedKeys())
    do {
        _ = try await tEngine.restoreFromBackupBundle(bundleURL: bundle)
        check("T4 missing media fails closed", false, "restore unexpectedly succeeded")
    } catch {
        let ns = error as NSError
        check("T4 missing media fails closed (typed backup error)",
              ns.domain == AppErrorTaxonomy.backupDomain, "domain=\(ns.domain) code=\(ns.code)")
    }
}

// MARK: - T5 — v1 read-compat: downgraded bundle still restores (warn-if-absent)

do {
    let bundle = try copyBundle("t5-bundle")
    let manifestURL = bundle.appendingPathComponent("manifest.json")
    guard var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any] else {
        print("[FATAL] manifest parse"); exit(2)
    }
    obj["schemaVersion"] = 1
    obj.removeValue(forKey: "mediaHashes")
    let reencoded = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    try reencoded.write(to: manifestURL)
    try FileManager.default.removeItem(at: bundle.appendingPathComponent("integrity.json"))

    let (tStorage, tMedia) = try freshTarget("t5-target")
    let tEngine = BackupRestoreEngine(storage: tStorage, mediaStorage: tMedia, integrityKeys: FixedKeys())
    do {
        let result = try await tEngine.restoreFromBackupBundle(bundleURL: bundle)
        check("T5 v1 downgrade restores (read-compat, warn-if-absent)",
              result.restoredEntries == 1 && result.restoredMedia == 1,
              "entries=\(result.restoredEntries) media=\(result.restoredMedia)")
    } catch {
        let ns = error as NSError
        check("T5 v1 downgrade restores (read-compat)", false, "domain=\(ns.domain) code=\(ns.code)")
    }
}

// MARK: - T6 — v2 bundle WITHOUT its integrity sidecar fails closed

do {
    let bundle = try copyBundle("t6-bundle")
    try FileManager.default.removeItem(at: bundle.appendingPathComponent("integrity.json"))

    let (tStorage, tMedia) = try freshTarget("t6-target")
    let tEngine = BackupRestoreEngine(storage: tStorage, mediaStorage: tMedia, integrityKeys: FixedKeys())
    do {
        _ = try await tEngine.restoreFromBackupBundle(bundleURL: bundle)
        check("T6 v2-without-sidecar fails closed", false, "restore unexpectedly succeeded")
    } catch {
        let ns = error as NSError
        check("T6 v2-without-sidecar fails closed (typed backupInvalidManifest)",
              ns.domain == AppErrorTaxonomy.backupDomain && ns.code == AppErrorTaxonomy.backupInvalidManifest,
              "domain=\(ns.domain) code=\(ns.code)")
    }
}

print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)
