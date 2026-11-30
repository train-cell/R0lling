// P7-T2 G4 independent probe — standalone executable, NOT XCTest (R4: black-box check
// outside the unit suite). Public API only (no @testable).
//
// Scenario A — LIVE FEED with fake-source substitution: real DAT hardware is unavailable on
// this host (DEV-3 VM-only policy; no Ray-Ban/DAT SDK on macOS builds), so a fake
// LiveGlassesTransport stands in for RayBanManager. The pipeline under test is the REAL one:
//   frames → LiveMetaGlassesAdapter (P3-T1 ingestion) → RollingBufferService.appendSample
//   (arrival-derived timestamps) → triggerClip (existing exporter) → AVFoundation verification.
// Scenario B — SIMULATION FALLBACK (D4): MetaGlassesAdapter synthetic feed → same clip path.
//
// Checks per scenario: file exists · byteSize > 0 · result.isPlayable · duration in (0, 10]
// · AVAsset.load(.isPlayable) · asset duration ≈ result.duration (±0.5s) · ≥1 video track.
// Physical QuickTime/Photos playback is BLOCKED per DEV-3 (documented, never faked).
//
// Compile (from repo root, after `swift test --scratch-path .build-p7t2`):
//   xcrun swiftc -sdk "$(xcrun --show-sdk-path)" -target arm64-apple-macos14.0 \
//     -I .build-p7t2/out/Products/Debug \
//     docs/merge-evidence/P7-T2/p7t2-clip-playability-probe.swift \
//     .build-p7t2/out/Products/Debug/libR0lling.a \
//     .build-p7t2/out/Products/Debug/libRollingCaptureKit.a \
//     -o <tmpdir>/p7t2-clip-probe

import Foundation
import AVFoundation
import CoreMedia
import R0lling
import RollingCaptureKit

// MARK: - Fake DAT source (LiveGlassesTransport seam — RayBanManager substitute)

@MainActor
final class ProbeFakeTransport: LiveGlassesTransport {
    var latestFrame: Data?
    private(set) var isRunning = false
    let sourceType: FrameSourceType = .rayBan
    private(set) var connectionStatus: FrameSourceStatus = .disconnected
    var deviceDisplayName: String = "Probe Ray-Ban Gen 2 (fake DAT source)"
    var batteryPercent: Int? = 55
    var telemetry = LiveGlassesTelemetry(linkState: .connected, batteryPercent: 55)
    private(set) var capturedFrameCount = 0

    func start() throws {
        isRunning = true
        connectionStatus = .connected
    }

    func stop() {
        isRunning = false
        connectionStatus = .disconnected
    }

    func consumeFrame() -> Data? { latestFrame } // non-destructive (real conformers' semantics)

    func deliver(_ data: Data) {
        latestFrame = data
        capturedFrameCount += 1
    }
}

// MARK: - Scenarios

struct ScenarioOutput {
    let result: ClipExportResult
    let tempDir: URL
}

