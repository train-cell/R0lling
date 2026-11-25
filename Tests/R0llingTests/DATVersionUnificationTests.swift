import XCTest
import Foundation

/// P1-T1 source-level guards (master plan §8, ROLLING-VISION-MERGE):
/// exactly ONE Meta DAT version (`1.1.0`) across the repo, a single
/// `Wearables.configure()` call site, and the 1.1.0 Info.plist contract
/// (`MWDAT > CrashReporting` removed — `MWDAT > Analytics > OptOut` covers both).
///
/// These tests scan repository files on disk, so they run unchanged under
/// `swift test` on macOS — no DAT/UIKit imports required. They establish the
/// repo's first source-scanning test pattern: locate the repo root from
/// `#filePath` (this file lives at `Tests/R0llingTests/<file>.swift`).
final class DATVersionUnificationTests: XCTestCase {

    /// The unified DAT version required by master plan §3 («μία version, exact: 1.1.0»).
    private let apofasismeniDATVersion = "1.1.0"

    /// The previous DAT version; must not survive anywhere in manifest/resolved.
    private let paliiDATVersion = "1.0.1"

    /// Repo root: two directories up from this file's directory, i.e. three
    /// `deletingLastPathComponent()` calls starting from the file path itself.
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // → Tests/R0llingTests
            .deletingLastPathComponent() // → Tests
            .deletingLastPathComponent() // → repo root
    }

    private func contentsOfFile(_ relativePath: String, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let url = repoRoot.appendingPathComponent(relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            XCTFail("Missing required file: \(relativePath)", file: file, line: line)
            return ""
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    // MARK: - (a) Manifest: exactly one DAT dependency, pinned to the unified version

    func testManifestDeclaresExactlyOneDATDependencyAtUnifiedVersion() throws {
        let manifest = try contentsOfFile("Package.swift")

        // Exactly one `.package(url:)` declaration may reference the DAT package.
        let pattern = ##"\.package\(\s*url:\s*"([^"]*meta-wearables-dat-ios[^"]*)""##
        let regex = try NSRegularExpression(pattern: pattern)
        let matches = regex.matches(in: manifest, range: NSRange(manifest.startIndex..., in: manifest))
        XCTAssertEqual(
            matches.count, 1,
            "Package.swift must declare exactly one meta-wearables-dat-ios dependency; found \(matches.count)"
        )
        guard let match = matches.first, let stringRange = Range(match.range, in: manifest) else {
            XCTFail("DAT dependency declaration not parseable in Package.swift")
            return
        }

        // The version requirement must sit inside the same short `.package(...)` block.
        let windowEnd = manifest.index(stringRange.upperBound, offsetBy: 400, limitedBy: manifest.endIndex) ?? manifest.endIndex
        let block = String(manifest[stringRange.lowerBound..<windowEnd])
        XCTAssertTrue(
            block.contains("exact: \"\(apofasismeniDATVersion)\""),
            "DAT dependency must be pinned exact: \"\(apofasismeniDATVersion)\"; declaration block was:\n\(block)"
        )
        XCTAssertFalse(
            block.contains(paliiDATVersion),
            "DAT dependency must not keep the old version \(paliiDATVersion)"
        )
    }

    // MARK: - (b) Resolved file: a single DAT pin at the unified version

    func testResolvedFilePinsSingleDATAtUnifiedVersion() throws {
        let resolved = try contentsOfFile("Package.resolved")
        XCTAssertFalse(resolved.isEmpty, "Package.resolved is missing — run `swift package resolve`")

        let topLevel = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(resolved.utf8)) as? [String: Any])
        let pins = topLevel["pins"] as? [[String: Any]] ?? []
        let datPins = pins.filter { pin in
            (pin["identity"] as? String)?.contains("meta-wearables-dat-ios") == true
                || (pin["location"] as? String)?.contains("meta-wearables-dat-ios") == true
        }
        XCTAssertEqual(datPins.count, 1, "Package.resolved must contain exactly one meta-wearables-dat-ios pin")
        guard let datPin = datPins.first else { return }
        let state = try XCTUnwrap(datPin["state"] as? [String: Any])
        XCTAssertEqual(state["version"] as? String, apofasismeniDATVersion)
    }

    // MARK: - (c) Regression guard: exactly one `Wearables.configure()` call site

    func testExactlyOneWearablesConfigureCallSiteAcrossSources() throws {
        let sourcesRoot = repoRoot.appendingPathComponent("Sources")
        guard let enumerator = FileManager.default.enumerator(
            at: sourcesRoot,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            XCTFail("Cannot enumerate Sources at \(sourcesRoot.path)")
            return
        }

        var callSites: [String] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "swift" else { continue }
            let contents = try String(contentsOf: fileURL, encoding: .utf8)
            for (offset, line) in contents.components(separatedBy: .newlines).enumerated() {
                // Skip full-line comments: R0llingApp.swift documents the
                // single-configure guard in a comment that itself contains
                // `Wearables.configure()`.
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
                if line.contains("Wearables.configure(") {
                    callSites.append("\(fileURL.lastPathComponent):\(offset + 1)")
                }
            }
        }
        XCTAssertEqual(
            callSites.count, 1,
            "Expected exactly one `Wearables.configure()` call site across Sources; found: \(callSites)"
        )
    }

    // MARK: - (d) Info.plist: 1.1.0 contract — no CrashReporting, keep Analytics

    func testInfoPlistRemovesCrashReportingAndKeepsAnalyticsOptOut() throws {
        let data = try Data(contentsOf: repoRoot.appendingPathComponent("Apps/R0llingApp/Info.plist"))
        var plistFormat = PropertyListSerialization.PropertyListFormat.xml
        let root = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, options: [], format: &plistFormat) as? [String: Any]
        )
        let mwdat = try XCTUnwrap(
            root["MWDAT"] as? [String: Any],
            "Info.plist must keep the MWDAT configuration block"
        )
        XCTAssertNil(
            mwdat["CrashReporting"],
            "DAT 1.1.0 removed `MWDAT > CrashReporting`; `MWDAT > Analytics > OptOut` covers both (upstream CHANGELOG 1.0.1→1.1.0)"
        )
        let analytics = try XCTUnwrap(
            mwdat["Analytics"] as? [String: Any],
            "DAT 1.1.0 requires keeping `MWDAT > Analytics`"
        )
        XCTAssertEqual(analytics["OptOut"] as? Bool, true)
    }

    // MARK: - (e) No second DAT version anywhere in manifest/resolved

    func testNoSecondDATVersionInManifestOrResolved() throws {
        let manifest = try contentsOfFile("Package.swift")
        XCTAssertFalse(
            manifest.contains(paliiDATVersion),
            "Package.swift still references the old DAT version \(paliiDATVersion)"
        )

        let resolvedURL = repoRoot.appendingPathComponent("Package.resolved")
        if FileManager.default.fileExists(atPath: resolvedURL.path) {
            let resolved = try String(contentsOf: resolvedURL, encoding: .utf8)
            XCTAssertFalse(
                resolved.contains(paliiDATVersion),
                "Package.resolved still pins the old DAT version \(paliiDATVersion)"
            )
        }
    }
}