import XCTest
@testable import R0lling

// P7-T1 capture→journal integration tests (master plan §8: "Red: save/dedupe/attachment/
// corrupt-input tests. Green."). Contract: capture outcome (transcript/answer + frames/
// high-res) → REAL journal entry with `EntrySource` (.glasses/.voice/.ai), attachments
// persisted from frame/high-res JPEG bytes, dedupe (same capture twice → one entry), and
// καμία σιωπηλή απώλεια — every failure path is a typed error or an honest visible skip,
// never a fake success.
//
// The seam under test is `CaptureJournalImporter` (Sources/R0lling/Persistence/
// JournalMediaImporter.swift) against the REAL JSONFileStorageService + MediaStorageService
// on temp directories (same pattern as JournalStorageTests/MediaStorageTests). The
// "session" side of the round trip is a fake outcome producer: the live session types
// (SessionViewModel / CaptureAssistantSessioning) are iOS+MWDAT-guarded and cannot run on
// the macOS test host — the payload contract is what the journal consumes, so the fake
// exercises exactly that boundary. AppState.journalCaptureOutcome is a thin router over
// this tested seam (refresh/toast/Obsidian follow the existing addNote pattern); it is
// verified by the sim build + guards + G4 file-level proof, not by macOS instantiation.

// MARK: - Fixtures

/// Minimal STRUCTURALLY valid JPEG (SOI `FF D8` … EOI `FF D9`) carrying a distinguishable
/// marker payload. The importer's corrupt-input gate is structural (SOI+EOI), matching the
/// P3-T2 JPEG oracle precedent; these fixtures are not required to be decodable images.
private func fakeCaptureJPEG(marker: UInt8) -> Data {
    var bytes: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04]
    bytes.append(contentsOf: [marker, marker, marker, marker])
    bytes += [0xFF, 0xD9]
    return Data(bytes)
}

/// PNG magic + padding — a valid image container that is NOT JPEG. Must be rejected by the
/// capture importer's JPEG gate (negative control proving the check has teeth).
private func pngMagicBytes() -> Data {
    Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 0x42, count: 24)
}

// MARK: - Fakes (session side + failing storage)

/// Fake capture-session outcome producer. Stands in for the iOS-guarded session surface
/// (SessionViewModel transcript / CaptureAssistantSessioning snap): it produces the payload
/// contract the journal consumes. No DAT, no UIKit — macOS-testable by construction.
private struct FakeCaptureSession {
    let transcript: String
    let frameJPEG: Data?
    let highResJPEG: Data?

    func outcome(source: EntrySource, timestamp: Date = Date()) -> CaptureJournalPayload {
        CaptureJournalPayload(
            text: transcript,
            source: source,
            frameJPEG: frameJPEG,
            highResJPEG: highResJPEG,
            timestamp: timestamp
        )
    }
}

/// Journal storage whose saveEntry always fails — proves the importer rolls back media it
/// already saved instead of leaving orphans behind a failed commit (no silent loss).
private final class FailingSaveJournalStorage: JournalStorageProtocol {
    struct SaveFailed: Error {}
    private let inner: JSONFileStorageService

    init(inner: JSONFileStorageService) { self.inner = inner }

    func saveEntry(_ entry: JournalEntry) async throws { throw SaveFailed() }
    func getEntry(id: UUID) async throws -> JournalEntry? { try await inner.getEntry(id: id) }
    func getEntriesForDate(_ date: Date) async throws -> [JournalEntry] { try await inner.getEntriesForDate(date) }
    func getAllEntries() async throws -> [JournalEntry] { try await inner.getAllEntries() }
    func searchEntries(query: String, tag: String?, source: EntrySource?) async throws -> [JournalEntry] {
        try await inner.searchEntries(query: query, tag: tag, source: source)
    }
    func getDatesWithEntries() async throws -> Set<String> { try await inner.getDatesWithEntries() }
    func deleteEntry(id: UUID) async throws { try await inner.deleteEntry(id: id) }
    func insertEntriesIfAbsentAtomically(_ entries: [JournalEntry]) async throws -> Set<UUID> {
        try await inner.insertEntriesIfAbsentAtomically(entries)
    }
}

// MARK: - Integration tests

final class CaptureJournalIntegrationTests: XCTestCase {

