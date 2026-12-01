// P10-T2 fault-injection probe — persistence failure paths (public API only, no XCTest).
// Scenarios covered: corrupted journal JSON · disk full · permission denied.
// Owning code (read before writing this probe, R9):
//   - JSONFileStorageService.ensureLoaded (Sources/R0lling/Persistence/JSONFileStorageService.swift:45-78):
//     corrupt/unparseable file → NSError(domain "R0lling.Journal", code 2) — writes BLOCKED, file untouched.
//     Bad schemaVersion / duplicate IDs → code 1. Oversize → code 4 (flush guard).
//   - MediaStorageService.saveMediaFile (:68-117): free-space precheck via injectable
//     availableFreeDiskSpaceProvider → MediaApothikeusiError.anepikisXoros (typed);
//     write failure → .egrafiApetixe (typed). ELAXISTOS_ELEUTHEROS_XOROS_BYTES = 50 MiB floor.
// Synthetic fixtures only (R7). Run: see docs/merge-evidence/P10-T2/g3-regression.log.
//
// Compile (after `swift build --scratch-path .build-p10t2`):
//   xcrun swiftc -sdk "$(xcrun --show-sdk-path)" -target arm64-apple-macos14.0 \
//     -I .build-p10t2/out/Products/Debug \
//     docs/merge-evidence/P10-T2/p10t2-persistence-faults.swift \
//     .build-p10t2/debug/libR0lling.a .build-p10t2/debug/libRollingCaptureKit.a \
//     -o <tmpdir>/p10t2-persistence

import Foundation
import R0lling

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: String = "") {
    if ok {
        print("[PASS] \(label)")
    } else {
        failures += 1
        print("[FAIL] \(label)\(detail.isEmpty ? "" : " — \(detail)")")
    }
}

let work = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory() + "p10t2-persistence", isDirectory: true)
try? FileManager.default.removeItem(at: work)
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

func makeEntry(content: String = "probe entry") -> JournalEntry {
    JournalEntry(timestamp: Date(timeIntervalSince1970: 1_765_286_409), content: content, source: .manual)
}

// MARK: - Scenario 11a: corrupted journal JSON (garbage bytes) → fail-closed, file untouched

