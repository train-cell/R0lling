import XCTest
@testable import R0lling

// BND-1 (master plan §4 dependency boundary): «R0lling ΔΕΝ κάνει import MWDATCore/MWDATCamera
// απευθείας· όλο το DAT lifecycle περνά μέσα από το RollingCaptureKit».
//
// Source-scan pattern: DATVersionUnificationTests (repo root located from #filePath — this
// file lives at Tests/R0llingTests/<file>.swift). The scans run unchanged under `swift test`
// on macOS; no DAT/UIKit imports required.
//
// Test (a) is the §4 invariant itself and was RED before the BND-1 remediation
// (MetaDATStreamBridge.swift:4-5 imported MWDATCore + MWDATCamera directly).
// Test (b) pins the removal of the superseded live path (D4: simulation-only adapter +
// LiveMetaGlassesAdapter/factory selection). Test (c) is the behavior pin for the path
// that is KEPT: the honest simulation-only MetaGlassesAdapter (characterization — it passes
// before and after; the red→green proof for G2 is tests (a)+(b)).

final class BND1BoundaryGuardTests: XCTestCase {

    /// Repo root: three `deletingLastPathComponent()` calls from this file's path
    /// (Tests/R0llingTests → Tests → repo root), same as DATVersionUnificationTests.
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // → Tests/R0llingTests
            .deletingLastPathComponent() // → Tests
            .deletingLastPathComponent() // → repo root
    }

    /// All .swift files under Sources/R0lling (recursive).
    private func swiftSourcesUnderR0lling(file: StaticString = #filePath, line: UInt = #line) throws -> [URL] {
        let root = repoRoot.appendingPathComponent("Sources/R0lling")
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            XCTFail("Missing Sources/R0lling directory at \(root.path)", file: file, line: line)
            return []
        }
        var files: [URL] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            files.append(url)
        }
        XCTAssertFalse(files.isEmpty, "Boundary scan must cover a non-empty Sources/R0lling", file: file, line: line)
        return files
    }

    // MARK: - (a) §4 invariant: zero direct MWDAT imports in Sources/R0lling

    func testSourcesR0llingContainZeroDirectMWDATImports() throws {
        let files = try swiftSourcesUnderR0lling()
        var violations: [String] = []
        for url in files {
            let contents = try String(contentsOf: url, encoding: .utf8)
            for (offset, line) in contents.components(separatedBy: .newlines).enumerated() {
                if line.contains("import MWDAT") {
                    violations.append("\(url.path):\(offset + 1): \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        XCTAssertTrue(
            violations.isEmpty,
            "§4 boundary: R0lling must NOT import MWDATCore/MWDATCamera directly — all DAT "
                + "lifecycle goes through RollingCaptureKit. Violations:\n"
                + violations.joined(separator: "\n")
        )
    }

    // MARK: - (b) Superseded bridge removed from Sources/R0lling

    func testSupersededMetaDATStreamBridgeIsAbsentFromSources() throws {
        let files = try swiftSourcesUnderR0lling()
        var violations: [String] = []
        for url in files {
            let contents = try String(contentsOf: url, encoding: .utf8)
            if contents.contains("MetaDATStreamBridge") {
                violations.append(url.path)
            }
        }
        XCTAssertTrue(
            violations.isEmpty,
            "BND-1: the superseded MetaDATStreamBridge live path is removed (D4 simulation-only "
                + "adapter; live capability lives in LiveMetaGlassesAdapter via GlassesAdapterFactory). "
                + "Remaining references:\n" + violations.joined(separator: "\n")
        )
    }

    // MARK: - (c) Behavior pin: the KEPT path — honest simulation-only adapter (D4)

    func testSimulationAdapterPathStaysHonestAndGated() async throws {
        let adapter = MetaGlassesAdapter()

        // Fail-closed replacement hook: the simulation adapter never leaves simulation.
        await adapter.toggleSimulationMode(enabled: false)
        let isSim = await adapter.isSimulationMode
        XCTAssertTrue(isSim, "D4: the simulation adapter never leaves simulation; live selection belongs to GlassesAdapterFactory")

        // Honest labeled connection — never a fake hardware connection or invented battery.
        try await adapter.connectDevice()
        guard case .connected(let deviceName, let battery) = await adapter.connectionState else {
            XCTFail("Simulation connect must reach .connected")
            return
        }
        XCTAssertTrue(deviceName.contains("SIMULATION"), "Connection must stay explicitly simulation-labeled")
        XCTAssertNil(battery, "CQ-P0-006: never an invented battery in simulation")

        // Simulation capture returns the labeled synthetic JPEG (SOI marker FFD8).
        let photo = try await adapter.capturePhoto()
        XCTAssertEqual(Array(photo.prefix(2)), [0xFF, 0xD8], "Simulation photo must be the synthetic JPEG")

        // Permission handoff remains an honest no-op in simulation.
        try await adapter.requestCameraPermissionAfterUserConfirmation()

        // Availability surface agrees with the factory (CaptureKit-mediated, no direct MWDAT).
        #if canImport(MWDATCore) && canImport(MWDATCamera)
        XCTAssertEqual(
            MetaGlassesAdapter.einaiDatSDKDiathesimo,
            GlassesAdapterFactory.isLiveGlassesAvailable,
            "einaiDatSDKDiathesimo must mirror the CaptureKit-mediated availability"
        )
        #else
        // macOS test build (no DAT modules): live is never available; registration unavailable.
        XCTAssertFalse(MetaGlassesAdapter.einaiDatSDKDiathesimo)
        XCTAssertEqual(GlassesAdapterFactory.registrationState, "unavailable")
        #endif
    }
}
