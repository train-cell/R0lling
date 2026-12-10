import XCTest
@testable import R0lling

// P7-T3 vision notes / nutrition tests (master plan §8): «Snap → estimate → save ·
// καμία μυθοπλασία όταν λείπει το model (error state)».
//
// Seam under test: the vision-model estimation seam in MealNutritionVisionLogger.swift
// (`estimateMealFromSnap` + `VisionMealEstimating` + `VisionNutritionError`) against the
// REAL JSONFileStorageService + MediaStorageService on temp directories, plus the P7-T1
// `CaptureJournalImporter` for save/dedupe/attachment semantics (same pattern as
// CaptureJournalIntegrationTests). AppState.logMealFromVisionSnap is a thin router over
// this tested seam (error state/toasts follow the journalCaptureOutcome pattern); it is
// verified by the sim build + guards + the G4 probe, not by macOS instantiation — AppState
// hosts iOS-only services (P7-T1 precedent).
//
// Dispatch test map:
//   (a) snap → estimate → save round trip with fake vision model output (EntrySource + attachment)
//   (b) model MISSING/unavailable → typed error state, NO fabricated estimate saved (instinct 72)
//   (c) malformed model output → typed error, honest skip
//   (d) dedupe/attachment semantics consistent with P7-T1 (same capture twice → one entry)

// MARK: - Fixtures (synthetic only — R7: no secrets, no real captures)

/// Minimal STRUCTURALLY valid JPEG (SOI `FF D8` … EOI `FF D9`) with a distinguishable marker —
/// identical pattern to the P7-T1 capture fixtures; the importer's gate is structural (SOI+EOI).
private func fakeSnapJPEG(marker: UInt8) -> Data {
    var bytes: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04]
    bytes.append(contentsOf: [marker, marker, marker, marker])
    bytes += [0xFF, 0xD9]
    return Data(bytes)
}

// MARK: - Fake vision model (dispatch item a: "fake vision model output")

private struct FakeVisionMealEstimator: VisionMealEstimating {
    enum Behavior {
        case returns(VisionMealEstimate)
        case throwsError(Error)
    }

    let behavior: Behavior

    func estimateMeal(imageJPEG: Data) async throws -> VisionMealEstimate {
        switch behavior {
        case .returns(let estimate): return estimate
        case .throwsError(let error): throw error
        }
    }
}

/// Fake structured model output — one item, no mealType (inference exercised).
private func greekSaladEstimate() -> VisionMealEstimate {
    VisionMealEstimate(
        items: [
            VisionMealItem(
                name: "Χωριάτικη Σαλάτα",
                estimatedGrams: 250,
                calories: 280,
                proteinGrams: 6,
                carbsGrams: 12,
                fatGrams: 22
            )
        ],
        mealType: nil
    )
}

// MARK: - Tests

final class VisionNotesNutritionTests: XCTestCase {

    private var tempDirectory: URL!
    private var storage: JSONFileStorageService!
    private var mediaStorage: MediaStorageService!
    private let logger = MealNutritionVisionLogger()

    override func setUp() async throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VisionNotesNutritionTest_\(UUID().uuidString)", isDirectory: true)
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

    // MARK: (a) snap → estimate → save round trip

