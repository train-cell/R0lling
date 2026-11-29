import Foundation
import UniformTypeIdentifiers
import CryptoKit

/// Ελάχιστος ελεύθερος χώρος πριν από αποθήκευση media (A03 / A16).
public let ELAXISTOS_ELEUTHEROS_XOROS_BYTES: Int64 = 50 * 1024 * 1024

/// Typed errors για media persistence — χωρίς silent success.
public enum MediaApothikeusiError: Error, LocalizedError, Sendable, Equatable {
    case anepikisXoros(diathesima: Int64, apaitoumena: Int64)
    case kenoDedomena
    case agnostosTypos(onomaArxeiou: String)
    case egrafiApetixe(minima: String)
    case arxeioDenVrethike(relativePath: String)
    case unsafeRelativePath(relativePath: String)

    public var errorDescription: String? {
        switch self {
        case .anepikisXoros(let diathesima, let apaitoumena):
            return "Ανεπαρκής χώρος (\(diathesima) bytes διαθέσιμα, απαιτούνται ≥\(apaitoumena))."
        case .kenoDedomena:
            return "Κενά δεδομένα media — δεν αποθηκεύτηκε τίποτα."
        case .agnostosTypos(let onoma):
            return "Άγνωστος τύπος αρχείου: \(onoma)"
        case .egrafiApetixe(let minima):
            return "Αποτυχία εγγραφής media: \(minima)"
        case .arxeioDenVrethike(let path):
            return "Το media δεν βρέθηκε: \(path)"
        case .unsafeRelativePath(let path):
            return "Μη έγκυρο σχετικό path πολυμέσου: \(path)"
        }
    }
}

/// Καθαρή ταξινόμηση αρχείων → `MediaType` (χωρίς UI / Photos framework).
public enum JournalMediaImporter: Sendable {
    /// Αντιστοιχεί filename / UTType hint σε `MediaType`.
    public static func mediaType(
        giaOnomaArxeiou onoma: String,
        utTypeIdentifier: String? = nil
    ) throws -> MediaType {
        let ext = (onoma as NSString).pathExtension.lowercased()
        let playableVideoExtensions: Set<String> = ["mp4", "mov", "m4v"]
        // AVPlayer does not reliably play these containers on Apple's platforms.
        guard ext != "avi", ext != "mkv" else {
            throw MediaApothikeusiError.agnostosTypos(onomaArxeiou: onoma)
        }

        if let utTypeIdentifier,
           let ut = UTType(utTypeIdentifier) {
            if ut.conforms(to: .image) { return .photo }
            if ut.conforms(to: .movie) || ut.conforms(to: .video) {
                guard playableVideoExtensions.contains(ext) else {
                    throw MediaApothikeusiError.agnostosTypos(onomaArxeiou: onoma)
                }
                return .video
            }
            if ut.conforms(to: .audiovisualContent) && ut.conforms(to: .audio) { return .audio }
            if ut.conforms(to: .audio) { return .audio }
        }

        switch ext {
        case "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tiff", "bmp":
            return .photo
        case "mp4", "mov", "m4v":
            return .video
        case "m4a", "aac", "mp3", "wav", "caf", "aiff":
            return .audio
        case "":
            throw MediaApothikeusiError.agnostosTypos(onomaArxeiou: onoma)
        default:
            throw MediaApothikeusiError.agnostosTypos(onomaArxeiou: onoma)
        }
    }

    /// Προεπιλεγμένο κείμενο καταγραφής για εισαγωγή media χωρίς σημείωση χρήστη.
    public static func proepiloghmenoKeimeno(gia typo: MediaType) -> String {
        switch typo {
        case .photo: return "Εισαγωγή φωτογραφίας από Photos/Files."
        case .video: return "Εισαγωγή βίντεο από Photos/Files."
        case .audio: return "Εισαγωγή ηχητικού από Files."
        case .clip: return "Εισαγωγή clip."
        }
    }
}

// MARK: - P7-T1 Capture → journal (master plan §8)
//
// Contract: capture outcome (transcript/answer + frames/high-res) → REAL journal entry with
// `EntrySource` (.glasses/.voice/.ai), attachments persisted from frame/high-res JPEG bytes,
// dedupe (same capture twice → one entry), και καμία σιωπηλή απώλεια: every failure path is
// a typed error or an honest visible skip — never a fake success. Pinned by
// Tests/R0llingTests/CaptureJournalIntegrationTests.swift (red→green).
//
// Identity/dedupe semantics: a capture is identified by (source, resolved content, SHA-256 of
// each attachment's bytes) — timestamp is deliberately EXCLUDED so a retried identical capture
// dedupes. An existing entry whose media files are missing/unreadable can never be verified as
// identical, so it is never deduped against (a duplicate is visible; a silent loss is not).
// Atomicity at the app level comes from the caller's MediaReferenceMutationGate; this importer
// rolls back any media it saved when the journal commit fails.

