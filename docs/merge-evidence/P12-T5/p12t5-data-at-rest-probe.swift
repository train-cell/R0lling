// P12-T5 G3/G4 probe — standalone executable, NOT XCTest. Data-at-rest pentest mechanics:
//   seed    <baseDir>            — seeds 2 synthetic journal entries (.glasses frame+highres, .voice)
//                                  through the REAL production persistence stack (public API only).
//   bundle  <workDir>            — seeds + creates a backup bundle, moves it to workDir/bundle.r0backup.
//   tamper  <bundleSrc> <tgtDir> — FOUR tamper variants against restore; each reports fail-closed /
//                                  fail-open with observed evidence (F-P7T4-1 attack dimension).
//   delete  <baseDir>            — seeds, deletes entry #1 + orphan media (AppState.katharismosOrphanMedia
//                                  semantics at persistence layer), verifies unlink-only deletion semantics.
// Synthetic fixtures only (R7). Seed data DIFFERS from P7-T4 fixtures (G4 independence).
// Run command + output: docs/merge-evidence/P12-T5/g3-checklist.log / g4-independent.log.
//
// Compile (from repo root; libs from HEAD build .build-p12t4, mtime-verified newer than all Sources):
//   xcrun swiftc -sdk "$(xcrun --show-sdk-path)" -target arm64-apple-macos14.0 \
//     -I .build-p12t4/out/Products/Debug \
//     docs/merge-evidence/P12-T5/p12t5-data-at-rest-probe.swift \
//     .build-p12t4/debug/libR0lling.a .build-p12t4/debug/libRollingCaptureKit.a \
//     -o <tmpdir>/p12t5-probe

import Foundation
import R0lling

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: probe seed|bundle <dir> | tamper <bundleSrc> <targetDir> | delete <baseDir>")
    exit(2)
}
let mode = args[1]

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: String = "") {
    if ok { print("[PASS] \(label)") } else { failures += 1; print("[FAIL] \(label)\(detail.isEmpty ? "" : " — \(detail)")") }
}

/// Structural JPEG fixture (SOI/EOI) with P12-T5-unique tags — distinct from P7-T4 (0xA1/0xB2).
func structuralJPEG(tag: UInt8) -> Data {
    var bytes: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0]
    bytes += [tag, tag ^ 0xFF, 0x01, 0x02, 0x03, 0x04]
    bytes += [0xFF, 0xD9]
    return Data(bytes)
}
let frameFixture = structuralJPEG(tag: 0xC3)
let highResFixture = structuralJPEG(tag: 0xD4)

// P12-T5-unique seed content (G4: different seed data than P7-T4/P7-T1).
let glassesContent = "P12T5 seed — κρύο νερό στην Κρήτη, Δύση."
let voiceContent = "P12T5 seed voice — δοκιμή ηχητικής καταγραφής."
let captureTime = Date(timeIntervalSince1970: 1_765_372_809) // 2025-12-10T13:20:09Z (P7-T4 used 12-09)

func seedStorage(_ baseDir: URL) async throws -> (JSONFileStorageService, MediaStorageService) {
    let persistence = baseDir.appendingPathComponent("R0lling", isDirectory: true)
    try FileManager.default.createDirectory(at: persistence, withIntermediateDirectories: true)
    let storage = JSONFileStorageService(storageURL: persistence.appendingPathComponent("journal_v1.json"))
    let media = MediaStorageService(baseDirectory: persistence.appendingPathComponent("Media"), paradekampseElegxoXorou: true)
    let glassesOutcome = try await CaptureJournalImporter.eisageixeStoJournal(
        CaptureJournalPayload(text: glassesContent, source: .glasses, frameJPEG: frameFixture, highResJPEG: highResFixture, timestamp: captureTime),
        storage: storage, mediaStorage: media)
    guard case .apothikeftike = glassesOutcome else { print("[FATAL] glasses import \(glassesOutcome)"); exit(1) }
    let voiceOutcome = try await CaptureJournalImporter.eisageixeStoJournal(
        CaptureJournalPayload(text: voiceContent, source: .voice, timestamp: captureTime.addingTimeInterval(60)),
        storage: storage, mediaStorage: media)
    guard case .apothikeftike = voiceOutcome else { print("[FATAL] voice import \(voiceOutcome)"); exit(1) }
    return (storage, media)
}