do {
    let dir = work.appendingPathComponent("corrupt-journal", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let journalURL = dir.appendingPathComponent("journal.json")
    let garbage = Data("{this is NOT valid json !!!".utf8)
    try garbage.write(to: journalURL)

    let storage = JSONFileStorageService(storageURL: journalURL)
    var caught: NSError?
    do {
        try await storage.saveEntry(makeEntry())
    } catch let error as NSError {
        caught = error
    }
    check("corrupt journal: saveEntry throws typed error", caught != nil, "no error thrown")
    check("corrupt journal: domain R0lling.Journal", caught?.domain == "R0lling.Journal", "got \(caught?.domain ?? "nil")")
    check("corrupt journal: code 2 (load blocked, data protected)", caught?.code == 2, "got \(caught?.code ?? -1)")
    let afterBytes = (try? Data(contentsOf: journalURL)) ?? Data()
    check("corrupt journal: file bytes UNCHANGED (no overwrite)", afterBytes == garbage, "file was modified")
    // Reads are blocked too — no partial/empty journal served as truth.
    var readCaught: NSError?
    do { _ = try await storage.getAllEntries() } catch let e as NSError { readCaught = e }
    check("corrupt journal: getAllEntries also blocked (typed)", readCaught?.domain == "R0lling.Journal" && readCaught?.code == 2, "got \(String(describing: readCaught))")
}

// MARK: - Scenario 11b: valid JSON but unsupported schemaVersion → code 1, file untouched

do {
    let dir = work.appendingPathComponent("bad-schema", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let journalURL = dir.appendingPathComponent("journal.json")
    let badSchema = Data(#"{"schemaVersion":99,"appVersion":"x","lastUpdated":"2026-01-01T00:00:00Z","entries":[]}"#.utf8)
    try badSchema.write(to: journalURL)

    let storage = JSONFileStorageService(storageURL: journalURL)
    var caught: NSError?
    do { _ = try await storage.getAllEntries() } catch let e as NSError { caught = e }
    // Actual shape (read from ensureLoaded :54-77): the code-1 schema throw happens INSIDE the
    // do-block, so the outer catch rewraps it as code 2 (load blocked) with code 1 as
    // NSUnderlyingError. Fail-closed either way — writes blocked, file untouched.
    let underlying = caught?.userInfo[NSUnderlyingErrorKey] as? NSError
    check("bad schema: typed load-blocked (code 2) wrapping schema error (underlying code 1)",
          caught?.domain == "R0lling.Journal" && caught?.code == 2 && underlying?.code == 1,
          "got \(String(describing: caught))")
    let afterBytes = (try? Data(contentsOf: journalURL)) ?? Data()
    check("bad schema: file UNCHANGED", afterBytes == badSchema, "file was modified")
}

// MARK: - Scenario 4: disk full → typed anepikisXoros, no file written

do {
    let dir = work.appendingPathComponent("disk-full", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    // Simulated volume with 1 KiB free (host disk is not touched — injectable provider seam).
    let media = MediaStorageService(
        baseDirectory: dir.appendingPathComponent("Media", isDirectory: true),
        paradekampseElegxoXorou: false,
        availableFreeDiskSpaceProvider: { 1024 }
    )
    let payload = Data(repeating: 0x41, count: 1_000_000) // 1 MB
    var caught: MediaApothikeusiError?
    do {
        _ = try await media.saveMediaFile(data: payload, originalFilename: "big.jpg", mediaType: .photo)
    } catch let e as MediaApothikeusiError {
        caught = e
    }
    if case .anepikisXoros(let diathesima, let apaitoumena)? = caught {
        check("disk full: typed anepikisXoros", true)
        check("disk full: reports diathesima=1024", diathesima == 1024, "got \(diathesima)")
        check("disk full: required ≥ payload + 50MiB floor", apaitoumena >= 1_000_000 + 50 * 1024 * 1024, "got \(apaitoumena)")
    } else {
        check("disk full: typed anepikisXoros", false, "got \(String(describing: caught))")
    }
    // No partial media file left behind.
    let photosDir = dir.appendingPathComponent("Media/Photos", isDirectory: true)
    let files = (try? FileManager.default.contentsOfDirectory(atPath: photosDir.path)) ?? []
    check("disk full: no partial file written", files.filter { !$0.hasPrefix(".") }.isEmpty, "found \(files)")
}

// MARK: - Scenario 5a: permission denied (read-only base) → typed throw, nothing written

do {
    let roRoot = work.appendingPathComponent("ro-root", isDirectory: true)
    try FileManager.default.createDirectory(at: roRoot, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: roRoot.path) // r-x
    let media = MediaStorageService(
        baseDirectory: roRoot.appendingPathComponent("Media", isDirectory: true),
        paradekampseElegxoXorou: true // skip space check; we want the WRITE failure path
    )
    var caughtError: Error?
    do {
        _ = try await media.saveMediaFile(data: Data([0xFF, 0xD8, 0xFF, 0xD9]), originalFilename: "x.jpg", mediaType: .photo)
    } catch {
        caughtError = error
    }
    check("permission denied (ro base): throws, no crash", caughtError != nil, "no error thrown")
    let ns = caughtError as NSError?
    check("permission denied: typed NSCocoaErrorDomain/POSIX error", ns?.domain == NSCocoaErrorDomain || ns?.domain == NSPOSIXErrorDomain, "got \(ns?.domain ?? "nil") code \(ns?.code ?? -1)")
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: roRoot.path) // restore for cleanup
}

// MARK: - Scenario 5b: permission denied (read-only media dir) → wrapped egrafiApetixe

do {
    let dir = work.appendingPathComponent("ro-media", isDirectory: true)
    let photosDir = dir.appendingPathComponent("Media/Photos", isDirectory: true)
    try FileManager.default.createDirectory(at: photosDir, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: photosDir.path)
    let media = MediaStorageService(
        baseDirectory: dir.appendingPathComponent("Media", isDirectory: true),
        paradekampseElegxoXorou: true
    )
    var caught: MediaApothikeusiError?
    do {
        _ = try await media.saveMediaFile(data: Data([0xFF, 0xD8, 0xFF, 0xD9]), originalFilename: "x.jpg", mediaType: .photo)
    } catch let e as MediaApothikeusiError {
        caught = e
    }
    if case .egrafiApetixe? = caught {
        check("permission denied (ro dir): wrapped egrafiApetixe typed error", true)
    } else {
        check("permission denied (ro dir): wrapped egrafiApetixe typed error", false, "got \(String(describing: caught))")
    }
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: photosDir.path)
}

// MARK: - Recovery: fresh service on a clean path works after the faults above

do {
    let dir = work.appendingPathComponent("recovery", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let storage = JSONFileStorageService(storageURL: dir.appendingPathComponent("journal.json"))
    try await storage.saveEntry(makeEntry(content: "recovery entry"))
    let entries = try await storage.getAllEntries()
    check("recovery: clean journal accepts writes after faults", entries.count == 1 && entries.first?.content == "recovery entry", "got \(entries.count) entries")
}

print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)