    func testSnapEstimateSaveRoundTripWithFakeVisionModel() async throws {
        let snap = fakeSnapJPEG(marker: 0x21)
        let estimator = FakeVisionMealEstimator(behavior: .returns(greekSaladEstimate()))
        let captureTime = Date(timeIntervalSince1970: 1_800_000_000)

        // Estimate from the real snap bytes via the fake model.
        let snapshot = try await logger.estimateMealFromSnap(
            imageJPEG: snap,
            estimator: estimator,
            hourOfDay: 13
        )
        XCTAssertEqual(snapshot.mealType, .lunch) // inferred from hour when the model is silent
        XCTAssertEqual(snapshot.items.count, 1)
        XCTAssertEqual(snapshot.totalCalories, 280, accuracy: 0.001)

        // Honest disclosure markdown (vision-model label, not the OCR heuristic claim).
        let markdown = logger.formatVisionObsidianMarkdown(snapshot: snapshot)
        XCTAssertTrue(markdown.contains("280 kcal"))
        XCTAssertTrue(markdown.contains("δεν μετρήθηκαν"))

        // Save through the P7-T1 importer (EntrySource + attachment + dedupe semantics).
        let payload = CaptureJournalPayload(
            text: markdown,
            source: .ai,
            highResJPEG: snap,
            timestamp: captureTime
        )
        let outcome = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: storage, mediaStorage: mediaStorage
        )
        guard case let .apothikeftike(entry) = outcome else {
            XCTFail("expected .apothikeftike, got \(outcome)")
            return
        }
        XCTAssertEqual(entry.source, .ai)
        // The P7-T1 importer trims payload text (JournalMediaImporter.swift:180) — content is
        // stored verbatim modulo that documented trim.
        XCTAssertEqual(entry.content, markdown.trimmingCharacters(in: .whitespacesAndNewlines))
        XCTAssertEqual(entry.timestamp, captureTime)
        XCTAssertEqual(entry.attachments.count, 1)
        let attachment = try XCTUnwrap(entry.attachments.first)
        XCTAssertEqual(attachment.mediaType, .photo)
        XCTAssertEqual(attachment.byteSize, Int64(snap.count))
        XCTAssertEqual(attachment.captureTimestamp, captureTime)

