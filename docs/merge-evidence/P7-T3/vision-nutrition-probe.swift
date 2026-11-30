// P7-T3 G4 independent probe — standalone executable, NOT XCTest.
// "Snap → estimate → save → terminate → reopen" at the persistence layer: process 1 (`save`)
// runs a FAKE structured vision model through the app's REAL estimation seam +
// JSONFileStorageService/MediaStorageService/CaptureJournalImporter and the process EXITS;
// process 2 (`verify`) — a fresh process with fresh storage instances — reads the files back
// and verifies entry + attachment bytes + post-restart dedupe, then proves the model-missing
// and malformed-output paths save NOTHING after restart (no fabrication). No XCTest harness,
// no @testable (public API only). Run command + output: docs/merge-evidence/P7-T3/g4-independent.log.
//
// Compile (from repo root, after `swift test --scratch-path .build-p7t3`):
//   xcrun swiftc -sdk "$(xcrun --show-sdk-path)" -target arm64-apple-macos14.0 \
//     -I .build-p7t3/out/Products/Debug \
//     docs/merge-evidence/P7-T3/vision-nutrition-probe.swift \
//     .build-p7t3/debug/libR0lling.a .build-p7t3/debug/libRollingCaptureKit.a \
//     -o <tmpdir>/p7t3-vision-nutrition-probe

import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import R0lling

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: probe save|verify <baseDir> [saveEpochSeconds]")
    exit(2)
}
let mode = args[1]
let baseDir = URL(fileURLWithPath: args[2], isDirectory: true)
let saveEpoch: TimeInterval = args.count >= 4 ? (Double(args[3]) ?? 1_733_200_000) : 1_733_200_000

/// Deterministic DECODABLE JPEG fixture (8×8 solid color, ImageIO-encoded) — identical in
/// both processes. Falls back to a structural SOI/EOI fixture if ImageIO encoding ever fails
/// (never a silent empty file). Synthetic only — R7.
func snapFixture() -> Data {
    let width = 8
    let height = 8
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    for i in stride(from: 0, to: pixels.count, by: 4) {
        pixels[i] = 60       // R
        pixels[i + 1] = 140  // G
        pixels[i + 2] = 90   // B
        pixels[i + 3] = 255  // A
    }
    let fallback: Data = {
        var bytes: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04, 0x76, 0x73, 0x74, 0x73]
        bytes += [0xFF, 0xD9]
        return Data(bytes)
    }()
    guard let provider = CGDataProvider(data: Data(bytes: pixels, count: pixels.count) as CFData),
          let image = CGImage(
              width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
              bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
              provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
          ) else {
        return fallback
    }
    let output = CFDataCreateMutable(nil, 0)!
    guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
        return fallback
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { return fallback }
    return output as Data
}

/// Fake structured vision model — stands in for a real meal-estimation model (none is wired
/// in production yet). Deterministic output; no network, no secrets.
struct ProbeFakeVisionModel: VisionMealEstimating {
    func estimateMeal(imageJPEG: Data) async throws -> VisionMealEstimate {
        VisionMealEstimate(
            items: [
                VisionMealItem(
                    name: "Πιλάφι κοτόπουλο",
                    estimatedGrams: 300,
                    calories: 480,
                    proteinGrams: 32,
                    carbsGrams: 55,
                    fatGrams: 12
                )
            ],
            mealType: nil
        )
    }
}

/// Model that reports itself unavailable — drives the model-missing error state.
struct ProbeMissingVisionModel: VisionMealEstimating {
    func estimateMeal(imageJPEG: Data) async throws -> VisionMealEstimate {
        throw VisionNutritionError.modelMissing
    }
}

/// Model that returns malformed output (no items) — drives the honest-skip error state.
struct ProbeMalformedVisionModel: VisionMealEstimating {
    func estimateMeal(imageJPEG: Data) async throws -> VisionMealEstimate {
        VisionMealEstimate(items: [], mealType: nil)
    }
}

let logger = MealNutritionVisionLogger()
let storageURL = baseDir.appendingPathComponent("R0lling/journal_v1.json")
let mediaBase = baseDir.appendingPathComponent("R0lling/Media")