    private var tempDirectory: URL!
    private var storage: JSONFileStorageService!
    private var mediaStorage: MediaStorageService!

    override func setUp() async throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CaptureJournalTest_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        storage = JSONFileStorageService(
            storageURL: tempDirectory.appendingPathComponent("journal.json")
        )
        mediaStorage = MediaStorageService(
            baseDirectory: tempDirectory.appendingPathComponent("Media"),
            paradekampseElegxoXorou: true
        )
    }

    override func tearDown() async throws {
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
    }

    // MARK: Save — EntrySource .glasses / .voice / .ai with attachments from frames/high-res

    func testSaveGlassesCaptureWithFrameAttachment() async throws {
        let frame = fakeCaptureJPEG(marker: 0x11)
        let payload = FakeCaptureSession(
            transcript: "Δες το πουλί στο παράθυρο.",
            frameJPEG: frame,
            highResJPEG: nil
        ).outcome(source: .glasses)

        let outcome = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: storage, mediaStorage: mediaStorage
        )

        guard case let .apothikeftike(entry) = outcome else {
            return XCTFail("Expected .apothikeftike, got \(outcome)")
        }
        XCTAssertEqual(entry.source, .glasses)
        XCTAssertEqual(entry.content, "Δες το πουλί στο παράθυρο.")
        XCTAssertEqual(entry.attachments.count, 1)
        let attachment = try XCTUnwrap(entry.attachments.first)
        XCTAssertEqual(attachment.mediaType, .photo)

        // File-level proof: the persisted attachment bytes ARE the frame bytes (no fake success).
        let url = try mediaStorage.getMediaFileURL(relativePath: attachment.relativePath)
        XCTAssertEqual(try Data(contentsOf: url), frame)

        let all = try await storage.getAllEntries()
        XCTAssertEqual(all.count, 1)
    }

    func testSaveVoiceCaptureTextOnly() async throws {
        let payload = FakeCaptureSession(
            transcript: "Σημείωση με φωνή χωρίς frame.",
            frameJPEG: nil,
            highResJPEG: nil
        ).outcome(source: .voice)

        let outcome = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: storage, mediaStorage: mediaStorage
        )

        guard case let .apothikeftike(entry) = outcome else {
            return XCTFail("Expected .apothikeftike, got \(outcome)")
        }
        XCTAssertEqual(entry.source, .voice)
        XCTAssertEqual(entry.content, "Σημείωση με φωνή χωρίς frame.")
        XCTAssertTrue(entry.attachments.isEmpty)
    }

    func testSaveAICaptureWithHighResAttachment() async throws {
        let highRes = fakeCaptureJPEG(marker: 0x22)
        let payload = FakeCaptureSession(
            transcript: "AI απάντηση με HD snap.",
            frameJPEG: nil,
            highResJPEG: highRes
        ).outcome(source: .ai)

        let outcome = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: storage, mediaStorage: mediaStorage
        )

        guard case let .apothikeftike(entry) = outcome else {
            return XCTFail("Expected .apothikeftike, got \(outcome)")
        }
        XCTAssertEqual(entry.source, .ai)
        XCTAssertEqual(entry.attachments.count, 1)
        let attachment = try XCTUnwrap(entry.attachments.first)
        XCTAssertEqual(attachment.mediaType, .photo)
        let url = try mediaStorage.getMediaFileURL(relativePath: attachment.relativePath)
        XCTAssertEqual(try Data(contentsOf: url), highRes)
    }

    func testMediaOnlyCaptureUsesDefaultContent() async throws {
        let payload = FakeCaptureSession(
            transcript: "   ",
            frameJPEG: fakeCaptureJPEG(marker: 0x33),
            highResJPEG: nil
        ).outcome(source: .glasses)

        let outcome = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: storage, mediaStorage: mediaStorage
        )

        guard case let .apothikeftike(entry) = outcome else {
            return XCTFail("Expected .apothikeftike, got \(outcome)")
        }
        XCTAssertEqual(entry.content, JournalMediaImporter.proepiloghmenoKeimeno(gia: .photo))
        XCTAssertEqual(entry.attachments.count, 1)
    }

    // MARK: Dedupe — same capture twice → one entry (honest skip, never a silent duplicate)

    func testDedupeSameCaptureTwiceProducesOneEntry() async throws {
        let payload = FakeCaptureSession(
            transcript: "Ίδιο capture δύο φορές.",
            frameJPEG: fakeCaptureJPEG(marker: 0x44),
            highResJPEG: nil
        ).outcome(source: .glasses)

        let first = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: storage, mediaStorage: mediaStorage
        )
        let second = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: storage, mediaStorage: mediaStorage
        )

        guard case .apothikeftike = first else {
            return XCTFail("First import must save, got \(first)")
        }
        guard case let .dyploplotypo(existingEntryID) = second else {
            return XCTFail("Second identical import must dedupe, got \(second)")
        }
        guard case let .apothikeftike(firstEntry) = first else { fatalError() }
        XCTAssertEqual(existingEntryID, firstEntry.id)

        let all = try await storage.getAllEntries()
        XCTAssertEqual(all.count, 1, "Same capture twice must produce exactly one journal entry")
    }

    func testDedupeDifferentFrameBytesAreNotDeduped() async throws {
        let timestamp = Date(timeIntervalSince1970: 1_733_200_000)
        let textOnly = CaptureJournalPayload(
            text: "Ίδιο κείμενο, διαφορετικά frames.",
            source: .voice,
            timestamp: timestamp
        )
        // Same text/source, different frame bytes → a DIFFERENT capture → must NOT dedupe.
        let withFrame = CaptureJournalPayload(
            text: "Ίδιο κείμενο, διαφορετικά frames.",
            source: .voice,
            frameJPEG: fakeCaptureJPEG(marker: 0x55),
            timestamp: timestamp
        )

        let outcomeA = try await CaptureJournalImporter.eisageixeStoJournal(
            textOnly, storage: storage, mediaStorage: mediaStorage
        )
        let outcomeB = try await CaptureJournalImporter.eisageixeStoJournal(
            withFrame, storage: storage, mediaStorage: mediaStorage
        )

        guard case .apothikeftike = outcomeA, case .apothikeftike = outcomeB else {
            return XCTFail("Both distinct captures must save: \(outcomeA) / \(outcomeB)")
        }
        let all = try await storage.getAllEntries()
        XCTAssertEqual(all.count, 2)
    }

    func testDedupeSurvivesStorageRestart() async throws {
        let payload = FakeCaptureSession(
            transcript: "Επανεκκίνηση αποθήκευσης — ίδιο capture.",
            frameJPEG: fakeCaptureJPEG(marker: 0x66),
            highResJPEG: nil
        ).outcome(source: .glasses)

        _ = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: storage, mediaStorage: mediaStorage
        )

        // "Restart": a fresh storage instance over the SAME file must see the persisted entry
        // and dedupe the identical capture (file-level identity, not in-memory state).
        let restartedStorage = JSONFileStorageService(
            storageURL: tempDirectory.appendingPathComponent("journal.json")
        )
        let outcome = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: restartedStorage, mediaStorage: mediaStorage
        )

        guard case .dyploplotypo = outcome else {
            return XCTFail("Dedupe must survive a storage restart, got \(outcome)")
        }
        let all = try await restartedStorage.getAllEntries()
        XCTAssertEqual(all.count, 1)
    }

    // MARK: Corrupt input — typed error or honest skip, never a fake success

    func testEmptyPayloadIsHonestSkip() async throws {
        let payload = CaptureJournalPayload(text: "  ", source: .ai)

        let outcome = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: storage, mediaStorage: mediaStorage
        )

        guard case let .paraleipthike(logos) = outcome else {
            return XCTFail("Empty payload must be an honest skip, got \(outcome)")
        }
        XCTAssertEqual(logos, .kenoPayload)
        let all = try await storage.getAllEntries()
        XCTAssertTrue(all.isEmpty, "Nothing may be journaled for an empty payload")
    }

    func testEmptyFrameThrowsTypedErrorWithoutSaving() async throws {
        let payload = CaptureJournalPayload(
            text: "Frame με κενά bytes.",
            source: .glasses,
            frameJPEG: Data()
        )

        do {
            let outcome = try await CaptureJournalImporter.eisageixeStoJournal(
                payload, storage: storage, mediaStorage: mediaStorage
            )
            XCTFail("Empty frame must throw a typed error, got \(outcome)")
        } catch let error as CaptureJournalImportError {
            XCTAssertEqual(error, .kenoFrame)
        }

        let all = try await storage.getAllEntries()
        XCTAssertTrue(all.isEmpty, "A corrupt capture must not produce a journal entry")
        let photos = tempDirectory.appendingPathComponent("Media/Photos")
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: photos.path)) ?? []
        XCTAssertTrue(contents.isEmpty, "No media file may be written for a rejected capture")
    }

    func testCorruptJPEGThrowsTypedErrorWithoutSaving() async throws {
        let payload = CaptureJournalPayload(
            text: "PNG magic ως JPEG frame.",
            source: .glasses,
            frameJPEG: pngMagicBytes()
        )

        do {
            let outcome = try await CaptureJournalImporter.eisageixeStoJournal(
                payload, storage: storage, mediaStorage: mediaStorage
            )
            XCTFail("Non-JPEG bytes must throw a typed error, got \(outcome)")
        } catch let error as CaptureJournalImportError {
            XCTAssertEqual(error, .mhEgkyroJPEG)
        }

        let all = try await storage.getAllEntries()
        XCTAssertTrue(all.isEmpty)
    }

    func testEntrySaveFailureRollsBackSavedMedia() async throws {
        let failingStorage = FailingSaveJournalStorage(inner: storage)
        let payload = CaptureJournalPayload(
            text: "Το journal commit θα αποτύχει.",
            source: .glasses,
            frameJPEG: fakeCaptureJPEG(marker: 0x77)
        )

        do {
            let outcome = try await CaptureJournalImporter.eisageixeStoJournal(
                payload, storage: failingStorage, mediaStorage: mediaStorage
            )
            XCTFail("Failed commit must rethrow, got \(outcome)")
        } catch is FailingSaveJournalStorage.SaveFailed {
            // Expected: the original storage error surfaces (never swallowed).
        }

        let photos = tempDirectory.appendingPathComponent("Media/Photos")
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: photos.path)) ?? []
        XCTAssertTrue(
            contents.isEmpty,
            "Media saved for a failed journal commit must be rolled back (no orphans): \(contents)"
        )
    }

    // MARK: Session → journal round trip via fakes

    func testSessionToJournalRoundTripViaFakes() async throws {
        // The session side (fake) produces a glasses capture outcome: transcript + frame.
        let frame = fakeCaptureJPEG(marker: 0x88)
        let session = FakeCaptureSession(
            transcript: "Τι βλέπω; — ένα φθινόπωρο δέντρο.",
            frameJPEG: frame,
            highResJPEG: fakeCaptureJPEG(marker: 0x99)
        )
        let timestamp = Date(timeIntervalSince1970: 1_733_200_000)
        let payload = session.outcome(source: .glasses, timestamp: timestamp)

        let outcome = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: storage, mediaStorage: mediaStorage
        )
        guard case let .apothikeftike(entry) = outcome else {
            return XCTFail("Round trip must save, got \(outcome)")
        }

        // The journal side reads the entry back through the storage contract.
        let recovered = try await storage.getEntry(id: entry.id)
        let recoveredEntry = try XCTUnwrap(recovered)
        XCTAssertEqual(recoveredEntry.source, .glasses)
        XCTAssertEqual(recoveredEntry.content, session.transcript)
        XCTAssertEqual(recoveredEntry.timestamp, timestamp)
        XCTAssertEqual(recoveredEntry.attachments.count, 2, "frame + high-res both journaled")

        // File-level round trip: every attachment resolves and its bytes match the session output.
        var savedBytes: [Data] = []
        for attachment in recoveredEntry.attachments {
            let url = try mediaStorage.getMediaFileURL(relativePath: attachment.relativePath)
            savedBytes.append(try Data(contentsOf: url))
        }
        XCTAssertTrue(savedBytes.contains(frame))
        XCTAssertTrue(savedBytes.contains(session.highResJPEG ?? Data()))

        // A second identical session outcome dedupes instead of duplicating the journal.
        let repeatOutcome = try await CaptureJournalImporter.eisageixeStoJournal(
            session.outcome(source: .glasses, timestamp: timestamp),
            storage: storage,
            mediaStorage: mediaStorage
        )
        guard case .dyploplotypo = repeatOutcome else {
            return XCTFail("Identical session outcome must dedupe, got \(repeatOutcome)")
        }
    }
}