// P7-T1 G4(a) independent probe — standalone executable, NOT XCTest.
// "Save → terminate → reopen → entry recovered" at the persistence layer: process 1 (`save`)
// writes a capture entry through the app's REAL JSONFileStorageService + MediaStorageService +
// CaptureJournalImporter code paths and the process EXITS; process 2 (`verify`) — a fresh
// process with fresh storage instances — reads the files back and verifies entry + attachment
// bytes + post-restart dedupe. No XCTest harness, no @testable (public API only).
// Run command + output: docs/merge-evidence/P7-T1/g4-independent.log.
//
// Compile (from repo root, after `swift test --scratch-path .build-p7t1`):
//   xcrun swiftc -sdk "$(xcrun --show-sdk-path)" -target arm64-apple-macos14.0 \
//     -I .build-p7t1/out/Products/Debug \
//     docs/merge-evidence/P7-T1/capture-journal-persistence-probe.swift \
//     .build-p7t1/debug/libR0lling.a .build-p7t1/debug/libRollingCaptureKit.a \
//     -o <tmpdir>/p7t1-capture-journal-probe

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
// Optional capture-time override (G4b seeds a TODAY-dated entry so the journal tab renders it).
let saveEpoch: TimeInterval = args.count >= 4 ? (Double(args[3]) ?? 1_733_200_000) : 1_733_200_000

/// Deterministic DECODABLE JPEG fixture (8×8 solid color, ImageIO-encoded) — identical in
/// both processes. G4b seeds this into the simulator container so the journal UI renders a
/// real thumbnail (LOCAL FILE) instead of an honest decode-failure state. Falls back to a
/// structural SOI/EOI fixture if ImageIO encoding ever fails (never a silent empty file).
func frameFixture() -> Data {
    let width = 8
    let height = 8
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    for i in stride(from: 0, to: pixels.count, by: 4) {
        pixels[i] = 200      // R
        pixels[i + 1] = 80   // G
        pixels[i + 2] = 40   // B
        pixels[i + 3] = 255  // A
    }
    let fallback: Data = {
        var bytes: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04, 0x77, 0x77, 0x77, 0x77]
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

let captureText = "G4 probe capture — φθινόπωρο δέντρο."
let storageURL = baseDir.appendingPathComponent("R0lling/journal_v1.json")
let mediaBase = baseDir.appendingPathComponent("R0lling/Media")

switch mode {
case "save":
    // Process 1: the ONLY writer. Uses the exact production persistence stack.
    let storage = JSONFileStorageService(storageURL: storageURL)
    let media = MediaStorageService(baseDirectory: mediaBase, paradekampseElegxoXorou: true)
    let payload = CaptureJournalPayload(
        text: captureText,
        source: .glasses,
        frameJPEG: frameFixture(),
        timestamp: Date(timeIntervalSince1970: saveEpoch)
    )
    do {
        let outcome = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: storage, mediaStorage: media
        )
        guard case let .apothikeftike(entry) = outcome else {
            print("[FAIL] save mode expected .apothikeftike, got \(outcome)")
            exit(1)
        }
        print("[SAVE] entry id=\(entry.id.uuidString) source=\(entry.source.rawValue) attachments=\(entry.attachments.count)")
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
        check("entry source is .glasses", entry.source == .glasses, "source=\(entry.source.rawValue)")
        check("entry content recovered verbatim", entry.content == captureText, "content=\(entry.content)")
        check("one photo attachment", entry.attachments.count == 1 && entry.attachments.first?.mediaType == .photo)
        if let attachment = entry.attachments.first,
           let url = try? media.getMediaFileURL(relativePath: attachment.relativePath),
           let bytes = try? Data(contentsOf: url) {
            check("attachment file bytes == capture frame bytes", bytes == frameFixture(), "bytes=\(bytes.count)")
        } else {
            check("attachment file resolves + reads", false)
        }

        // Post-restart dedupe: re-importing the identical capture must skip (file-level identity).
        let payload = CaptureJournalPayload(
            text: captureText,
            source: .glasses,
            frameJPEG: frameFixture(),
            timestamp: Date(timeIntervalSince1970: saveEpoch)
        )
        let outcome = try await CaptureJournalImporter.eisageixeStoJournal(
            payload, storage: storage, mediaStorage: media
        )
        if case .dyploplotypo = outcome {
            check("identical capture dedupes after restart", true)
        } else {
            check("identical capture dedupes after restart", false, "outcome=\(outcome)")
        }
        let finalCount = (try? await storage.getAllEntries().count) ?? -1
        check("still exactly one entry after dedupe attempt", finalCount == 1, "count=\(finalCount)")
    } catch {
        check("verify completed without error", false, "\(error)")
    }
    print(failures == 0 ? "PROBE RESULT: ALL PASS" : "PROBE RESULT: \(failures) FAILURES")
    exit(failures == 0 ? 0 : 1)

default:
    print("unknown mode \(mode)")
    exit(2)
}