switch mode {
case "save":
    // Process 1: the ONLY writer — snap → estimate → save through the real stack.
    let storage = JSONFileStorageService(storageURL: storageURL)
    let media = MediaStorageService(baseDirectory: mediaBase, paradekampseElegxoXorou: true)
    let snap = snapFixture()
    do {
        let snapshot = try await logger.estimateMealFromSnap(
            imageJPEG: snap,
            estimator: ProbeFakeVisionModel(),
            hourOfDay: 13
        )
        let markdown = logger.formatVisionObsidianMarkdown(snapshot: snapshot)
        let payload = CaptureJournalPayload(
            text: markdown,
            source: .ai,
            highResJPEG: snap,
            timestamp: Date(timeIntervalSince1970: saveEpoch)
        )
        let outcome = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: storage, mediaStorage: media
        )
        guard case let .apothikeftike(entry) = outcome else {
            print("[FAIL] save mode expected .apothikeftike, got \(outcome)")
            exit(1)
        }
        print("[SAVE] entry id=\(entry.id.uuidString) source=\(entry.source.rawValue) attachments=\(entry.attachments.count)")
        print("[SAVE] mealType=\(snapshot.mealType.rawValue) totalCalories=\(Int(snapshot.totalCalories))")
        print("[SAVE] attachment relativePath=\(entry.attachments.first?.relativePath ?? "none")")
        print("[SAVE] journal file=\(storageURL.path)")
        exit(0)
    } catch {
        print("[FAIL] save threw: \(error)")
        exit(1)
    }

case "verify":
    // Process 2: fresh instances — reads ONLY what survived on disk (the "reopen").
    let storage = JSONFileStorageService(storageURL: storageURL)
    let media = MediaStorageService(baseDirectory: mediaBase, paradekampseElegxoXorou: true)
    var failures = 0
    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        print(ok ? "[PASS] \(name)" : "[FAIL] \(name) \(detail)")
        if !ok { failures += 1 }
    }
    do {
        let all = try await storage.getAllEntries()
        check("exactly one entry recovered after terminate", all.count == 1, "count=\(all.count)")
        guard let entry = all.first else {
            print("PROBE RESULT: \(failures) FAILURES")
            exit(1)
        }
        check("entry source is .ai", entry.source == .ai, "source=\(entry.source.rawValue)")
        check("entry content carries the vision estimate", entry.content.contains("480 kcal") && entry.content.contains("δεν μετρήθηκαν"), "content=\(entry.content.prefix(80))")
        check("one photo attachment", entry.attachments.count == 1 && entry.attachments.first?.mediaType == .photo)
        if let attachment = entry.attachments.first,
           let url = try? media.getMediaFileURL(relativePath: attachment.relativePath),
           let bytes = try? Data(contentsOf: url) {
            check("attachment file bytes == snap bytes", bytes == snapFixture(), "bytes=\(bytes.count)")
        } else {
            check("attachment file resolves + reads", false)
        }

        // Post-restart dedupe: re-importing the identical capture must skip (file-level identity).
        let markdown = entry.content
        let payload = CaptureJournalPayload(
            text: markdown,
            source: .ai,
            highResJPEG: snapFixture(),
            timestamp: Date(timeIntervalSince1970: saveEpoch)
        )
        let outcome = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: storage, mediaStorage: media
        )
        if case .dyploplotypo = outcome {
            check("identical snap dedupes after restart", true)
        } else {
            check("identical snap dedupes after restart", false, "outcome=\(outcome)")
        }

        // Model-missing path after restart: typed error state, NOTHING new saved (no fabrication).
        do {
            _ = try await logger.estimateMealFromSnap(imageJPEG: snapFixture(), estimator: nil)
            check("nil model throws .modelMissing", false, "no error thrown")
        } catch let error as VisionNutritionError {
            check("nil model throws .modelMissing", error == .modelMissing, "error=\(error)")
        }
        do {
            _ = try await logger.estimateMealFromSnap(imageJPEG: snapFixture(), estimator: ProbeMissingVisionModel())
            check("missing model throws .modelMissing", false, "no error thrown")
        } catch let error as VisionNutritionError {
            check("missing model throws .modelMissing", error == .modelMissing, "error=\(error)")
        }

        // Malformed-output path after restart: typed error, honest skip.
        do {
            _ = try await logger.estimateMealFromSnap(imageJPEG: snapFixture(), estimator: ProbeMalformedVisionModel())
            check("malformed model throws .mhEpistrefanProionta", false, "no error thrown")
        } catch let error as VisionNutritionError {
            check("malformed model throws .mhEpistrefanProionta", error == .mhEpistrefanProionta, "error=\(error)")
        }

        let finalCount = (try? await storage.getAllEntries().count) ?? -1
        check("still exactly one entry after dedupe + error paths", finalCount == 1, "count=\(finalCount)")
    } catch {
        check("verify completed without error", false, "\(error)")
    }
    print(failures == 0 ? "PROBE RESULT: ALL PASS" : "PROBE RESULT: \(failures) FAILURES")
    exit(failures == 0 ? 0 : 1)

default:
    print("unknown mode \(mode)")
    exit(2)
}