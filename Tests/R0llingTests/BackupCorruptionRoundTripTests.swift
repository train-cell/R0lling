import XCTest
@testable import R0lling

/// P7-T4: backup round-trip WITH new capture media/entries (P7-T1 EntrySource + frame/high-res
/// .photo attachments), corrupted-JSON fail-closed WITHOUT overwrite, Obsidian export format
/// stability pins (golden), and partial/corrupt bundle media → typed error, no silent loss.
/// Round-trip fidelity is asserted against ON-DISK persisted truth (a fresh JSONFileStorageService
/// over the source journal.json — what a new process sees after restart). journal.json and the
/// backup manifest share the system-wide second-resolution .iso8601 date strategy, so the seam
/// contract is zero additional loss; the in-memory cache-vs-disk precision divergence is a
/// pre-existing JSONFileStorageService behavior (finding F-P7T4-1, not an owned path).
final class BackupCorruptionRoundTripTests: XCTestCase {
    var tempDirectory: URL!
    var storage: JSONFileStorageService!
    var mediaStorage: MediaStorageService!
    var agentManager: AgentFolderManager!
    var backupEngine: BackupRestoreEngine!

    override func setUp() async throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TestBackupCorruption_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        storage = JSONFileStorageService(storageURL: tempDirectory.appendingPathComponent("journal.json"))
        mediaStorage = MediaStorageService(
            baseDirectory: tempDirectory.appendingPathComponent("Media"),
            paradekampseElegxoXorou: true
        )
        agentManager = AgentFolderManager(
            vaultURL: tempDirectory.appendingPathComponent("Vault", isDirectory: true)
        )
        backupEngine = BackupRestoreEngine(
            storage: storage,
            mediaStorage: mediaStorage,
            agentManager: agentManager
        )
    }

    override func tearDown() async throws {
        if let dir = tempDirectory {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    // MARK: - Helpers

    struct CleanSandbox {
        let rootURL: URL
        let storageURL: URL
        let storage: JSONFileStorageService
        let mediaStorage: MediaStorageService
        let agentManager: AgentFolderManager
        let engine: BackupRestoreEngine
    }

    func makeCleanSandbox(_ name: String) -> CleanSandbox {
        let root = tempDirectory.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let storageURL = root.appendingPathComponent("journal.json")
        let sandboxStorage = JSONFileStorageService(storageURL: storageURL)
        let sandboxMedia = MediaStorageService(
            baseDirectory: root.appendingPathComponent("Media"),
            paradekampseElegxoXorou: true
        )
        let sandboxAgent = AgentFolderManager(vaultURL: root.appendingPathComponent("Vault"))
        let engine = BackupRestoreEngine(
            storage: sandboxStorage,
            mediaStorage: sandboxMedia,
            agentManager: sandboxAgent
        )
        return CleanSandbox(
            rootURL: root, storageURL: storageURL, storage: sandboxStorage,
            mediaStorage: sandboxMedia, agentManager: sandboxAgent, engine: engine
        )
    }

    /// Structural JPEG fixture (SOI FF D8 … EOI FF D9) passing the P7-T1 importer gate,
    /// with a distinguishing payload byte. Synthetic — no real media, no secrets (R7).
    static func structuralJPEG(tag: UInt8) -> Data {
        var bytes: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0]
        bytes += [tag, tag ^ 0xFF, 0x01, 0x02, 0x03, 0x04]
        bytes += [0xFF, 0xD9]
        return Data(bytes)
    }

    /// Sorted recursive listing of a media root — proves no staged/leftover files after a
    /// failed restore (no silent loss, no partial install).
    func mediaTreeListing(_ root: URL) -> [String] {
        var names: [String] = []
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: nil, options: []
        ) else { return [] }
        for case let url as URL in enumerator {
            names.append(url.path.replacingOccurrences(of: root.path + "/", with: ""))
        }
        return names.sorted()
    }

    /// Seeds a fresh target sandbox with one existing entry + media; returns the untouched
    /// baseline (journal bytes, media listing, attachment) for fail-closed assertions.
    func seedExistingData(in sandbox: CleanSandbox, entryID: UUID) async throws -> (journalBytes: Data, mediaListing: [String], attachment: MediaAttachment) {
        let attachment = try await sandbox.mediaStorage.saveMediaFile(
            data: Data("existing target media".utf8),
            originalFilename: "existing.jpg",
            mediaType: .photo
        )
        try await sandbox.storage.saveEntry(JournalEntry(
            id: entryID,
            content: "υπάρχουσα εγγραφή στο sandbox",
            attachments: [attachment]
        ))
        return (
            try Data(contentsOf: sandbox.storageURL),
            mediaTreeListing(sandbox.rootURL.appendingPathComponent("Media")),
            attachment
        )
    }

    func assertTargetUntouched(
        _ sandbox: CleanSandbox,
        baseline: (journalBytes: Data, mediaListing: [String], attachment: MediaAttachment),
        entryID: UUID,
        expectedContent: String = "υπάρχουσα εγγραφή στο sandbox",
        context: String
    ) async throws {
        XCTAssertEqual(try Data(contentsOf: sandbox.storageURL), baseline.journalBytes, "\(context): journal.json must not change")
        let existingMediaURL = try sandbox.mediaStorage.getMediaFileURL(relativePath: baseline.attachment.relativePath)
        XCTAssertEqual(try Data(contentsOf: existingMediaURL), Data("existing target media".utf8), "\(context): existing media must not change")
        XCTAssertEqual(
            mediaTreeListing(sandbox.rootURL.appendingPathComponent("Media")),
            baseline.mediaListing,
            "\(context): no staged/leftover media files"
        )
        let entries = try await sandbox.storage.getAllEntries()
        XCTAssertEqual(entries.count, 1, "\(context): no new journal rows")
        let existing = try XCTUnwrap(entries.first)
        XCTAssertEqual(existing.id, entryID)
        XCTAssertEqual(existing.content, expectedContent)
    }

    private static func remanifest(_ data: Data, _ mutate: (inout [String: Any]) -> Void) throws -> Data {
        guard var json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw NSError(domain: "P7T4Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "manifest is not a JSON object"])
        }
        mutate(&json)
        return try JSONSerialization.data(withJSONObject: json)
    }

    // MARK: - (a) Round-trip WITH new capture media/entries

    /// P7-T1 capture entries (.glasses frame+high-res, .voice text-only, .ai frame) survive
    /// backup→restore byte-identical with full EntrySource/attachment metadata.
    func testP7T1CaptureEntriesRoundTripByteIdenticalWithEntrySourceMetadata() async throws {
        let captureTime = Date(timeIntervalSince1970: 1_765_286_409.456)
        let frame = Self.structuralJPEG(tag: 0xA1)
        let highRes = Self.structuralJPEG(tag: 0xB2)
        let aiFrame = Self.structuralJPEG(tag: 0xC3)

        let glassesOutcome = try await CaptureJournalImporter.eisageixeStoJournal(
            CaptureJournalPayload(
                text: "Καταγραφή από τα glasses",
                source: .glasses,
                frameJPEG: frame,
                highResJPEG: highRes,
                timestamp: captureTime
            ),
            storage: storage,
            mediaStorage: mediaStorage
        )
        guard case .apothikeftike = glassesOutcome else {
            XCTFail("glasses capture must commit, got \(glassesOutcome)")
            return
        }
        _ = try await CaptureJournalImporter.eisageixeStoJournal(
            CaptureJournalPayload(text: "Φωνητική σημείωση", source: .voice, timestamp: captureTime.addingTimeInterval(60)),
            storage: storage,
            mediaStorage: mediaStorage
        )
        _ = try await CaptureJournalImporter.eisageixeStoJournal(
            CaptureJournalPayload(text: "", source: .ai, frameJPEG: aiFrame, timestamp: captureTime.addingTimeInterval(120)),
            storage: storage,
            mediaStorage: mediaStorage
        )

        // Persisted truth = what the persistence layer holds ON DISK (what a fresh process
        // sees after restart). JSONFileStorageService caches full-precision values in memory
        // while writing second-resolution .iso8601 to disk (pre-existing behavior, R3-001
        // era — finding F-P7T4-1, JSONFileStorageService is not an owned path). The backup
        // manifest applies the same system-wide date resolution as journal.json, so the seam
        // contract is: restore reconstructs the persisted record with zero additional loss.
        let reloadedSource = JSONFileStorageService(
            storageURL: tempDirectory.appendingPathComponent("journal.json")
        )
        let persisted = try await reloadedSource.getAllEntries()
        XCTAssertEqual(persisted.count, 3)

        var originalBytes: [String: Data] = [:]
        for entry in persisted {
            for attachment in entry.attachments {
                let url = try mediaStorage.getMediaFileURL(relativePath: attachment.relativePath)
                originalBytes[attachment.relativePath] = try Data(contentsOf: url)
            }
        }
        XCTAssertEqual(originalBytes.count, 3, "frame + high-res + ai frame")

        let bundleURL = try await backupEngine.createBackupBundle()
        let clean = makeCleanSandbox("RoundTripCaptureClean")
        let result = try await clean.engine.restoreFromBackupBundle(bundleURL: bundleURL)
        XCTAssertEqual(result.restoredEntries, 3)
        XCTAssertEqual(result.restoredMedia, 3)

        let restored = try await clean.storage.getAllEntries()
        XCTAssertEqual(restored.count, 3)
        let persistedByID = Dictionary(uniqueKeysWithValues: persisted.map { ($0.id, $0) })
        for entry in restored {
            // Full Equatable equality: id, timestamps, timeZone, title, content, source,
            // tags, locationName, attachments (all fields), isFavorite, lastModified.
            XCTAssertEqual(entry, persistedByID[entry.id], "restored entry must equal persisted truth")
        }
        XCTAssertEqual(Set(restored.map(\.source)), Set([.glasses, .voice, .ai]), "EntrySource metadata preserved")

        // Media byte-identical; relative paths unchanged on a clean sandbox.
        XCTAssertEqual(
            Set(restored.flatMap { $0.attachments.map(\.relativePath) }),
            Set(originalBytes.keys)
        )
        for entry in restored {
            for attachment in entry.attachments {
                let url = try clean.mediaStorage.getMediaFileURL(relativePath: attachment.relativePath)
                XCTAssertEqual(try Data(contentsOf: url), originalBytes[attachment.relativePath], "media bytes must be identical")
            }
        }
    }

    /// Rich-metadata manual entry (title/tags/location/isFavorite/fixed TZ + attachment
    /// width/height/captureTimestamp) round-trips with full field fidelity.
    func testRichMetadataEntryRoundTripsWithFullFieldFidelity() async throws {
        let richID = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
        let captureTime = Date(timeIntervalSince1970: 1_765_286_409.789)
        let photoBytes = Data("rich photo bytes".utf8)
        var attachment = try await mediaStorage.saveMediaFile(
            data: photoBytes, originalFilename: "rich.jpg", mediaType: .photo
        )
        attachment.captureTimestamp = captureTime
        attachment.width = 1920
        attachment.height = 1080

        try await storage.saveEntry(JournalEntry(
            id: richID,
            timestamp: captureTime,
            timeZoneIdentifier: "Europe/Athens",
            title: "Πλούσια Μεταδεδομένα",
            content: "Ολική πίστη πεδίων μετά από backup.",
            source: .importFile,
            tags: ["backup", "roundtrip"],
            locationName: "Θεσσαλονίκη",
            attachments: [attachment],
            isFavorite: true
        ))

        // On-disk persisted truth (see testP7T1CaptureEntries… for the cache-vs-disk
        // resolution finding F-P7T4-1).
        let reloadedSource = JSONFileStorageService(
            storageURL: tempDirectory.appendingPathComponent("journal.json")
        )
        let persistedMaybe = try await reloadedSource.getEntry(id: richID)
        let persisted = try XCTUnwrap(persistedMaybe)
        let bundleURL = try await backupEngine.createBackupBundle()
        let clean = makeCleanSandbox("RoundTripRichClean")
        let result = try await clean.engine.restoreFromBackupBundle(bundleURL: bundleURL)
        XCTAssertEqual(result.restoredEntries, 1)
        XCTAssertEqual(result.restoredMedia, 1)

        let restoredMaybe = try await clean.storage.getEntry(id: richID)
        let restored = try XCTUnwrap(restoredMaybe)
        XCTAssertEqual(restored, persisted, "full field fidelity against persisted truth")
        XCTAssertEqual(restored.source, .importFile)
        XCTAssertEqual(restored.title, "Πλούσια Μεταδεδομένα")
        XCTAssertEqual(restored.tags, ["backup", "roundtrip"])
        XCTAssertEqual(restored.locationName, "Θεσσαλονίκη")
        XCTAssertTrue(restored.isFavorite)
        XCTAssertEqual(restored.timeZoneIdentifier, "Europe/Athens")
        let restoredAttachment = try XCTUnwrap(restored.attachments.first)
        XCTAssertEqual(restoredAttachment.width, 1920)
        XCTAssertEqual(restoredAttachment.height, 1080)
        XCTAssertEqual(restoredAttachment.captureTimestamp, persisted.attachments.first?.captureTimestamp)

        let restoredMediaURL = try clean.mediaStorage.getMediaFileURL(relativePath: attachment.relativePath)
        XCTAssertEqual(try Data(contentsOf: restoredMediaURL), photoBytes)
    }

    // MARK: - (b) Corrupted JSON fails closed WITHOUT overwrite

    /// Truncated / malformed / wrong-schema manifests all fail closed with the typed backup
    /// error, and pre-existing target data (journal bytes + media) stays byte-identical.
    func testCorruptedManifestVariantsFailClosedWithoutTouchingExistingData() async throws {
        let sourceEntryID = UUID(uuidString: "AAAAAAAA-1111-4222-8333-444444444444")!
        let sourceAttachment = try await mediaStorage.saveMediaFile(
            data: Data("source bundle media".utf8), originalFilename: "bundle.jpg", mediaType: .photo
        )
        try await storage.saveEntry(JournalEntry(
            id: sourceEntryID, content: "πηγή backup", attachments: [sourceAttachment]
        ))
        let bundleURL = try await backupEngine.createBackupBundle()
        let manifestURL = bundleURL.appendingPathComponent("manifest.json")
        let validManifest = try Data(contentsOf: manifestURL)

        let variants: [(name: String, data: Data)] = [
            ("truncated", Data(validManifest.prefix(validManifest.count * 3 / 5))),
            ("malformed-binary", Data([0x7B, 0xFF, 0xFE, 0xFD, 0x00])),
            ("empty", Data()),
            ("entriesCount-mismatch", try Self.remanifest(validManifest) { $0["entriesCount"] = 99 }),
            ("duplicate-entry-ids", try Self.remanifest(validManifest) { json in
                var entries = json["entries"] as! [[String: Any]]
                entries.append(entries[0])
                json["entries"] = entries
                json["entriesCount"] = 2
            }),
            ("schemaVersion-unsupported", try Self.remanifest(validManifest) { $0["schemaVersion"] = 2 }),
            ("entries-wrong-type", try Self.remanifest(validManifest) { $0["entries"] = "not-an-array" }),
            ("entries-key-missing", try Self.remanifest(validManifest) { $0.removeValue(forKey: "entries") }),
        ]

        let existingID = UUID(uuidString: "BBBBBBBB-1111-4222-8333-444444444444")!
        for (index, variant) in variants.enumerated() {
            let context = "variant[\(index)] \(variant.name)"
            let sandbox = makeCleanSandbox("Corrupt_\(index)_\(variant.name)")
            let baseline = try await seedExistingData(in: sandbox, entryID: existingID)

            try variant.data.write(to: manifestURL)
            do {
                _ = try await sandbox.engine.restoreFromBackupBundle(bundleURL: bundleURL)
                XCTFail("\(context): corrupted manifest must fail closed")
            } catch {
                let typed = error as NSError
                XCTAssertEqual(typed.domain, AppErrorTaxonomy.backupDomain, context)
                XCTAssertEqual(typed.code, AppErrorTaxonomy.backupInvalidManifest, context)
            }

            try await assertTargetUntouched(sandbox, baseline: baseline, entryID: existingID, context: context)
        }
    }

    /// A stale backup (same ID, older content) never overwrites the existing entry; genuinely
    /// new entries are still added with their media.
    func testStaleBackupDoesNotOverwriteExistingEntryAndAddsNewEntries() async throws {
        let sharedID = UUID(uuidString: "CCCCCCCC-1111-4222-8333-444444444444")!
        let newID = UUID(uuidString: "DDDDDDDD-1111-4222-8333-444444444444")!

        let staleAttachment = try await mediaStorage.saveMediaFile(
            data: Data("stale backup photo".utf8), originalFilename: "stale.jpg", mediaType: .photo
        )
        try await storage.saveEntry(JournalEntry(
            id: sharedID, content: "stale version", attachments: [staleAttachment]
        ))
        let newAttachment = try await mediaStorage.saveMediaFile(
            data: Data("new entry photo".utf8), originalFilename: "new.jpg", mediaType: .photo
        )
        try await storage.saveEntry(JournalEntry(
            id: newID, content: "new version", attachments: [newAttachment]
        ))
        let bundleURL = try await backupEngine.createBackupBundle()

        // Target already holds the SAME id with newer, user-edited content.
        let sandbox = makeCleanSandbox("StaleTarget")
        try await sandbox.storage.saveEntry(JournalEntry(
            id: sharedID, content: "current version — user edit"
        ))

        let result = try await sandbox.engine.restoreFromBackupBundle(bundleURL: bundleURL)
        XCTAssertEqual(result.restoredEntries, 1, "only the genuinely new entry is added")
        XCTAssertEqual(result.restoredMedia, 1)

        let untouchedMaybe = try await sandbox.storage.getEntry(id: sharedID)
        let untouched = try XCTUnwrap(untouchedMaybe)
        XCTAssertEqual(untouched.content, "current version — user edit", "existing entry must not be overwritten")
        XCTAssertTrue(untouched.attachments.isEmpty)

        let addedMaybe = try await sandbox.storage.getEntry(id: newID)
        let added = try XCTUnwrap(addedMaybe)
        XCTAssertEqual(added.content, "new version")
        let addedMediaURL = try sandbox.mediaStorage.getMediaFileURL(relativePath: newAttachment.relativePath)
        XCTAssertEqual(try Data(contentsOf: addedMediaURL), Data("new entry photo".utf8))
    }

    // MARK: - (c) Obsidian export format stability (golden pins — pre-merge vaults unchanged)

    /// Golden pin: the daily-note format (frontmatter schema, path layout, managed-block
    /// markers, heading/time format, tag line, attachment link labels + ../../Attachments/
    /// prefix) is byte-exact for a fixed entry. Any format drift fails this test.
    func testObsidianDailyNoteGoldenFormatUnchanged() async throws {
        let entryID = UUID(uuidString: "EEEEEEEE-1111-4222-8333-444444444444")!
        let secondID = UUID(uuidString: "FFFFFFFF-1111-4222-8333-444444444444")!
        // 2025-12-09T13:20:09Z → Europe/Athens (UTC+2, winter) = 15:20 local, dateKey 2025-12-09.
        let timestamp = Date(timeIntervalSince1970: 1_765_286_409)

        let photo = try await mediaStorage.saveMediaFile(data: Data("golden photo".utf8), originalFilename: "frame.jpg", mediaType: .photo)
        let video = try await mediaStorage.saveMediaFile(data: Data("golden video".utf8), originalFilename: "clip.mov", mediaType: .video)
        let clip = try await mediaStorage.saveMediaFile(data: Data("golden clip".utf8), originalFilename: "rolling.mov", mediaType: .clip)
        let audio = try await mediaStorage.saveMediaFile(data: Data("golden audio".utf8), originalFilename: "note.m4a", mediaType: .audio)
        var bytesByPath: [String: Data] = [:]
        for attachment in [photo, video, clip, audio] {
            let url = try mediaStorage.getMediaFileURL(relativePath: attachment.relativePath)
            bytesByPath[attachment.relativePath] = try Data(contentsOf: url)
        }

        let entry = JournalEntry(
            id: entryID,
            timestamp: timestamp,
            timeZoneIdentifier: "Europe/Athens",
            title: "Τίτλος Σταθερότητας",
            content: "Περιεχόμενο σταθερότητας.",
            source: .glasses,
            tags: ["merge", "p7t4"],
            attachments: [photo, video, clip, audio]
        )

        let vaultURL = tempDirectory.appendingPathComponent("GoldenVault", isDirectory: true)
        let bridge = ObsidianVaultBridge(vaultURL: vaultURL)
        let outcome = try await bridge.exportEntry(entry, mediaStorage: mediaStorage)
        XCTAssertFalse(outcome.hadConflict)

        // Note path layout pin: YYYY/MM/YYYY-MM-DD.md
        XCTAssertEqual(
            outcome.noteURL.path,
            vaultURL.appendingPathComponent("2025/12/2025-12-09.md").path
        )

        let content = try String(contentsOf: outcome.noteURL, encoding: .utf8)
        let expected = """
        ---
        date: 2025-12-09
        type: daily-journal
        app: R0lling
        tags: [journal, rolling]
        ---

        # 2025-12-09

        <!-- r0lling:id:EEEEEEEE-1111-4222-8333-444444444444 -->
        ### [15:20] Τίτλος Σταθερότητας

        Περιεχόμενο σταθερότητας.

        #merge #p7t4

        ![Φωτογραφία](../../Attachments/\(photo.relativePath))

        ![Κλιπ / Βίντεο](../../Attachments/\(video.relativePath))

        ![Κλιπ / Βίντεο](../../Attachments/\(clip.relativePath))

        [Ηχητικό Σημείωμα](../../Attachments/\(audio.relativePath))

        <!-- /r0lling:id:EEEEEEEE-1111-4222-8333-444444444444 -->

        """
        XCTAssertEqual(content, expected, "daily-note format must stay byte-stable for existing vaults")

        // Attachment layout + bytes pin.
        for attachment in [photo, video, clip, audio] {
            let vaultAttachmentURL = vaultURL.appendingPathComponent("Attachments/\(attachment.relativePath)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: vaultAttachmentURL.path), "missing \(attachment.relativePath)")
            XCTAssertEqual(try Data(contentsOf: vaultAttachmentURL), bytesByPath[attachment.relativePath])
        }

        // Hash-metadata pin (A09 conflict detection across restarts).
        let hashesURL = vaultURL.appendingPathComponent("R0llingMeta/export-hashes.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: hashesURL.path))
        let hashes = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: hashesURL))
        XCTAssertEqual(hashes["2025/12/2025-12-09.md"]?.utf8.count, 64)

        // No-title branch (source.displayName) + deterministic append order + single frontmatter.
        let voiceEntry = JournalEntry(
            id: secondID,
            timestamp: timestamp.addingTimeInterval(3600),
            timeZoneIdentifier: "Europe/Athens",
            content: "Δεύτερη καταγραφή.",
            source: .voice
        )
        let secondOutcome = try await bridge.exportEntry(voiceEntry, mediaStorage: mediaStorage)
        XCTAssertFalse(secondOutcome.hadConflict)
        let updatedContent = try String(contentsOf: secondOutcome.noteURL, encoding: .utf8)
        XCTAssertTrue(updatedContent.contains("### [16:20] Φωνητική"), "no-title branch uses source.displayName")
        guard let firstRange = updatedContent.range(of: "<!-- r0lling:id:EEEEEEEE-1111-4222-8333-444444444444 -->"),
              let secondRange = updatedContent.range(of: "<!-- r0lling:id:FFFFFFFF-1111-4222-8333-444444444444 -->") else {
            XCTFail("both managed blocks must exist")
            return
        }
        XCTAssertLessThan(firstRange.lowerBound, secondRange.lowerBound, "blocks append in export order")
        XCTAssertEqual(updatedContent.components(separatedBy: "type: daily-journal").count, 2, "frontmatter appears exactly once")
    }

    /// Golden pin: canvas JSON structure (node ids/colors/geometry, edge labels, summary text)
    /// is unchanged — pre-merge .canvas files keep rendering identically.
    func testObsidianCanvasGoldenFormatUnchanged() throws {
        let entryID = UUID(uuidString: "99999999-1111-4222-8333-444444444444")!
        let timestamp = Date(timeIntervalSince1970: 1_765_286_409)
        let longContent = String(repeating: "κ", count: 200)
        let entry = JournalEntry(
            id: entryID,
            timestamp: timestamp,
            timeZoneIdentifier: "Europe/Athens",
            content: longContent,
            source: .glasses,
            attachments: []
        )

        let json = ObsidianCanvasGenerator().generateCanvasJSON(entries: [entry], title: "Εβδομαδιαία Ανασκόπηση")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let nodes = try XCTUnwrap(object["nodes"] as? [[String: Any]])
        let edges = try XCTUnwrap(object["edges"] as? [[String: Any]])
        XCTAssertEqual(nodes.count, 2)
        XCTAssertEqual(edges.count, 1)

        let center = try XCTUnwrap(nodes.first(where: { $0["id"] as? String == "center-node" }))
        XCTAssertEqual(center["type"] as? String, "text")
        XCTAssertEqual(center["text"] as? String, "# Εβδομαδιαία Ανασκόπηση\n\nΣύνολο καταγραφών: 1")
        XCTAssertEqual(center["x"] as? Int, 0)
        XCTAssertEqual(center["y"] as? Int, 0)
        XCTAssertEqual(center["width"] as? Int, 300)
        XCTAssertEqual(center["height"] as? Int, 140)
        XCTAssertEqual(center["color"] as? String, "6")

        let entryNode = try XCTUnwrap(nodes.first(where: { $0["id"] as? String != "center-node" }))
        XCTAssertEqual(entryNode["id"] as? String, "node-\(entryID.uuidString.prefix(8))")
        XCTAssertEqual(
            entryNode["text"] as? String,
            "### [15:20] Meta Glasses\n\n\(String(repeating: "κ", count: 120))..."
        )
        XCTAssertEqual(entryNode["x"] as? Int, 450)
        XCTAssertEqual(entryNode["y"] as? Int, 0)
        XCTAssertEqual(entryNode["width"] as? Int, 260)
        XCTAssertEqual(entryNode["height"] as? Int, 160)
        XCTAssertEqual(entryNode["color"] as? String, "#7D8597", "no-attachment entry keeps the gray preset")

        let edge = try XCTUnwrap(edges.first)
        XCTAssertEqual(edge["id"] as? String, "edge-0")
        XCTAssertEqual(edge["fromNode"] as? String, "center-node")
        XCTAssertEqual(edge["toNode"] as? String, "node-\(entryID.uuidString.prefix(8))")
        XCTAssertEqual(edge["label"] as? String, "15:20")
    }

    // MARK: - (d) Partial/corrupt bundle media → typed error, no silent loss

    /// A truncated bundled media file (size mismatch vs manifest byteSize) fails closed with
    /// the typed backup error; existing target data stays untouched, nothing staged remains.
    func testTruncatedBundledMediaFailsClosedTypedErrorNoSilentLoss() async throws {
        let bytes = Data((0..<512).map { UInt8($0 % 251) })
        let attachment = try await mediaStorage.saveMediaFile(
            data: bytes, originalFilename: "trunc.jpg", mediaType: .photo
        )
        try await storage.saveEntry(JournalEntry(content: "truncated media", attachments: [attachment]))
        let bundleURL = try await backupEngine.createBackupBundle()

        let bundledFile = try PathAsfaleia.asfalhs_resolved_url(
            relativePath: "Media/\(attachment.relativePath)", baseDirectory: bundleURL
        )
        var truncated = bytes
        truncated.removeLast(128)
        try truncated.write(to: bundledFile)

        let sandbox = makeCleanSandbox("TruncatedMediaTarget")
        let existingID = UUID(uuidString: "12121212-1111-4222-8333-444444444444")!
        let baseline = try await seedExistingData(in: sandbox, entryID: existingID)

        do {
            _ = try await sandbox.engine.restoreFromBackupBundle(bundleURL: bundleURL)
            XCTFail("truncated bundle media must fail closed")
        } catch {
            let typed = error as NSError
            XCTAssertEqual(typed.domain, AppErrorTaxonomy.backupDomain)
            XCTAssertEqual(typed.code, 5, "existing typed code for missing/size-mismatched attachment")
            XCTAssertTrue(typed.localizedDescription.contains(attachment.relativePath))
        }

        try await assertTargetUntouched(sandbox, baseline: baseline, entryID: existingID, context: "truncated")
    }

    /// A zero-byte bundled media file fails closed the same way — never installed as a
    /// "successful" empty attachment (no silent loss).
    func testZeroByteBundledMediaFailsClosedWithoutOverwrite() async throws {
        let attachment = try await mediaStorage.saveMediaFile(
            data: Data("zero byte check".utf8), originalFilename: "zero.jpg", mediaType: .photo
        )
        try await storage.saveEntry(JournalEntry(content: "zero byte media", attachments: [attachment]))
        let bundleURL = try await backupEngine.createBackupBundle()

        let bundledFile = try PathAsfaleia.asfalhs_resolved_url(
            relativePath: "Media/\(attachment.relativePath)", baseDirectory: bundleURL
        )
        try Data().write(to: bundledFile)

        let sandbox = makeCleanSandbox("ZeroByteMediaTarget")
        let existingID = UUID(uuidString: "34343434-1111-4222-8333-444444444444")!
        let baseline = try await seedExistingData(in: sandbox, entryID: existingID)

        do {
            _ = try await sandbox.engine.restoreFromBackupBundle(bundleURL: bundleURL)
            XCTFail("zero-byte bundle media must fail closed")
        } catch {
            let typed = error as NSError
            XCTAssertEqual(typed.domain, AppErrorTaxonomy.backupDomain)
            XCTAssertEqual(typed.code, 5)
            XCTAssertTrue(typed.localizedDescription.contains(attachment.relativePath))
        }

        try await assertTargetUntouched(sandbox, baseline: baseline, entryID: existingID, context: "zero-byte")
    }

    /// A directory substituted for a bundled media file is rejected as a non-regular file
    /// (typed BoundedRegularFileReaderError — pre-existing behavior, pinned here) and the
    /// target stays untouched. Same-size content corruption is NOT detectable by manifest v1
    /// (no per-file hashes) — documented scope limit, not a silent-loss path.
    func testDirectoryAtBundledMediaPathFailsClosedWithoutOverwrite() async throws {
        let attachment = try await mediaStorage.saveMediaFile(
            data: Data("directory substitution".utf8), originalFilename: "dirswap.jpg", mediaType: .photo
        )
        try await storage.saveEntry(JournalEntry(content: "directory swap", attachments: [attachment]))
        let bundleURL = try await backupEngine.createBackupBundle()

        let bundledFile = try PathAsfaleia.asfalhs_resolved_url(
            relativePath: "Media/\(attachment.relativePath)", baseDirectory: bundleURL
        )
        try FileManager.default.removeItem(at: bundledFile)
        try FileManager.default.createDirectory(at: bundledFile, withIntermediateDirectories: true)
        try Data("unrelated".utf8).write(to: bundledFile.appendingPathComponent("inner.txt"))

        let sandbox = makeCleanSandbox("DirectorySwapTarget")
        let existingID = UUID(uuidString: "56565656-1111-4222-8333-444444444444")!
        let baseline = try await seedExistingData(in: sandbox, entryID: existingID)

        do {
            _ = try await sandbox.engine.restoreFromBackupBundle(bundleURL: bundleURL)
            XCTFail("directory at bundle media path must fail closed")
        } catch let readerError as BoundedRegularFileReaderError {
            XCTAssertEqual(readerError, .notRegularFile)
        }

        try await assertTargetUntouched(sandbox, baseline: baseline, entryID: existingID, context: "directory-swap")
    }
}