        // On-disk read-back: the entry and the attachment bytes survive.
        let all = try await storage.getAllEntries()
        XCTAssertEqual(all.count, 1)
        let url = try XCTUnwrap(mediaStorage.getMediaFileURL(relativePath: attachment.relativePath))
        let bytes = try Data(contentsOf: url)
        XCTAssertEqual(bytes, snap)
    }

    func testVisionEstimateRespectsModelMealType() async throws {
        let snap = fakeSnapJPEG(marker: 0x25)
        let estimate = VisionMealEstimate(
            items: [
                VisionMealItem(name: "Σνακ", estimatedGrams: 30, calories: 120, proteinGrams: 3, carbsGrams: 15, fatGrams: 5)
            ],
            mealType: .dinner // model is explicit — hour must NOT override it
        )
        let snapshot = try await logger.estimateMealFromSnap(
            imageJPEG: snap,
            estimator: FakeVisionMealEstimator(behavior: .returns(estimate)),
            hourOfDay: 8 // breakfast hours — model wins
        )
        XCTAssertEqual(snapshot.mealType, .dinner)
    }

    // MARK: (b) model MISSING → typed error state, NO fabricated estimate (instinct 72)

    func testModelMissingThrowsTypedErrorAndSavesNothing() async throws {
        let snap = fakeSnapJPEG(marker: 0x22)

        // nil estimator = no vision model wired → typed error BEFORE anything is produced.
        do {
            _ = try await logger.estimateMealFromSnap(imageJPEG: snap, estimator: nil)
            XCTFail("expected .modelMissing for a missing model")
        } catch let error as VisionNutritionError {
            XCTAssertEqual(error, .modelMissing)
        }

        // A model that reports itself missing → the same typed error propagates.
        do {
            _ = try await logger.estimateMealFromSnap(
                imageJPEG: snap,
                estimator: FakeVisionMealEstimator(behavior: .throwsError(VisionNutritionError.modelMissing))
            )
            XCTFail("expected .modelMissing to propagate")
        } catch let error as VisionNutritionError {
            XCTAssertEqual(error, .modelMissing)
        }

        // No fabrication: nothing reached the journal — no fake meal entry exists.
        let all = try await storage.getAllEntries()
        XCTAssertTrue(all.isEmpty, "a missing model must never produce a saved estimate")
    }

    // MARK: (c) malformed model output → typed error, honest skip

    func testMalformedModelOutputThrowsTypedErrorAndSavesNothing() async throws {
        let snap = fakeSnapJPEG(marker: 0x23)

        // Empty item list → malformed output.
        do {
            _ = try await logger.estimateMealFromSnap(
                imageJPEG: snap,
                estimator: FakeVisionMealEstimator(
                    behavior: .returns(VisionMealEstimate(items: [], mealType: nil))
                )
            )
            XCTFail("expected malformed-output error for empty items")
        } catch let error as VisionNutritionError {
            XCTAssertEqual(error, .mhEpistrefanProionta)
        }

        // Blank item name → malformed output.
        do {
            let blank = VisionMealEstimate(
                items: [VisionMealItem(name: "  ", estimatedGrams: 100, calories: 50, proteinGrams: 1, carbsGrams: 1, fatGrams: 1)],
                mealType: nil
            )
            _ = try await logger.estimateMealFromSnap(
                imageJPEG: snap,
                estimator: FakeVisionMealEstimator(behavior: .returns(blank))
            )
            XCTFail("expected malformed-output error for a blank name")
        } catch let error as VisionNutritionError {
            XCTAssertEqual(error, .mhEpistrefanProionta)
        }

        // Negative calories → invalid values.
        do {
            let negative = VisionMealEstimate(
                items: [VisionMealItem(name: "X", estimatedGrams: 100, calories: -5, proteinGrams: 1, carbsGrams: 1, fatGrams: 1)],
                mealType: nil
            )
            _ = try await logger.estimateMealFromSnap(
                imageJPEG: snap,
                estimator: FakeVisionMealEstimator(behavior: .returns(negative))
            )
            XCTFail("expected invalid-values error for negative calories")
        } catch let error as VisionNutritionError {
            XCTAssertEqual(error, .arnhtikesTimes)
        }

        // NaN grams → invalid values (not merely negative).
        do {
            let nan = VisionMealEstimate(
                items: [VisionMealItem(name: "X", estimatedGrams: .nan, calories: 50, proteinGrams: 1, carbsGrams: 1, fatGrams: 1)],
                mealType: nil
            )
            _ = try await logger.estimateMealFromSnap(
                imageJPEG: snap,
                estimator: FakeVisionMealEstimator(behavior: .returns(nan))
            )
            XCTFail("expected invalid-values error for NaN grams")
        } catch let error as VisionNutritionError {
            XCTAssertEqual(error, .arnhtikesTimes)
        }

        // Empty snap bytes → typed error before the model is even consulted.
        do {
            _ = try await logger.estimateMealFromSnap(
                imageJPEG: Data(),
                estimator: FakeVisionMealEstimator(behavior: .returns(greekSaladEstimate()))
            )
            XCTFail("expected kenoEikona for empty image bytes")
        } catch let error as VisionNutritionError {
            XCTAssertEqual(error, .kenoEikona)
        }

        // Honest skip: none of the malformed attempts wrote anything.
        let all = try await storage.getAllEntries()
        XCTAssertTrue(all.isEmpty, "malformed model output must never reach the journal")
    }

    // MARK: (d) dedupe/attachment semantics consistent with P7-T1

    func testSameSnapTwiceDedupesToOneEntry() async throws {
        let snap = fakeSnapJPEG(marker: 0x24)
        let markdown = "### 🥗 Ενδεικτική εκτίμηση γεύματος (Μεσημεριανό)\n- test"
        let payload = CaptureJournalPayload(
            text: markdown,
            source: .ai,
            highResJPEG: snap,
            timestamp: Date(timeIntervalSince1970: 1_800_000_111)
        )

        let first = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: storage, mediaStorage: mediaStorage
        )
        guard case let .apothikeftike(entry) = first else {
            XCTFail("expected .apothikeftike on first save, got \(first)")
            return
        }

        // Same capture twice → one entry (P7-T1 identity: source + content + media hash).
        let second = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: storage, mediaStorage: mediaStorage
        )
        guard case let .dyploplotypo(existingID) = second else {
            XCTFail("expected .dyploplotypo on identical re-save, got \(second)")
            return
        }
        XCTAssertEqual(existingID, entry.id)

        let all = try await storage.getAllEntries()
        XCTAssertEqual(all.count, 1)
    }
}