/// Capture outcome payload consumed by the journal. Pure value — no storage/UI/DAT types.
/// The "session" side (SessionViewModel transcript / snap) is iOS-guarded; whatever produces
//  a capture outcome maps it onto this contract (AppState.journalCaptureOutcome is the router).
public struct CaptureJournalPayload: Sendable {
    /// Transcript/answer text. Empty is allowed ONLY when at least one media payload exists.
    public let text: String
    /// Capture source — the contract's capture sources are `.glasses`/`.voice`/`.ai`.
    public let source: EntrySource
    /// Frame JPEG bytes (rolling-buffer keyframe / preview stream / capturePhoto). nil = none.
    public let frameJPEG: Data?
    /// High-resolution snap JPEG bytes (captureHighResPhoto). nil = none.
    public let highResJPEG: Data?
    /// Capture time (not save time) — journaled verbatim onto the entry and its attachments.
    public let timestamp: Date

    public init(
        text: String,
        source: EntrySource,
        frameJPEG: Data? = nil,
        highResJPEG: Data? = nil,
        timestamp: Date = Date()
    ) {
        self.text = text
        self.source = source
        self.frameJPEG = frameJPEG
        self.highResJPEG = highResJPEG
        self.timestamp = timestamp
    }
}

/// Typed errors for corrupt capture media — fail-closed, never a fake photo (no silent loss).
public enum CaptureJournalImportError: Error, LocalizedError, Sendable, Equatable {
    /// A non-nil frame payload carried empty bytes.
    case kenoFrame
    /// A non-nil high-res payload carried empty bytes.
    case kenoHighRes
    /// Bytes are not a structurally valid JPEG (missing SOI `FF D8` / EOI `FF D9`).
    case mhEgkyroJPEG

    public var errorDescription: String? {
        switch self {
        case .kenoFrame:
            return "Το frame του capture είναι κενό — δεν αποθηκεύτηκε ως φωτογραφία."
        case .kenoHighRes:
            return "Το high-res snap του capture είναι κενό — δεν αποθηκεύτηκε ως φωτογραφία."
        case .mhEgkyroJPEG:
            return "Τα δεδομένα capture δεν είναι έγκυρο JPEG (λείπει SOI/EOI) — δεν καταγράφηκαν ως φωτογραφία."
        }
    }
}

/// Honest skip reasons — visible outcomes, never silent drops.
public enum CaptureJournalParaleipsisLogos: String, Sendable {
    /// Neither text nor media: there is nothing to journal.
    case kenoPayload
}

/// Typed import outcomes. `.dyploplotypo` and `.paraleipthike` are honest skips (nothing
/// written); `.apothikeftike` carries the committed entry. Errors throw instead (typed).
public enum CaptureJournalApotasma: Sendable {
    case apothikeftike(JournalEntry)
    case dyploplotypo(existingEntryID: UUID)
    case paraleipthike(CaptureJournalParaleipsisLogos)
}

/// Capture → journal importer. Stateless; storage/media seams are injected (testable with the
/// real JSONFileStorageService/MediaStorageService on temp dirs, or fakes).
public enum CaptureJournalImporter {