/// Scenario A: fake live source → LiveMetaGlassesAdapter → real buffer → clip.
func runLiveFeedScenario() async throws -> ScenarioOutput {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("p7t2-probe-live-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    let media = MediaStorageService(baseDirectory: tempDir)
    let buffer = RollingBufferService(mediaStorage: media)

    let fake = await MainActor.run { ProbeFakeTransport() }
    let adapter = LiveMetaGlassesAdapter(frameSource: fake, bufferService: buffer)
    try await adapter.connectDevice()
    try await adapter.startStreaming()

    // 5 frames, each given a full ingestion tick (the loop polls at 250ms) before the next.
    let frame = Data(repeating: 0xBB, count: 777)
    for _ in 0..<5 {
        await MainActor.run { fake.deliver(frame) }
        try? await Task.sleep(nanoseconds: 400_000_000)
    }

    print("  buffer availableDuration before clip: \(await buffer.availableDuration)s")
    await adapter.stopStreaming() // graceful stop — partial clip stays committable (pinned in-suite)
    let result = try await buffer.triggerClip(requestedSeconds: 10.0)
    return ScenarioOutput(result: result, tempDir: tempDir)
}

/// Scenario B: simulation fallback feed (D4 — no live source) → same clip path.
func runSimulationScenario() async throws -> ScenarioOutput {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("p7t2-probe-sim-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    let media = MediaStorageService(baseDirectory: tempDir)
    let buffer = RollingBufferService(mediaStorage: media)

    let adapter = MetaGlassesAdapter(bufferService: buffer, initialBufferTargetSeconds: 10.0)
    try await adapter.connectDevice() // 300ms labeled-simulation handshake
    try await adapter.startStreaming()
    try? await Task.sleep(nanoseconds: 1_200_000_000) // ~36 synthetic frames at 33ms
    await adapter.stopStreaming()
    let result = try await buffer.triggerClip(requestedSeconds: 10.0)
    return ScenarioOutput(result: result, tempDir: tempDir)
}

// MARK: - Verification (independent of the exporter's own claims)

func verifyClip(_ result: ClipExportResult, label: String) async -> [String] {
    var failures: [String] = []
    func check(_ condition: Bool, _ message: String) {
        if !condition { failures.append("[\(label)] \(message)") }
    }

    check(FileManager.default.fileExists(atPath: result.fileURL.path), "clip file missing on disk")
    check(result.byteSize > 0, "byteSize == 0 (empty artifact)")
    check(result.isPlayable, "result.isPlayable == false")
    check(result.duration > 0 && result.duration <= 10.0, "duration \(result.duration)s outside (0, 10]")

    let asset = AVURLAsset(url: result.fileURL)
    do {
        let isPlayable = try await asset.load(.isPlayable)
        check(isPlayable, "AVAsset.isPlayable == false")
    } catch {
        failures.append("[\(label)] AVAsset.load(.isPlayable) threw: \(error)")
    }
    do {
        let seconds = CMTimeGetSeconds(try await asset.load(.duration))
        check(abs(seconds - result.duration) <= 0.5, "asset duration \(seconds)s != reported \(result.duration)s (±0.5s)")
    } catch {
        failures.append("[\(label)] AVAsset.load(.duration) threw: \(error)")
    }
    do {
        let tracks = try await asset.load(.tracks)
        var hasVideoTrack = false
        for track in tracks {
            if track.mediaType == .video {
                hasVideoTrack = true
            }
        }
        check(hasVideoTrack, "no video track (content verification failed)")
    } catch {
        failures.append("[\(label)] AVAsset.load(.tracks) threw: \(error)")
    }
    return failures
}

// MARK: - Main

var allFailures: [String] = []

do {
    print("P7-T2 G4 probe — clip playability (fake-source substitution for DAT hardware, DEV-3)")
    let live = try await runLiveFeedScenario()
    print("LIVE-FEED clip: duration=\(String(format: "%.3f", live.result.duration))s "
        + "frames=\(live.result.frameCount) playable=\(live.result.isPlayable) "
        + "placeholder=\(live.result.isSimulationPlaceholder) bytes=\(live.result.byteSize)")
    allFailures += await verifyClip(live.result, label: "live-feed")
    try? FileManager.default.removeItem(at: live.tempDir)

    let sim = try await runSimulationScenario()
    print("SIMULATION clip: duration=\(String(format: "%.3f", sim.result.duration))s "
        + "frames=\(sim.result.frameCount) playable=\(sim.result.isPlayable) "
        + "placeholder=\(sim.result.isSimulationPlaceholder) bytes=\(sim.result.byteSize)")
    allFailures += await verifyClip(sim.result, label: "simulation")
    try? FileManager.default.removeItem(at: sim.tempDir)
} catch {
    print("PROBE ERROR: \(error)")
    exit(1)
}

if allFailures.isEmpty {
    print("ALL CHECKS PASS (live-feed + simulation fallback clips playable, durations/content verified)")
    exit(0)
} else {
    for failure in allFailures { print("FAIL: \(failure)") }
    exit(1)
}
