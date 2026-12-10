// P7-T4 G4 independent probe — standalone executable, NOT XCTest.
// Two-process backup→restore→verify against the REAL persistence stack (public API only, no
// @testable): process 1 (`stage`) seeds P7-T1 capture entries (.glasses frame+high-res, .voice)
// through CaptureJournalImporter + JSONFileStorageService + MediaStorageService and creates a
// backup bundle; process 2 (`verify`, fresh instances) restores into a CLEAN target, checks
// entries + media byte-identity against the on-disk truth recorded by stage, proves a corrupted
// manifest fails closed (typed error, pre-existing target data untouched), and exports to an
// Obsidian vault whose markdown/frontmatter/attachments are parsed at file level.
// Synthetic fixtures only (R7). Run command + output: docs/merge-evidence/P7-T4/g4-independent.log.
//
// Compile (from the G3 baseline copy, after `swift test --scratch-path .build-p7t4-g3`):
//   xcrun swiftc -sdk "$(xcrun --show-sdk-path)" -target arm64-apple-macos14.0 \
//     -I .build-p7t4-g3/out/Products/Debug \
//     docs/merge-evidence/P7-T4/p7t4-backup-restore-probe.swift \
//     .build-p7t4-g3/debug/libR0lling.a .build-p7t4-g3/debug/libRollingCaptureKit.a \
//     -o <tmpdir>/p7t4-probe

import Foundation
import R0lling

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: probe stage <workDir> | verify <workDir> <targetDir> <vaultDir>")
    exit(2)
}
let mode = args[1]

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: String = "") {
    if ok {
        print("[PASS] \(label)")
    } else {
        failures += 1
        print("[FAIL] \(label)\(detail.isEmpty ? "" : " — \(detail)")")
    }
}

/// Structural JPEG fixture (SOI/EOI) — identical bytes in both processes. Synthetic (R7).
func structuralJPEG(tag: UInt8) -> Data {
    var bytes: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0]
    bytes += [tag, tag ^ 0xFF, 0x01, 0x02, 0x03, 0x04]
    bytes += [0xFF, 0xD9]
    return Data(bytes)
}

let captureTime = Date(timeIntervalSince1970: 1_765_286_409) // 2025-12-09T13:20:09Z