    /// Imports one capture outcome into the journal.
    /// - Throws: `CaptureJournalImportError` for corrupt media, or any storage/media error
    ///   (media saved before a failed commit is rolled back — no orphans, no silent loss).
    /// - Returns: `.apothikeftike` when committed; `.dyploplotypo`/`.paraleipthike` as honest skips.
    public static func eisageixeStoJournal(
        _ payload: CaptureJournalPayload,
        storage: any JournalStorageProtocol,
        mediaStorage: any MediaStorageProtocol
    ) async throws -> CaptureJournalApotasma {
        let text = payload.text.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Empty payload → honest skip (nothing to journal; nothing written).
        guard !(text.isEmpty && payload.frameJPEG == nil && payload.highResJPEG == nil) else {
            return .paraleipthike(.kenoPayload)
        }

        // 2. Corrupt media → typed error BEFORE anything touches storage (fail-closed).
        if let frame = payload.frameJPEG {
            guard !frame.isEmpty else { throw CaptureJournalImportError.kenoFrame }
            guard Self.einaiDomisiJPEG(frame) else { throw CaptureJournalImportError.mhEgkyroJPEG }
        }
        if let highRes = payload.highResJPEG {
            guard !highRes.isEmpty else { throw CaptureJournalImportError.kenoHighRes }
            guard Self.einaiDomisiJPEG(highRes) else { throw CaptureJournalImportError.mhEgkyroJPEG }
        }

        // 3. Dedupe: identical capture (source + resolved content + attachment byte hashes)
        //    already journaled → honest skip with the existing entry's ID.
        let resolvedContent = text.isEmpty
            ? JournalMediaImporter.proepiloghmenoKeimeno(gia: .photo)
            : text
        let newHashes = [payload.frameJPEG, payload.highResJPEG].compactMap { $0.map(Self.sha256Hex) }
        let newFingerprint = Self.dactylosSkoupi(
            source: payload.source, content: resolvedContent, mediaHashes: newHashes
        )
        let existing = try await storage.getAllEntries()
        for entry in existing where entry.source == payload.source && entry.content == resolvedContent {
            guard let existingFingerprint = await Self.dactylosSkoupiArxikon(
                entry, mediaStorage: mediaStorage
            ) else { continue } // unverifiable media → never dedupe against it
            guard existingFingerprint != newFingerprint else {
                return .dyploplotypo(existingEntryID: entry.id)
            }
        }

        // 4. Persist media + commit the entry; roll back saved media on ANY failure.
        var savedAttachments: [MediaAttachment] = []
        do {
            if let frame = payload.frameJPEG {
                var attachment = try await mediaStorage.saveMediaFile(
                    data: frame,
                    originalFilename: "capture-frame-\(Int(payload.timestamp.timeIntervalSince1970)).jpg",
                    mediaType: .photo
                )
                attachment.captureTimestamp = payload.timestamp
                savedAttachments.append(attachment)
            }
            if let highRes = payload.highResJPEG {
                var attachment = try await mediaStorage.saveMediaFile(
                    data: highRes,
                    originalFilename: "capture-highres-\(Int(payload.timestamp.timeIntervalSince1970)).jpg",
                    mediaType: .photo
                )
                attachment.captureTimestamp = payload.timestamp
                savedAttachments.append(attachment)
            }
            let entry = JournalEntry(
                timestamp: payload.timestamp,
                content: resolvedContent,
                source: payload.source,
                attachments: savedAttachments
            )
            try await storage.saveEntry(entry)
            return .apothikeftike(entry)
        } catch {
            // No silent loss: remove media saved for a failed/partial commit, then rethrow.
            // (If cleanup itself fails, the files remain as orphans recoverable by the
            // existing orphan-media cleanup — the original error is never swallowed.)
            for attachment in savedAttachments {
                try? await mediaStorage.deleteMediaFile(relativePath: attachment.relativePath)
            }
            throw error
        }
    }

    /// Structural JPEG gate: SOI `FF D8` at the start, EOI `FF D9` at the end (P3-T2 oracle
    /// precedent). Catches empty/garbage/non-JPEG containers; does NOT attempt full decode.
    static func einaiDomisiJPEG(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        return data[data.startIndex] == 0xFF
            && data[data.startIndex + 1] == 0xD8
            && data[data.index(before: data.endIndex)] == 0xD9
            && data[data.index(before: data.index(before: data.endIndex))] == 0xFF
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Canonical capture fingerprint: SHA-256 over the concatenation of fixed-length hex
    /// digests (source, content, sorted attachment byte hashes) — unambiguous, order-free.
    private static func dactylosSkoupi(
        source: EntrySource,
        content: String,
        mediaHashes: [String]
    ) -> String {
        let parts = [
            sha256Hex(Data(source.rawValue.utf8)),
            sha256Hex(Data(content.utf8)),
        ] + mediaHashes.sorted()
        return sha256Hex(Data(parts.joined().utf8))
    }

    /// Fingerprint of an existing entry, or nil when any attachment file is missing/
    /// unreadable (unverifiable → the caller must not dedupe against it).
    private static func dactylosSkoupiArxikon(
        _ entry: JournalEntry,
        mediaStorage: any MediaStorageProtocol
    ) async -> String? {
        var hashes: [String] = []
        for attachment in entry.attachments {
            guard let url = try? mediaStorage.getMediaFileURL(relativePath: attachment.relativePath),
                  let bytes = try? Data(contentsOf: url) else {
                return nil
            }
            hashes.append(sha256Hex(bytes))
        }
        return dactylosSkoupi(source: entry.source, content: entry.content, mediaHashes: hashes)
    }
}