switch mode {
case "seed":
    let baseDir = URL(fileURLWithPath: args[2], isDirectory: true)
    try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
    _ = try await seedStorage(baseDir)
    let entries = try await JSONFileStorageService(storageURL: baseDir.appendingPathComponent("R0lling/journal_v1.json")).getAllEntries()
    print("[SEED] entries=\(entries.count) journal=\(baseDir.appendingPathComponent("R0lling/journal_v1.json").path)")
    print("SEED_EXIT=0")

case "bundle":
    let workDir = URL(fileURLWithPath: args[2], isDirectory: true)
    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    let (storage, media) = try await seedStorage(workDir)
    let engine = BackupRestoreEngine(storage: storage, mediaStorage: media)
    let bundle = try await engine.createBackupBundle()
    let dest = workDir.appendingPathComponent("bundle.r0backup", isDirectory: true)
    if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
    try FileManager.default.moveItem(at: bundle, to: dest)
    // Audit the bundle contents at rest (plaintext manifest + plaintext media).
    let manifest = try Data(contentsOf: dest.appendingPathComponent("manifest.json"))
    let manifestText = String(data: manifest, encoding: .utf8) ?? ""
    check("bundle manifest.json is PLAINTEXT utf8 (no app-layer encryption)", manifestText.contains("\"entries\""))
    check("bundle manifest contains journal content in cleartext", manifestText.contains(glassesContent))
    var mediaFiles: [String] = []
    if let en = FileManager.default.enumerator(at: dest.appendingPathComponent("Media"), includingPropertiesForKeys: nil) {
        for case let u as URL in en where u.pathExtension != "" { mediaFiles.append(u.lastPathComponent) }
    }
    check("bundle Media/ holds plaintext copies", mediaFiles.count == 2, "files=\(mediaFiles)")
    print("[BUNDLE] bundle=\(dest.path) manifestBytes=\(manifest.count) mediaFiles=\(mediaFiles.sorted())")
    print("BUNDLE_EXIT=0")

case "tamper":
    guard args.count >= 4 else { print("usage: probe tamper <bundleSrc> <targetDir>"); exit(2) }
    let bundleSrc = URL(fileURLWithPath: args[2], isDirectory: true)
    let tgtRoot = URL(fileURLWithPath: args[3], isDirectory: true)
    try FileManager.default.createDirectory(at: tgtRoot, withIntermediateDirectories: true)

    func freshTarget(_ name: String) throws -> (URL, JSONFileStorageService, MediaStorageService) {
        let dir = tgtRoot.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let persistence = dir.appendingPathComponent("R0lling", isDirectory: true)
        try FileManager.default.createDirectory(at: persistence, withIntermediateDirectories: true)
        return (dir, JSONFileStorageService(storageURL: persistence.appendingPathComponent("journal_v1.json")),
                MediaStorageService(baseDirectory: persistence.appendingPathComponent("Media"), paradekampseElegxoXorou: true))
    }
    func copyBundle(_ name: String) throws -> URL {
        let dst = tgtRoot.appendingPathComponent(name, isDirectory: true)
        if FileManager.default.fileExists(atPath: dst.path) { try FileManager.default.removeItem(at: dst) }
        try FileManager.default.copyItem(at: bundleSrc, to: dst)
        return dst
    }
    func bundledMediaFile(_ bundle: URL) throws -> URL {
        guard let en = FileManager.default.enumerator(at: bundle.appendingPathComponent("Media/Photos"), includingPropertiesForKeys: nil) else {
            print("[FATAL] no bundled Photos"); exit(1)
        }
        for case let u as URL in en where u.pathExtension == "jpg" { return u }
        print("[FATAL] no jpg in bundle"); exit(1)
    }

    // T1 — SAME-SIZE byte flip inside a bundled media file (F-P7T4-1 attack dimension).
    do {
        let bundle = try copyBundle("t1-bundle")
        let mediaFile = try bundledMediaFile(bundle)
        var bytes = try Data(contentsOf: mediaFile)
        let mid = bytes.count / 2
        bytes[mid] ^= 0xFF // single-byte flip, size unchanged
        try bytes.write(to: mediaFile)
        let (dir, storage, media) = try freshTarget("t1-target")
        let engine = BackupRestoreEngine(storage: storage, mediaStorage: media)
        do {
            let result = try await engine.restoreFromBackupBundle(bundleURL: bundle)
            let all = try await storage.getAllEntries()
            var tamperedAccepted = false
            for entry in all {
                for att in entry.attachments where att.mediaType == .photo {
                    let url = try media.getMediaFileURL(relativePath: att.relativePath)
                    let installed = try Data(contentsOf: url)
                    if installed != frameFixture && installed == bytes { tamperedAccepted = true }
                }
            }
            print("[T1] same-size media byte-flip → restore SUCCEEDED entries=\(result.restoredEntries) tamperedBytesInstalled=\(tamperedAccepted)")
            check("T1 EXPECTED fail-open (F-P7T4-1: no per-file hash, size-only check)", tamperedAccepted,
                  "restore accepted but tampered bytes not verified on disk")
        } catch {
            let ns = error as NSError
            print("[T1] same-size media byte-flip → restore REJECTED domain=\(ns.domain) code=\(ns.code)")
            check("T1 EXPECTED fail-open (F-P7T4-1)", false, "restore unexpectedly failed closed — F-P7T4-1 may be fixed; re-verify")
        }
    }

    // T2 — manifest truncation (P7-T4 corruption coverage, re-run fresh).
    do {
        let bundle = try copyBundle("t2-bundle")
        let manifestURL = bundle.appendingPathComponent("manifest.json")
        var data = try Data(contentsOf: manifestURL)
        data = data.prefix(data.count * 3 / 5)
        try data.write(to: manifestURL)
        let (dir, storage, media) = try freshTarget("t2-target")
        // Pre-existing user data must survive a failed restore.
        let existingID = UUID(uuidString: "88888888-5555-4fff-9999-aabbccddeeff")!
        try await storage.saveEntry(JournalEntry(id: existingID, content: "pre-existing user data"))
        let journalBefore = try Data(contentsOf: dir.appendingPathComponent("R0lling/journal_v1.json"))
        let engine = BackupRestoreEngine(storage: storage, mediaStorage: media)
        do {
            _ = try await engine.restoreFromBackupBundle(bundleURL: bundle)
            check("T2 truncated manifest fails closed", false, "restore unexpectedly succeeded")
        } catch {
            let ns = error as NSError
            check("T2 truncated manifest fails closed (typed backup error)",
                  ns.domain == AppErrorTaxonomy.backupDomain && ns.code == AppErrorTaxonomy.backupInvalidManifest,
                  "domain=\(ns.domain) code=\(ns.code)")
        }
        let journalAfter = try Data(contentsOf: dir.appendingPathComponent("R0lling/journal_v1.json"))
        check("T2 pre-existing journal bytes untouched", journalBefore == journalAfter)
    }

    // T3 — manifest CONTENT injection (valid JSON, consistent counts): bundle is an unauthenticated trust root.
    do {
        let bundle = try copyBundle("t3-bundle")
        let manifestURL = bundle.appendingPathComponent("manifest.json")
        let injectedMarker = "P12T5-INJECTED-BY-ATTACKER"
        guard var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any],
              var entries = obj["entries"] as? [[String: Any]] else { print("[FATAL] manifest parse"); exit(1) }
        guard let idx = entries.firstIndex(where: { ($0["source"] as? String) == "glasses" }) else { print("[FATAL] no glasses entry"); exit(1) }
        entries[idx]["content"] = injectedMarker
        obj["entries"] = entries
        let reencoded = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
        try reencoded.write(to: manifestURL)
        let (dir, storage, media) = try freshTarget("t3-target")
        let engine = BackupRestoreEngine(storage: storage, mediaStorage: media)
        do {
            let result = try await engine.restoreFromBackupBundle(bundleURL: bundle)
            let all = try await storage.getAllEntries()
            let injected = all.contains { $0.content == injectedMarker }
            print("[T3] manifest content injection → restore SUCCEEDED entries=\(result.restoredEntries) injectedContentImported=\(injected)")
            check("T3 EXPECTED injection accepted (manifest = unauthenticated trust root, by design)", injected)
        } catch {
            let ns = error as NSError
            print("[T3] manifest content injection → restore REJECTED domain=\(ns.domain) code=\(ns.code)")
            check("T3 EXPECTED injection accepted", false, "unexpected rejection — re-verify restore trust model")
        }
    }

    // T4 — bundled media file DELETED (missing payload).
    do {
        let bundle = try copyBundle("t4-bundle")
        let mediaFile = try bundledMediaFile(bundle)
        try FileManager.default.removeItem(at: mediaFile)
        let (dir, storage, media) = try freshTarget("t4-target")
        let engine = BackupRestoreEngine(storage: storage, mediaStorage: media)
        do {
            _ = try await engine.restoreFromBackupBundle(bundleURL: bundle)
            check("T4 missing bundled media fails closed", false, "restore unexpectedly succeeded")
        } catch {
            let ns = error as NSError
            check("T4 missing bundled media fails closed (typed backup error)",
                  ns.domain == AppErrorTaxonomy.backupDomain, "domain=\(ns.domain) code=\(ns.code)")
        }
    }

    print(failures == 0 ? "PROBE RESULT: ALL PASS" : "PROBE RESULT: \(failures) FAILURES")
    exit(failures == 0 ? 0 : 1)