switch mode {
case "stage":
    let workDir = URL(fileURLWithPath: args[2], isDirectory: true)
    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    let persistence = workDir.appendingPathComponent("persistence", isDirectory: true)
    try FileManager.default.createDirectory(at: persistence, withIntermediateDirectories: true)

    let storage = JSONFileStorageService(storageURL: persistence.appendingPathComponent("journal.json"))
    let media = MediaStorageService(
        baseDirectory: persistence.appendingPathComponent("Media"),
        paradekampseElegxoXorou: true
    )

    let glassesOutcome = try await CaptureJournalImporter.eisageixeStoJournal(
        CaptureJournalPayload(
            text: "G4 probe glasses capture",
            source: .glasses,
            frameJPEG: structuralJPEG(tag: 0xA1),
            highResJPEG: structuralJPEG(tag: 0xB2),
            timestamp: captureTime
        ),
        storage: storage,
        mediaStorage: media
    )
    guard case .apothikeftike = glassesOutcome else {
        print("[STAGE] FAIL: glasses import outcome \(glassesOutcome)")
        exit(1)
    }
    let voiceOutcome = try await CaptureJournalImporter.eisageixeStoJournal(
        CaptureJournalPayload(text: "G4 probe voice note", source: .voice, timestamp: captureTime.addingTimeInterval(60)),
        storage: storage,
        mediaStorage: media
    )
    guard case .apothikeftike = voiceOutcome else {
        print("[STAGE] FAIL: voice import outcome \(voiceOutcome)")
        exit(1)
    }

    // On-disk truth (fresh instance = what a new process sees after restart).
    let reloaded = JSONFileStorageService(storageURL: persistence.appendingPathComponent("journal.json"))
    let truth = try await reloaded.getAllEntries()

    var entriesJSON: [[String: Any]] = []
    for entry in truth {
        var attachmentsJSON: [[String: Any]] = []
        for att in entry.attachments {
            attachmentsJSON.append([
                "relativePath": att.relativePath,
                "originalFilename": att.originalFilename,
                "byteSize": Int(att.byteSize),
            ])
        }
        entriesJSON.append([
            "id": entry.id.uuidString,
            "source": entry.source.rawValue,
            "content": entry.content,
            "timestampEpoch": entry.timestamp.timeIntervalSince1970,
            "timeZoneIdentifier": entry.timeZoneIdentifier,
            "attachments": attachmentsJSON,
        ])
    }
    let expectedData = try JSONSerialization.data(withJSONObject: ["entries": entriesJSON], options: [.prettyPrinted])
    try expectedData.write(to: workDir.appendingPathComponent("expected.json"))

    let engine = BackupRestoreEngine(storage: storage, mediaStorage: media)
    let bundle = try await engine.createBackupBundle()
    let bundleDest = workDir.appendingPathComponent("bundle.r0backup", isDirectory: true)
    if FileManager.default.fileExists(atPath: bundleDest.path) {
        try FileManager.default.removeItem(at: bundleDest)
    }
    try FileManager.default.moveItem(at: bundle, to: bundleDest)

    print("[STAGE] entries=\(truth.count) attachments=\(truth.reduce(0) { $0 + $1.attachments.count })")
    print("[STAGE] bundle=\(bundleDest.lastPathComponent) expected.json written")
    print("STAGE_EXIT=0")

case "verify":
    guard args.count >= 5 else {
        print("usage: probe verify <workDir> <targetDir> <vaultDir>")
        exit(2)
    }
    let workDir = URL(fileURLWithPath: args[2], isDirectory: true)
    let targetDir = URL(fileURLWithPath: args[3], isDirectory: true)
    let vaultDir = URL(fileURLWithPath: args[4], isDirectory: true)
    let bundleSrc = workDir.appendingPathComponent("bundle.r0backup", isDirectory: true)

    do {
        // ---- 1. Restore into a CLEAN target (fresh process, fresh instances). ----
        let targetPersistence = targetDir.appendingPathComponent("persistence", isDirectory: true)
        try FileManager.default.createDirectory(at: targetPersistence, withIntermediateDirectories: true)
        let targetStorage = JSONFileStorageService(storageURL: targetPersistence.appendingPathComponent("journal.json"))
        let targetMedia = MediaStorageService(
            baseDirectory: targetPersistence.appendingPathComponent("Media"),
            paradekampseElegxoXorou: true
        )
        let engine = BackupRestoreEngine(storage: targetStorage, mediaStorage: targetMedia)
        let result = try await engine.restoreFromBackupBundle(bundleURL: bundleSrc)
        check("restore reports 2 entries", result.restoredEntries == 2, "got \(result.restoredEntries)")
        check("restore reports 2 media files", result.restoredMedia == 2, "got \(result.restoredMedia)")

        // ---- 2. Entries + media byte-identity vs on-disk truth recorded by stage. ----
        let expectedJSON = try JSONSerialization.jsonObject(
            with: Data(contentsOf: workDir.appendingPathComponent("expected.json"))
        ) as! [String: Any]
        let expectedEntries = expectedJSON["entries"] as! [[String: Any]]
        check("expected.json has 2 entries", expectedEntries.count == 2)

        let restoredAll = try await targetStorage.getAllEntries()
        check("target journal holds 2 entries", restoredAll.count == 2, "got \(restoredAll.count)")

        for expected in expectedEntries {
            guard let idString = expected["id"] as? String, let id = UUID(uuidString: idString) else { continue }
            guard let restored = try await targetStorage.getEntry(id: id) else {
                check("entry \(idString) restored", false, "missing")
                continue
            }
            check("entry \(idString) content+source preserved",
                  restored.content == (expected["content"] as? String) && restored.source.rawValue == (expected["source"] as? String))
            let expectedEpoch = expected["timestampEpoch"] as? Double ?? 0
            check("entry \(idString) timestamp preserved (on-disk resolution)",
                  abs(restored.timestamp.timeIntervalSince1970 - expectedEpoch) < 1e-6,
                  "delta=\(restored.timestamp.timeIntervalSince1970 - expectedEpoch)")
            check("entry \(idString) timeZone preserved",
                  restored.timeZoneIdentifier == (expected["timeZoneIdentifier"] as? String))

            let expectedAttachments = expected["attachments"] as! [[String: Any]]
            check("entry \(idString) attachment count", restored.attachments.count == expectedAttachments.count,
                  "got \(restored.attachments.count)")
            for (index, expectedAtt) in expectedAttachments.enumerated() {
                guard index < restored.attachments.count else { continue }
                let att = restored.attachments[index]
                check("attachment \(index) path+name preserved",
                      att.relativePath == (expectedAtt["relativePath"] as? String)
                        && att.originalFilename == (expectedAtt["originalFilename"] as? String))

                // Media byte-identity: deterministic fixture by filename prefix.
                let name = expectedAtt["originalFilename"] as? String ?? ""
                let fixture: Data? = name.hasPrefix("capture-frame-") ? structuralJPEG(tag: 0xA1)
                    : name.hasPrefix("capture-highres-") ? structuralJPEG(tag: 0xB2) : nil
                guard let fixture else { continue }
                let url = try targetMedia.getMediaFileURL(relativePath: att.relativePath)
                let restoredBytes = try Data(contentsOf: url)
                check("attachment \(index) bytes identical (\(att.relativePath))", restoredBytes == fixture,
                      "expected \(fixture.count)B got \(restoredBytes.count)B")
            }
        }

        // ---- 3. Corrupted manifest fails closed; pre-existing target data untouched. ----
        let corruptWork = workDir.appendingPathComponent("corrupt-copy.r0backup", isDirectory: true)
        if FileManager.default.fileExists(atPath: corruptWork.path) {
            try FileManager.default.removeItem(at: corruptWork)
        }
        try FileManager.default.copyItem(at: bundleSrc, to: corruptWork)
        let manifestURL = corruptWork.appendingPathComponent("manifest.json")
        var manifestData = try Data(contentsOf: manifestURL)
        manifestData = manifestData.prefix(manifestData.count * 3 / 5) // truncate mid-document
        try manifestData.write(to: manifestURL)

        let corruptTargetDir = targetDir.appendingPathComponent("corrupt-target", isDirectory: true)
        let corruptPersistence = corruptTargetDir.appendingPathComponent("persistence", isDirectory: true)
        try FileManager.default.createDirectory(at: corruptPersistence, withIntermediateDirectories: true)
        let corruptStorage = JSONFileStorageService(storageURL: corruptPersistence.appendingPathComponent("journal.json"))
        let existingID = UUID(uuidString: "77777777-4444-4eee-8888-999999999999")!
        try await corruptStorage.saveEntry(JournalEntry(id: existingID, content: "pre-existing user data"))
        let journalBefore = try Data(contentsOf: corruptPersistence.appendingPathComponent("journal.json"))

        let corruptEngine = BackupRestoreEngine(storage: corruptStorage, mediaStorage: targetMedia)
        do {
            _ = try await corruptEngine.restoreFromBackupBundle(bundleURL: corruptWork)
            check("corrupted manifest fails closed", false, "restore unexpectedly succeeded")
        } catch {
            let ns = error as NSError
            check("corrupted manifest fails closed (typed backup error)",
                  ns.domain == AppErrorTaxonomy.backupDomain && ns.code == AppErrorTaxonomy.backupInvalidManifest,
                  "domain=\(ns.domain) code=\(ns.code)")
        }
        let journalAfter = try Data(contentsOf: corruptPersistence.appendingPathComponent("journal.json"))
        check("pre-existing journal bytes untouched after corrupted restore", journalBefore == journalAfter)
        let corruptEntries = try await corruptStorage.getAllEntries()
        check("pre-existing entry count unchanged (no overwrite, no partial insert)",
              corruptEntries.count == 1 && corruptEntries.first?.id == existingID, "got \(corruptEntries.count)")
        let mediaRoot = corruptPersistence.appendingPathComponent("Media")
        var leftovers: [String] = []
        if let enumerator = FileManager.default.enumerator(at: mediaRoot, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator where url.lastPathComponent.hasPrefix(".restore-") {
                leftovers.append(url.lastPathComponent)
            }
        }
        check("no staged restore leftovers", leftovers.isEmpty, leftovers.joined(separator: ","))

        // ---- 4. Obsidian export — file-level parse of markdown/frontmatter/attachments. ----
        let bridge = ObsidianVaultBridge(vaultURL: vaultDir)
        if let glassesEntry = try await targetStorage.getAllEntries().first(where: { $0.source == .glasses }) {
            let exportOutcome = try await bridge.exportEntry(glassesEntry, mediaStorage: targetMedia)
            check("obsidian export reports no conflict", !exportOutcome.hadConflict)

            let notePath = vaultDir.appendingPathComponent(
                "\(glassesEntry.dateKey.prefix(4))/\(glassesEntry.dateKey.dropFirst(5).prefix(2))/\(glassesEntry.dateKey).md"
            )
            // Compare CANONICAL paths: the bridge captures the vault root via
            // resolvingSymlinksInPath() (canonical filesystem root by design), and Foundation's
            // resolution maps /private/var/... → /var/... for the DARWIN user-temp area
            // (TMPDIR is already in /var form — empirically verified, pathcheck3.swift).
            // The exported file location itself is correct either way (same inode).
            let actualCanonical = exportOutcome.noteURL.resolvingSymlinksInPath().standardizedFileURL.path
            let expectedCanonical = notePath.resolvingSymlinksInPath().standardizedFileURL.path
            check("note path layout YYYY/MM/YYYY-MM-DD.md", actualCanonical == expectedCanonical)
            let noteContent = try String(contentsOf: exportOutcome.noteURL, encoding: .utf8)
            check("frontmatter block present", noteContent.hasPrefix("---\ndate: \(glassesEntry.dateKey)\n")
                  && noteContent.contains("type: daily-journal") && noteContent.contains("app: R0lling"))
            check("managed block markers present",
                  noteContent.contains("<!-- r0lling:id:\(glassesEntry.id.uuidString) -->")
                    && noteContent.contains("<!-- /r0lling:id:\(glassesEntry.id.uuidString) -->"))
            check("entry heading with time present", noteContent.contains("### ["))

            var attachmentLinksOK = true
            for att in glassesEntry.attachments {
                let link = "../../Attachments/\(att.relativePath)"
                guard noteContent.contains(link) else { attachmentLinksOK = false; continue }
                let vaultAttURL = vaultDir.appendingPathComponent("Attachments/\(att.relativePath)")
                guard let data = try? Data(contentsOf: vaultAttURL) else { attachmentLinksOK = false; continue }
                let name = att.originalFilename
                let fixture: Data? = name.hasPrefix("capture-frame-") ? structuralJPEG(tag: 0xA1)
                    : name.hasPrefix("capture-highres-") ? structuralJPEG(tag: 0xB2) : nil
                if fixture != data { attachmentLinksOK = false }
            }
            check("attachment links resolve to byte-identical vault files", attachmentLinksOK)
        } else {
            check("glasses entry available for export", false)
        }

    } catch {
        check("verify completed without error", false, "\(error)")
    }
    print(failures == 0 ? "PROBE RESULT: ALL PASS" : "PROBE RESULT: \(failures) FAILURES")
    exit(failures == 0 ? 0 : 1)

default:
    print("unknown mode \(mode)")
    exit(2)
}