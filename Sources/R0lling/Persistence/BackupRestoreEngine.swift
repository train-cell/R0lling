import Foundation
import OSLog
import Security
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import CommonCrypto

/// Μηχανή δημιουργίας αντιγράφων ασφαλείας (Backup) και ασφαλούς επαναφοράς (Restore).
/// A15 DoD: no-dupe IDs · clean sandbox restore · media + Agent memory · PathAsfaleia.
///
/// P12-T6 F-P12T5-1: schema-v2 bundles carry per-file SHA-256 hashes (manifest
/// `mediaHashes`) + a device-bound HMAC integrity sidecar (`integrity.json`).
/// Restore FAILS CLOSED on same-size media tamper and manifest content injection;
/// v1 bundles keep read-compat (warn-if-absent, size-only verification).
public actor BackupRestoreEngine: BackupRestoreProtocol {
    private static let logger = Logger(subsystem: "com.personal.r0lling", category: "BackupRestore")
    private static let maximumManifestBytes = 16 * 1024 * 1024
    private static let maximumIntegritySidecarBytes = 64 * 1024
    private static let maximumEntryCount = 50_000
    private static let maximumAttachmentsPerEntry = 256
    private static let maximumAttachmentCount = 100_000

    private let storage: JournalStorageProtocol
    private let mediaStorage: MediaStorageProtocol
    private let agentManager: AgentFolderManager?
    private let mediaReferenceMutationGate: MediaReferenceMutationGate
    /// P12-T6 F-P12T5-1: device-bound integrity key seam (Keychain in production;
    /// injectable for tests/probes — hermetic, no Keychain side effects).
    private let integrityKeys: BackupIntegrityKeyStoring
    var beforeBundleMediaLeafOpenForTesting: (@Sendable () -> Void)?

    public struct BackupManifest: Codable {
        public let schemaVersion: Int
        public let backupTimestamp: Date
        public let appVersion: String
        public let entriesCount: Int
        public let entries: [JournalEntry]
        public let agentMemory: AgentMemory?
        /// P12-T6 F-P12T5-1 (schema v2): per-attachment SHA-256 (hex) keyed by
        /// attachment.relativePath. `nil` for legacy v1 bundles — restore then
        /// verifies size only and logs a warning (read-compat, warn-if-absent).
        public let mediaHashes: [String: String]?

        public init(entries: [JournalEntry], agentMemory: AgentMemory? = nil, mediaHashes: [String: String]? = nil) {
            self.schemaVersion = mediaHashes == nil ? 1 : 2
            self.backupTimestamp = Date()
            self.appVersion = "1.0.0"
            self.entriesCount = entries.count
            self.entries = entries
            self.agentMemory = agentMemory
            self.mediaHashes = mediaHashes
        }
    }

    public init(
        storage: JournalStorageProtocol,
        mediaStorage: MediaStorageProtocol,
        agentManager: AgentFolderManager? = nil,
        mediaReferenceMutationGate: MediaReferenceMutationGate = MediaReferenceMutationGate(),
        integrityKeys: BackupIntegrityKeyStoring = KeychainBackupIntegrityKeyStoring()
    ) {
        self.storage = storage
        self.mediaStorage = mediaStorage
        self.agentManager = agentManager
        self.mediaReferenceMutationGate = mediaReferenceMutationGate
        self.integrityKeys = integrityKeys
    }

    func setBeforeBundleMediaLeafOpenForTesting(_ hook: (@Sendable () -> Void)?) {
        beforeBundleMediaLeafOpenForTesting = hook
    }

    /// Δημιουργεί bundle με manifest.json + Media/ + προαιρετικό Agent memory.
    public func createBackupBundle() async throws -> URL {
        try await mediaReferenceMutationGate.withExclusiveAccess { [self] in
            try await self.createBackupBundleUnlocked()
        }
    }

    private func createBackupBundleUnlocked() async throws -> URL {
        R0llingTelemetry.shared.log(.backup, stathmi: .info, "Έναρξη δημιουργίας backup bundle")
        let entries = try await storage.getAllEntries()
        try Self.validateManifestBounds(entries: entries)
        let agentMemory = try await agentManager?.loadAgentMemory()

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("R0lling_Backup_\(UUID().uuidString).r0backup", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try R0llingFileProtection.apply(to: tempDir)
        var completed = false
        defer {
            if !completed { try? FileManager.default.removeItem(at: tempDir) }
        }

        let mediaBundleDir = tempDir.appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: mediaBundleDir, withIntermediateDirectories: true)
        try R0llingFileProtection.apply(to: mediaBundleDir)
        var backupEntries = entries
        // P12-T6 F-P12T5-1: per-file SHA-256 of every bundled media file (schema v2).
        var mediaHashes: [String: String] = [:]

        for entryIndex in backupEntries.indices {
            for attachmentIndex in backupEntries[entryIndex].attachments.indices {
                let attachment = backupEntries[entryIndex].attachments[attachmentIndex]
                try Self.validateAttachmentPath(attachment)
                // SEC-002: Reject unsafe paths; never return an incomplete successful backup.
                guard let sourceURL = try? mediaStorage.getMediaFileURL(relativePath: attachment.relativePath),
                      let destURL = try? PathAsfaleia.asfalhs_resolved_url(
                        relativePath: attachment.relativePath,
                        baseDirectory: mediaBundleDir
                      ) else {
                    throw NSError(domain: AppErrorTaxonomy.backupDomain, code: 6, userInfo: [
                        NSLocalizedDescriptionKey: "Μη ασφαλές attachment path στο backup."
                    ])
                }
                guard let sourceSize = try Self.regularFileSize(at: sourceURL), sourceSize > 0 else {
                    throw NSError(domain: AppErrorTaxonomy.backupDomain, code: 4, userInfo: [
                        NSLocalizedDescriptionKey: "Το backup απέτυχε: λείπει ή δεν είναι κανονικό αρχείο το συνημμένο \(attachment.relativePath)."
                    ])
                }

                try FileManager.default.createDirectory(
                    at: destURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                let bundleTargetExists = FileManager.default.fileExists(atPath: destURL.path)
                if let bundledSize = try Self.regularFileSize(at: destURL) {
                    guard bundledSize == sourceSize,
                          try Self.filesHaveEqualBytes(sourceURL, destURL) else {
                        throw NSError(domain: AppErrorTaxonomy.backupDomain, code: 6, userInfo: [
                            NSLocalizedDescriptionKey: "Σύγκρουση αρχείου μέσα στο backup για το \(attachment.relativePath)."
                        ])
                    }
                } else {
                    guard !bundleTargetExists else {
                        throw NSError(domain: AppErrorTaxonomy.backupDomain, code: 6, userInfo: [
                            NSLocalizedDescriptionKey: "Ο προορισμός media μέσα στο backup δεν είναι κανονικό αρχείο."
                        ])
                    }
                    try Self.requireFreeSpace(for: sourceSize, using: mediaStorage)
                    try FileManager.default.copyItem(at: sourceURL, to: destURL)
                    try R0llingFileProtection.apply(to: destURL)
                    guard try Self.regularFileSize(at: destURL) == sourceSize,
                          try Self.filesHaveEqualBytes(sourceURL, destURL) else {
                        throw NSError(domain: AppErrorTaxonomy.backupDomain, code: 6, userInfo: [
                            NSLocalizedDescriptionKey: "Το αντίγραφο media στο backup δεν επαληθεύτηκε."
                        ])
                    }
                }
                backupEntries[entryIndex].attachments[attachmentIndex].byteSize = sourceSize
                // Hash the VERIFIED bundle copy (bytes equal to source at this point).
                mediaHashes[attachment.relativePath] = try Self.sha256HexOfFile(at: destURL)
            }
        }

        let manifest = BackupManifest(entries: backupEntries, agentMemory: agentMemory, mediaHashes: mediaHashes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let manifestData = try encoder.encode(manifest)
        guard manifestData.count <= Self.maximumManifestBytes else {
            throw AppErrorTaxonomy.makeError(
                domain: AppErrorTaxonomy.backupDomain,
                code: AppErrorTaxonomy.backupInvalidManifest,
                message: "Το backup manifest υπερβαίνει το επιτρεπόμενο όριο των 16 MiB."
            )
        }
        let manifestURL = tempDir.appendingPathComponent("manifest.json")
        try manifestData.write(to: manifestURL, options: R0llingFileProtection.atomicWriteOptions)
        try R0llingFileProtection.apply(to: manifestURL)

        // P12-T6 F-P12T5-1: integrity sidecar over the EXACT manifest.json bytes.
        // The HMAC key is device-bound (Keychain) and never part of the bundle, so a
        // writer with access to the export location cannot forge manifestSha256/hmac.
        let writtenManifestBytes = try Data(contentsOf: manifestURL)
        let integrityKeyData = try integrityKeys.integrityKey()
        let sidecar = BackupIntegritySidecar(
            manifestSha256: Self.sha256Hex(writtenManifestBytes),
            hmac: Self.hmacHex(key: integrityKeyData, data: writtenManifestBytes)
        )
        let sidecarEncoder = JSONEncoder()
        sidecarEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let sidecarData = try sidecarEncoder.encode(sidecar)
        let integrityURL = tempDir.appendingPathComponent("integrity.json")
        try sidecarData.write(to: integrityURL, options: R0llingFileProtection.atomicWriteOptions)
        try R0llingFileProtection.apply(to: integrityURL)

        completed = true
        await self.ekkatharisiPalaionBackups()
        return tempDir
    }

    /// Εκκαθάριση παλαιών προσωρινών αντιγράφων ασφαλείας, διατηρώντας μόνο τα N πιο πρόσφατα.
    /// Αποτρέπει disk space exhaustion από επαναλαμβανόμενες εξαγωγές backup bundles.
    public func ekkatharisiPalaionBackups(retainingCount: Int = 3) async {
        let tempDir = FileManager.default.temporaryDirectory
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: tempDir,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let backupBundles = contents
            .filter { $0.lastPathComponent.hasPrefix("R0lling_Backup_") && $0.pathExtension == "r0backup" }
            .compactMap { url -> (url: URL, date: Date)? in
                guard let values = try? url.resourceValues(forKeys: [.creationDateKey]),
                      let date = values.creationDate else { return nil }
                return (url, date)
            }
            .sorted { $0.date > $1.date }

        if backupBundles.count > retainingCount {
            for item in backupBundles.dropFirst(retainingCount) {
                try? FileManager.default.removeItem(at: item.url)
            }
        }
    }

    /// Επαναφορά σε καθαρό ή υπάρχον sandbox χωρίς διπλότυπα IDs.
    public func restoreFromBackupBundle(bundleURL: URL) async throws -> (restoredEntries: Int, restoredMedia: Int) {
        try await mediaReferenceMutationGate.withExclusiveAccess { [self] in
            try await self.restoreFromBackupBundleUnlocked(bundleURL: bundleURL)
        }
    }

    private func restoreFromBackupBundleUnlocked(bundleURL: URL) async throws -> (restoredEntries: Int, restoredMedia: Int) {
        let manifestURL: URL
        do {
            manifestURL = try PathAsfaleia.asfalhs_resolved_url(
                relativePath: "manifest.json",
                baseDirectory: bundleURL
            )
        } catch {
            throw AppErrorTaxonomy.makeError(
                domain: AppErrorTaxonomy.backupDomain,
                code: AppErrorTaxonomy.backupMissingManifest,
                message: "Μη έγκυρο backup: Λείπει το αρχείο manifest.json",
                underlying: error
            )
        }
        guard let manifestSize = try? BoundedRegularFileReader.fileSize(
            relativePath: "manifest.json",
            relativeTo: bundleURL
        ) else {
            throw AppErrorTaxonomy.makeError(
                domain: AppErrorTaxonomy.backupDomain,
                code: AppErrorTaxonomy.backupMissingManifest,
                message: "Μη έγκυρο backup: Λείπει το αρχείο manifest.json"
            )
        }
        guard manifestSize <= Self.maximumManifestBytes else {
            throw AppErrorTaxonomy.makeError(
                domain: AppErrorTaxonomy.backupDomain,
                code: AppErrorTaxonomy.backupInvalidManifest,
                message: "Το backup manifest είναι μεγαλύτερο από το επιτρεπόμενο όριο των 16 MiB."
            )
        }

        let manifestData: Data
        do {
            manifestData = try BoundedRegularFileReader.readData(
                at: manifestURL,
                relativeTo: bundleURL,
                maximumBytes: Self.maximumManifestBytes
            )
        } catch {
            throw AppErrorTaxonomy.makeError(
                domain: AppErrorTaxonomy.backupDomain,
                code: AppErrorTaxonomy.backupInvalidManifest,
                message: "Αδυναμία ανάγνωσης manifest.json",
                underlying: error
            )
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest: BackupManifest
        do {
            manifest = try decoder.decode(BackupManifest.self, from: manifestData)
        } catch {
            throw AppErrorTaxonomy.makeError(
                domain: AppErrorTaxonomy.backupDomain,
                code: AppErrorTaxonomy.backupInvalidManifest,
                message: "Μη έγκυρο περιεχόμενο manifest.json",
                underlying: error
            )
        }

        guard manifest.schemaVersion == 1 || manifest.schemaVersion == 2,
              manifest.entriesCount == manifest.entries.count,
              Set(manifest.entries.map(\.id)).count == manifest.entries.count else {
            throw AppErrorTaxonomy.makeError(
                domain: AppErrorTaxonomy.backupDomain,
                code: AppErrorTaxonomy.backupInvalidManifest,
                message: "Μη υποστηριζόμενο schema ή ασυνεπές manifest."
            )
        }

        // P12-T6 F-P12T5-1: schema-v2 integrity verification — FAIL CLOSED on any
        // mismatch (sidecar missing/malformed, SHA-256 or HMAC mismatch, key loss).
        // v1 read-compat: no integrity data exists → warn + size-only verification.
        if manifest.schemaVersion == 2 {
            try Self.verifyBundleIntegrity(
                bundleURL: bundleURL,
                manifestData: manifestData,
                integrityKeys: integrityKeys
            )
        } else {
            Self.logger.warning("Restoring schema-v1 bundle without integrity hashes — size checks only (F-P12T5-1 read-compat)")
        }
        try Self.validateManifestBounds(entries: manifest.entries)

        if manifest.agentMemory != nil, agentManager == nil {
            throw AppErrorTaxonomy.makeError(
                domain: AppErrorTaxonomy.backupDomain,
                code: AppErrorTaxonomy.backupAgentRestoreFailed,
                message: "Η επαναφορά διακόπηκε: το backup περιέχει Agent memory αλλά δεν έχει οριστεί προορισμός."
            )
        }

        let existingEntries = try await storage.getAllEntries()
        let existingIDs = Set(existingEntries.map(\.id))
        var entriesToRestore: [JournalEntry] = []
        var stagedMedia: [(relativePath: String, stagedURL: URL, targetURL: URL)] = []
        var mappedMediaPaths: [String: String] = [:]
        var stagedPaths = Set<String>()
        var installedMediaURLs: [URL] = []
        var installedMediaPaths = Set<String>()
        var restoreCommitted = false
        var preserveInstalledMediaOnFailure = false

        defer {
            if !restoreCommitted && !preserveInstalledMediaOnFailure {
                for item in stagedMedia where FileManager.default.fileExists(atPath: item.stagedURL.path) {
                    try? FileManager.default.removeItem(at: item.stagedURL)
                }
                for url in installedMediaURLs {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }

        for entry in manifest.entries {
            // Αποφυγή διπλότυπων IDs — υπάρχον entry μένει άθικτο.
            // Existing entries and their media remain untouched.
            guard !existingIDs.contains(entry.id) else { continue }
            var restoredEntry = entry
            restoredEntry.attachments = []

            // Reject the entire entry on an unsafe attachment path. Importing the
            // journal row without its referenced media would create a partial restore.
            for originalAttachment in entry.attachments {
                var attachment = originalAttachment
                let backupRelativePath = "Media/\(attachment.relativePath)"
                do {
                    try Self.validateAttachmentPath(attachment)
                    _ = try PathAsfaleia.asfalhs_resolved_url(
                        relativePath: backupRelativePath,
                        baseDirectory: bundleURL
                    )
                } catch {
                    throw AppErrorTaxonomy.makeError(
                        domain: AppErrorTaxonomy.backupDomain,
                        code: AppErrorTaxonomy.backupPathRejected,
                        message: "Η επαναφορά διακόπηκε: μη ασφαλής διαδρομή συνημμένου.",
                        underlying: error
                    )
                }

                guard let bundledSize = try BoundedRegularFileReader.fileSize(
                    relativePath: backupRelativePath,
                    relativeTo: bundleURL
                ),
                      bundledSize > 0,
                      attachment.byteSize == bundledSize else {
                    throw NSError(domain: AppErrorTaxonomy.backupDomain, code: 5, userInfo: [
                        NSLocalizedDescriptionKey: "Η επαναφορά διακόπηκε: λείπει, δεν είναι κανονικό αρχείο ή έχει λάθος μέγεθος το συνημμένο \(attachment.relativePath)."
                    ])
                }

                // P12-T6 F-P12T5-1: schema-v2 per-file hash verification — the size
                // check above cannot see same-size byte flips (F-P12T5-1 T1 dimension).
                // FAIL CLOSED on mismatch or a missing hash record.
                if manifest.schemaVersion == 2 {
                    let expectedHash = manifest.mediaHashes?[attachment.relativePath]?.lowercased()
                    let bundledHash = try Self.sha256HexOfFile(
                        relativePath: backupRelativePath,
                        relativeTo: bundleURL
                    )
                    guard let expectedHash, bundledHash == expectedHash else {
                        throw NSError(domain: AppErrorTaxonomy.backupDomain, code: 5, userInfo: [
                            NSLocalizedDescriptionKey: "Η επαναφορά διακόπηκε: το συνημμένο \(attachment.relativePath) δεν επαληθεύτηκε (SHA-256 mismatch ή λείπει καταγραφή ακεραιότητας)."
                        ])
                    }
                }

                if let mappedPath = mappedMediaPaths[attachment.relativePath] {
                    attachment.relativePath = mappedPath
                    restoredEntry.attachments.append(attachment)
                    continue
                }

                var outputRelativePath = attachment.relativePath
                do {
                    let requestedTargetURL = try mediaStorage.getMediaFileURL(relativePath: attachment.relativePath)
                    if FileManager.default.fileExists(atPath: requestedTargetURL.path) {
                        if let existingTargetSize = try Self.regularFileSize(at: requestedTargetURL) {
                            if existingTargetSize == bundledSize,
                               try BoundedRegularFileReader.filesHaveEqualBytes(
                                   relativePath: backupRelativePath,
                                   relativeTo: bundleURL,
                                   andAt: requestedTargetURL
                               ) {
                                mappedMediaPaths[originalAttachment.relativePath] = outputRelativePath
                                restoredEntry.attachments.append(attachment)
                                continue
                            }
                        }
                        outputRelativePath = try Self.uniqueRelativePath(
                            for: attachment,
                            avoiding: stagedPaths,
                            mediaStorage: mediaStorage
                        )
                    }
                } catch MediaApothikeusiError.unsafeRelativePath {
                    // Existing directories and special files are deliberately rejected by
                    // MediaStorageService. Preserve them and restore the backup under a fresh
                    // safe name instead of failing or weakening that path-validation boundary.
                    outputRelativePath = try Self.uniqueRelativePath(
                        for: attachment,
                        avoiding: stagedPaths,
                        mediaStorage: mediaStorage
                    )
                }

                let targetMediaURL = try mediaStorage.getMediaFileURL(relativePath: outputRelativePath)
                guard !FileManager.default.fileExists(atPath: targetMediaURL.path) else {
                    throw NSError(domain: AppErrorTaxonomy.backupDomain, code: 7, userInfo: [
                        NSLocalizedDescriptionKey: "Σύγκρουση αρχείου κατά την επαναφορά του \(outputRelativePath). Δοκιμάστε ξανά."
                    ])
                }
                let mediaTypeDirectory = targetMediaURL.deletingLastPathComponent()
                let mediaRootDirectory = mediaTypeDirectory.deletingLastPathComponent()
                try FileManager.default.createDirectory(
                    at: mediaTypeDirectory,
                    withIntermediateDirectories: true
                )
                // Restored media must have the same iOS Data Protection as imported media.
                // Protect the containing hierarchy before writing, then protect the staged
                // file itself before it can be installed as a journal attachment.
                try R0llingFileProtection.apply(to: mediaRootDirectory)
                try R0llingFileProtection.apply(to: mediaTypeDirectory)
                try Self.requireFreeSpace(for: bundledSize, using: mediaStorage)
                let stagedURL = mediaTypeDirectory
                    .appendingPathComponent(".restore-\(UUID().uuidString)-\(targetMediaURL.lastPathComponent)")
                stagedMedia.append((
                    relativePath: outputRelativePath,
                    stagedURL: stagedURL,
                    targetURL: targetMediaURL
                ))
                try BoundedRegularFileReader.copyRegularFile(
                    relativePath: backupRelativePath,
                    relativeTo: bundleURL,
                    to: stagedURL,
                    expectedSize: bundledSize,
                    beforeLeafOpen: beforeBundleMediaLeafOpenForTesting
                )
                try R0llingFileProtection.apply(to: stagedURL)
                guard try Self.regularFileSize(at: stagedURL) == bundledSize else {
                    throw NSError(domain: AppErrorTaxonomy.backupDomain, code: 5, userInfo: [
                        NSLocalizedDescriptionKey: "Το συνημμένο δεν επαληθεύτηκε κατά την αντιγραφή."
                    ])
                }
                mappedMediaPaths[originalAttachment.relativePath] = outputRelativePath
                stagedPaths.insert(outputRelativePath)
                attachment.relativePath = outputRelativePath
                restoredEntry.attachments.append(attachment)
            }
            entriesToRestore.append(restoredEntry)
        }

        for item in stagedMedia {
            if FileManager.default.fileExists(atPath: item.targetURL.path) {
                throw NSError(domain: AppErrorTaxonomy.backupDomain, code: 7, userInfo: [
                    NSLocalizedDescriptionKey: "Σύγκρουση αρχείου κατά την επαναφορά του \(item.relativePath). Δοκιμάστε ξανά."
                ])
            }
            try FileManager.default.moveItem(at: item.stagedURL, to: item.targetURL)
            installedMediaURLs.append(item.targetURL)
            installedMediaPaths.insert(item.relativePath)
        }

        let insertedIDs = try await storage.insertEntriesIfAbsentAtomically(entriesToRestore)

        if let memory = manifest.agentMemory, let agentManager {
            do {
                try await agentManager.saveAgentMemory(memory)
            } catch {
                var rollbackErrors: [String] = []
                for id in insertedIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
                    do {
                        try await storage.deleteEntry(id: id)
                    } catch {
                        rollbackErrors.append("\(id.uuidString): \(error.localizedDescription)")
                    }
                }

                if !rollbackErrors.isEmpty {
                    // Retain installed media when a journal row could not be removed,
                    // so the surviving row cannot be left pointing at missing bytes.
                    preserveInstalledMediaOnFailure = true
                    throw AppErrorTaxonomy.makeError(
                        domain: AppErrorTaxonomy.backupDomain,
                        code: AppErrorTaxonomy.backupAgentRestoreFailed,
                        message: "Η Agent memory απέτυχε και δεν μπόρεσαν να αναιρεθούν όλες οι εγγραφές. Τα συνημμένα διατηρήθηκαν για τις εγγραφές που μπορεί να παραμένουν.",
                        underlying: NSError(domain: AppErrorTaxonomy.backupDomain, code: 1, userInfo: [
                            NSLocalizedDescriptionKey: rollbackErrors.joined(separator: "\n"),
                            NSUnderlyingErrorKey: error
                        ])
                    )
                }

                throw AppErrorTaxonomy.makeError(
                    domain: AppErrorTaxonomy.backupDomain,
                    code: AppErrorTaxonomy.backupAgentRestoreFailed,
                    message: "Η Agent memory απέτυχε. Οι νέες εγγραφές αναιρέθηκαν.",
                    underlying: error
                )
            }
        }
        restoreCommitted = true

        // A concurrent writer can add an entry after the initial existing-ID snapshot.
        // The atomic journal insert then skips that ID, so remove newly installed media
        // that no committed journal entry references. If the verification read fails,
        // keep the media rather than risk deleting a file that a concurrent entry uses.
        if !installedMediaPaths.isEmpty {
            do {
                let persistedEntries = try await storage.getAllEntries()
                let activeMediaPaths = Set(persistedEntries.flatMap(\.attachments).map(\.relativePath))
                for item in stagedMedia {
                    guard installedMediaPaths.contains(item.relativePath),
                          !activeMediaPaths.contains(item.relativePath) else { continue }
                    try? FileManager.default.removeItem(at: item.targetURL)
                    installedMediaPaths.remove(item.relativePath)
                }
            } catch {
                // Keep media on verification-read failure rather than risk deleting a live attachment.
            }
        }

        let restoredMediaCount = installedMediaPaths.count

        return (insertedIDs.count, restoredMediaCount)
    }

    private static func validateManifestBounds(entries: [JournalEntry]) throws {
        guard entries.count <= maximumEntryCount else {
            throw AppErrorTaxonomy.makeError(
                domain: AppErrorTaxonomy.backupDomain,
                code: AppErrorTaxonomy.backupInvalidManifest,
                message: "Το backup έχει υπερβολικά πολλές εγγραφές."
            )
        }
        var attachmentCount = 0
        for entry in entries {
            guard entry.attachments.count <= maximumAttachmentsPerEntry,
                  attachmentCount <= maximumAttachmentCount - entry.attachments.count else {
                throw AppErrorTaxonomy.makeError(
                    domain: AppErrorTaxonomy.backupDomain,
                    code: AppErrorTaxonomy.backupInvalidManifest,
                    message: "Το backup έχει υπερβολικά πολλά συνημμένα."
                )
            }
            attachmentCount += entry.attachments.count
            for attachment in entry.attachments {
                try validateAttachmentPath(attachment)
                guard attachment.byteSize >= 0 else {
                    throw AppErrorTaxonomy.makeError(
                        domain: AppErrorTaxonomy.backupDomain,
                        code: AppErrorTaxonomy.backupInvalidManifest,
                        message: "Το backup περιέχει αρνητικό μέγεθος συνημμένου."
                    )
                }
            }
        }
    }

    /// Backup creation and restore both duplicate media bytes on the application's media volume.
    /// Preserve the same free-space reserve required by ordinary media imports before each copy.
    private static func requireFreeSpace(
        for payloadBytes: Int64,
        using mediaStorage: MediaStorageProtocol
    ) throws {
        let required = payloadBytes.addingReportingOverflow(ELAXISTOS_ELEUTHEROS_XOROS_BYTES)
        let available = mediaStorage.availableFreeDiskSpace()
        guard payloadBytes > 0, !required.overflow, available >= required.partialValue else {
            throw MediaApothikeusiError.anepikisXoros(
                diathesima: available,
                apaitoumena: payloadBytes > 0 && !required.overflow ? required.partialValue : Int64.max
            )
        }
    }

    private static func validateAttachmentPath(_ attachment: MediaAttachment) throws {
        let parts = attachment.relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2,
              parts[0] == Substring(attachment.mediaType.folderName),
              let filename = parts.last,
              !filename.isEmpty,
              filename.utf8.count <= 255,
              filename.first != ".",
              filename.utf8.allSatisfy({
                  ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90)
                      || ($0 >= 97 && $0 <= 122) || $0 == 45 || $0 == 46 || $0 == 95
              }) else {
            throw AppErrorTaxonomy.makeError(
                domain: AppErrorTaxonomy.backupDomain,
                code: AppErrorTaxonomy.backupPathRejected,
                message: "Το attachment path πρέπει να δείχνει σε ένα αρχείο μέσα στον φάκελο \(attachment.mediaType.folderName)."
            )
        }
    }

    private static func regularFileSize(at url: URL) throws -> Int64? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let fileSize = values.fileSize else { return nil }
        return Int64(fileSize)
    }

    private static func filesHaveEqualBytes(_ lhs: URL, _ rhs: URL) throws -> Bool {
        let left = try FileHandle(forReadingFrom: lhs)
        let right = try FileHandle(forReadingFrom: rhs)
        defer {
            try? left.close()
            try? right.close()
        }
        while true {
            let leftChunk = try left.read(upToCount: 64 * 1024) ?? Data()
            let rightChunk = try right.read(upToCount: 64 * 1024) ?? Data()
            guard leftChunk == rightChunk else { return false }
            if leftChunk.isEmpty { return true }
        }
    }

    private static func uniqueRelativePath(
        for attachment: MediaAttachment,
        avoiding reservedPaths: Set<String>,
        mediaStorage: MediaStorageProtocol
    ) throws -> String {
        let pathExtension = URL(fileURLWithPath: attachment.relativePath).pathExtension
        while true {
            let filename = pathExtension.isEmpty
                ? UUID().uuidString
                : "\(UUID().uuidString).\(pathExtension)"
            let candidate = "\(attachment.mediaType.folderName)/\(filename)"
            let url = try mediaStorage.getMediaFileURL(relativePath: candidate)
            if !reservedPaths.contains(candidate), !FileManager.default.fileExists(atPath: url.path) {
                return candidate
            }
        }
    }

    // MARK: - P12-T6 F-P12T5-1: integrity helpers (manifest v2)

    /// Verifies the `integrity.json` sidecar against the exact manifest bytes with
    /// the device-bound key. FAILS CLOSED (typed backup error) on: missing/malformed
    /// sidecar, unsupported sidecar schema, SHA-256 mismatch, HMAC mismatch, or
    /// integrity-key unavailability. Static UI-safe messages — never bundle content.
    private static func verifyBundleIntegrity(
        bundleURL: URL,
        manifestData: Data,
        integrityKeys: BackupIntegrityKeyStoring
    ) throws {
        func integrityError(_ message: String, underlying: Error? = nil) -> NSError {
            AppErrorTaxonomy.makeError(
                domain: AppErrorTaxonomy.backupDomain,
                code: AppErrorTaxonomy.backupInvalidManifest,
                message: message,
                underlying: underlying
            )
        }

        let integrityURL: URL
        do {
            integrityURL = try PathAsfaleia.asfalhs_resolved_url(
                relativePath: "integrity.json",
                baseDirectory: bundleURL
            )
        } catch {
            throw integrityError("Μη έγκυρο backup: Λείπει το αρχείο integrity.json (schema v2).", underlying: error)
        }
        guard let integritySize = try? BoundedRegularFileReader.fileSize(
            relativePath: "integrity.json",
            relativeTo: bundleURL
        ), integritySize <= maximumIntegritySidecarBytes else {
            throw integrityError("Μη έγκυρο backup: Το integrity.json λείπει ή υπερβαίνει το όριο των 64 KiB.")
        }

        let integrityData: Data
        do {
            integrityData = try BoundedRegularFileReader.readData(
                at: integrityURL,
                relativeTo: bundleURL,
                maximumBytes: maximumIntegritySidecarBytes
            )
        } catch {
            throw integrityError("Αδυναμία ανάγνωσης integrity.json", underlying: error)
        }

        let sidecar: BackupIntegritySidecar
        do {
            sidecar = try JSONDecoder().decode(BackupIntegritySidecar.self, from: integrityData)
        } catch {
            throw integrityError("Μη έγκυρο περιεχόμενο integrity.json", underlying: error)
        }
        guard sidecar.schemaVersion == 2 else {
            throw integrityError("Μη υποστηριζόμενο schema στο integrity.json.")
        }

        let keyData = try integrityKeys.integrityKey()
        guard sidecar.manifestSha256.lowercased() == sha256Hex(manifestData) else {
            throw integrityError("Η επαναφορά διακόπηκε: το manifest δεν επαληθεύτηκε (SHA-256 mismatch — το backup έχει τροποποιηθεί).")
        }
        guard sidecar.hmac.lowercased() == hmacHex(key: keyData, data: manifestData) else {
            throw integrityError("Η επαναφορά διακόπηκε: το manifest δεν φέρει έγκυρη υπογραφή συσκευής (HMAC mismatch).")
        }
    }

    private static func sha256Hex(_ data: Data) -> String {
        #if canImport(CryptoKit)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #else
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #endif
    }

    private static func hmacHex(key: Data, data: Data) -> String {
        #if canImport(CryptoKit)
        let code = HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key))
        return Data(code).map { String(format: "%02x", $0) }.joined()
        #else
        let code = HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key))
        return Data(code).map { String(format: "%02x", $0) }.joined()
        #endif
    }

    /// Streaming SHA-256 (hex) of a bundle-relative regular file — 64 KiB chunks,
    /// constant memory (mirrors BoundedRegularFileReader.copyRegularFile I/O shape).
    private static func sha256HexOfFile(
        relativePath: String,
        relativeTo baseDirectory: URL
    ) throws -> String {
        let url = try PathAsfaleia.asfalhs_resolved_url(relativePath: relativePath, baseDirectory: baseDirectory)
        return try sha256HexOfFile(at: url)
    }

    private static func sha256HexOfFile(at url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        while true {
            guard let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty else { break }
            chunk.withUnsafeBytes { raw in
                _ = CC_SHA256_Update(&context, raw.baseAddress, CC_LONG(chunk.count))
            }
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - P12-T6 F-P12T5-1: backup bundle integrity types (manifest v2)

/// Integrity sidecar (`integrity.json`) for schema-v2 bundles. `manifestSha256` and
/// `hmac` cover the EXACT manifest.json bytes; the HMAC key is device-bound (Keychain,
/// ThisDeviceOnly) and never part of the bundle, so an attacker with write access to
/// the export location cannot forge it:
/// - same-size media tamper → caught by per-file `mediaHashes` inside the SIGNED manifest;
/// - manifest content injection → caught by the signature over the manifest bytes.
/// Both FAIL CLOSED at restore (typed backup error). v1 bundles keep read-compat
/// (no sidecar → warn + size-only verification).
public struct BackupIntegritySidecar: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    /// Hex SHA-256 of the manifest.json bytes.
    public let manifestSha256: String
    /// Hex HMAC-SHA256(deviceKey, manifest.json bytes).
    public let hmac: String

    public init(schemaVersion: Int = 2, manifestSha256: String, hmac: String) {
        self.schemaVersion = schemaVersion
        self.manifestSha256 = manifestSha256
        self.hmac = hmac
    }
}

/// Seam for the device-bound integrity key (injectable in tests/probes — hermetic,
/// no Keychain side effects). Production conformer: `KeychainBackupIntegrityKeyStoring`.
public protocol BackupIntegrityKeyStoring: Sendable {
    /// 32-byte integrity key; created and persisted on first use, stable afterwards.
    func integrityKey() throws -> Data
}

/// Production key store — Keychain generic password, `AfterFirstUnlockThisDeviceOnly`
/// (backup-excluded, no iCloud sync; same accessibility class as the capture token /
/// AI secrets). Documented tradeoff (MERGE_PENTEST_REPORT.md): losing the Keychain
/// item (e.g. device migration) makes OLD v2 bundles unverifiable → restore fails
/// closed; v1 bundles keep read-compat and new exports re-create the key.
public struct KeychainBackupIntegrityKeyStoring: BackupIntegrityKeyStoring {
    public static let serviceName = "com.personal.r0lling.backup"
    public static let accountName = "manifest-integrity-key"

    public init() {}

    public func integrityKey() throws -> Data {
        func keyError(_ message: String, status: OSStatus) -> NSError {
            NSError(domain: AppErrorTaxonomy.backupDomain, code: AppErrorTaxonomy.backupInvalidManifest, userInfo: [
                NSLocalizedDescriptionKey: message,
                "NSDebugDescription": "Keychain status \(status)"
            ])
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.serviceName,
            kSecAttrAccount as String: Self.accountName
        ]
        var readQuery = query
        readQuery[kSecReturnData as String] = true
        readQuery[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(readQuery as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            if let data = item as? Data, data.count == 32 { return data }
            // Corrupt/malformed item: replace it (old v2 bundles become unverifiable →
            // restore fails closed; documented tradeoff).
            _ = SecItemDelete(query as CFDictionary)
        case errSecItemNotFound:
            break
        default:
            throw keyError("Αδυναμία ανάγνωσης του κλειδιού ακεραιότητας backup.", status: status)
        }

        var key = Data(count: 32)
        let generated = key.withUnsafeMutableBytes { buffer -> Int32 in
            guard let baseAddress = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, buffer.count, baseAddress)
        }
        guard generated == errSecSuccess else {
            throw keyError("Αποτυχία δημιουργίας κλειδιού ακεραιότητας backup.", status: generated)
        }

        var addQuery = query
        addQuery[kSecValueData as String] = key
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw keyError("Αποτυχία αποθήκευσης του κλειδιού ακεραιότητας backup.", status: addStatus)
        }
        return key
    }
}