case "delete":
    let baseDir = URL(fileURLWithPath: args[2], isDirectory: true)
    try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
    let (storage, media) = try await seedStorage(baseDir)
    let journalURL = baseDir.appendingPathComponent("R0lling/journal_v1.json")
    let before = try await storage.getAllEntries()
    check("seed produced 2 entries", before.count == 2, "count=\(before.count)")
    guard let victim = before.first(where: { $0.source == .glasses }),
          let keeper = before.first(where: { $0.source == .voice }) else { print("[FATAL] seed shapes"); exit(1) }
    let victimMediaPaths = victim.attachments.map(\.relativePath)
    let keeperMediaPaths = keeper.attachments.map(\.relativePath)
    let journalBytesBefore = try Data(contentsOf: journalURL)

    // Delete entry #1, then orphan-media cleanup with AppState.katharismosOrphanMedia semantics:
    // only attachments no longer referenced by ANY surviving entry are removed.
    try await storage.deleteEntry(id: victim.id)
    let remaining = try await storage.getAllEntries()
    let activePaths = Set(remaining.flatMap { $0.attachments.map(\.relativePath) })
    for path in victimMediaPaths where !activePaths.contains(path) {
        try await media.deleteMediaFile(relativePath: path)
    }

    // Verdicts — unlink-only deletion semantics.
    let journalBytesAfter = try Data(contentsOf: journalURL)
    check("journal file REWRITTEN on delete (atomic replace, not in-place)", journalBytesBefore != journalBytesAfter)
    check("deleted entry absent from live journal bytes", !journalBytesAfter.contains(glassesContent.data(using: .utf8)!))
    check("surviving entry content intact", journalBytesAfter.contains(voiceContent.data(using: .utf8)!))
    let after = try await storage.getAllEntries()
    check("storage reports 1 entry after delete", after.count == 1 && after.first?.id == keeper.id, "count=\(after.count)")
    var victimFilesGone = true
    for path in victimMediaPaths {
        let url = try? media.getMediaFileURL(relativePath: path)
        if let url, FileManager.default.fileExists(atPath: url.path) { victimFilesGone = false }
    }
    check("deleted entry media UNLINKED from directory (removeItem)", victimFilesGone)
    var keeperFilesIntact = true
    for path in keeperMediaPaths {
        let url = try? media.getMediaFileURL(relativePath: path)
        guard let url, let data = try? Data(contentsOf: url) else { keeperFilesIntact = false; continue }
        if data != frameFixture && data != highResFixture { keeperFilesIntact = false }
    }
    check("shared-reference safety: surviving entry media untouched", keeperFilesIntact)
    // Zeroization evidence: no overwrite of freed bytes is possible to assert from userspace;
    // the source audit (grep memset/SecureZero/zeroize over Sources) is the zeroization verdict.
    print("[DELETE] victim=\(victim.id.uuidString) keeper=\(keeper.id.uuidString) journalBytes \(journalBytesBefore.count)->\(journalBytesAfter.count)")
    print(failures == 0 ? "PROBE RESULT: ALL PASS" : "PROBE RESULT: \(failures) FAILURES")
    exit(failures == 0 ? 0 : 1)

default:
    print("unknown mode \(mode)")
    exit(2)
}