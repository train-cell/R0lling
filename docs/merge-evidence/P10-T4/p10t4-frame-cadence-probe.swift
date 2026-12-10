// P10-T4 frame-latency cadence probe — standalone executable, NOT XCTest (R4 black-box).
// Fresh re-run of the P3-T2/P7-T2 fake-source cadence pattern (PTS-derived durations),
// extended with the adapter's own measured frame-rate (fps) readout.
//
// Pipeline under test is the REAL one (public API only, no @testable):
//   fake LiveGlassesTransport → LiveMetaGlassesAdapter (P3-T1 ingestion, 250ms poll,
//   latest-frame-wins, arrival-derived PTS) → RollingBufferService.appendSample
//   (PTS trimming) → triggerClip (existing exporter).
//
// Per run (10 runs): deliver 10 frames at a 300ms nominal cadence (> the 250ms poll
// interval, so each frame is ingested individually — no coalescing), read the adapter's
// reported fps from .streaming(fps:isBuffering:), stop, triggerClip, and record:
//   - reported fps (measured frame rate from real frame-count deltas)
//   - clip duration (PTS-derived) + frameCount
//   - cadence fidelity = observed clip duration / expected ((frames-1) × cadence)
//
// Frame-latency characteristic (documented, from source — not a per-frame measurement):
// LiveMetaGlassesAdapter.framePollIntervalNanoseconds = 250ms bounds per-frame ingestion
// latency (a frame is picked up at the next poll tick). DAT JPEG frames carry no per-frame
// PTS (P7-T2 README); arrival-derived timestamps are the honest real-timebase.
// Physical DAT hardware / device-side frame latency: BLOCKED per DEV-3 (VM-only, never faked).
//
// Compile (from repo root, after `swift test --scratch-path .build-p10t2`):
//   xcrun swiftc -sdk "$(xcrun --show-sdk-path)" -target arm64-apple-macos14.0 \
//     -I .build-p10t2/out/Products/Debug \
//     docs/merge-evidence/P10-T4/p10t4-frame-cadence-probe.swift \
//     .build-p10t2/out/Products/Debug/libR0lling.a \
//     .build-p10t2/out/Products/Debug/libRollingCaptureKit.a \
//     -o <tmpdir>/p10t4-frame-probe

import Foundation
import R0lling
import RollingCaptureKit

// MARK: - Fake DAT source (LiveGlassesTransport seam — RayBanManager substitute, P7-T2 pattern)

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

    func start() throws { isRunning = true; connectionStatus = .connected }
    func stop() { isRunning = false; connectionStatus = .disconnected }
    func consumeFrame() -> Data? { latestFrame } // non-destructive (real conformers' semantics)
    func deliver(_ data: Data) { latestFrame = data; capturedFrameCount += 1 }
}

// MARK: - Stats helpers (R-7 percentile, same as P4-T4)

func pctR7(_ values: [Double], _ p: Double) -> Double {
    let vals = values.sorted()
    guard !vals.isEmpty else { return 0 }
    if vals.count == 1 { return vals[0] }
    let k = (Double(vals.count) - 1) * p
    let f = Int(k.rounded(.down)), c = Int(k.rounded(.up))
    if f == c { return vals[Int(k)] }
    return vals[f] * (Double(c) - k) + vals[c] * (k - Double(f))
}

func summarize(_ values: [Double]) -> (n: Int, median: Double, p95: Double, min: Double, max: Double) {
    guard !values.isEmpty else { return (0, 0, 0, 0, 0) }
    let s = values.sorted()
    let median = s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    return (s.count, median, pctR7(values, 0.95), s.first!, s.last!)
}

// MARK: - One cadence run

struct RunResult {
    let run: Int
    let fps: Double?
    let clipDuration: Double
    let frameCount: Int
    let expectedDuration: Double
    let cadenceFidelity: Double
}

let nominalCadenceSeconds = 0.30   // > 250ms poll → no coalescing
let frameCountPerRun = 10
let totalRuns = 10

func runCadence(_ run: Int) async throws -> RunResult {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("p10t4-cadence-\(run)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    let media = MediaStorageService(baseDirectory: tempDir)
    let buffer = RollingBufferService(mediaStorage: media)

    let fake = await MainActor.run { ProbeFakeTransport() }
    let adapter = LiveMetaGlassesAdapter(frameSource: fake, bufferService: buffer)
    try await adapter.connectDevice()
    try await adapter.startStreaming()

    let frame = Data(repeating: 0xCC, count: 777)
    for _ in 0..<frameCountPerRun {
        await MainActor.run { fake.deliver(frame) }
        try? await Task.sleep(nanoseconds: UInt64(nominalCadenceSeconds * 1_000_000_000))
    }
    // let the final poll ingest the last frame + fps window settle
    try? await Task.sleep(nanoseconds: 350_000_000)

    var fps: Double? = nil
    if case .streaming(let reportedFps, _) = await adapter.connectionState {
        fps = reportedFps
    }

    await adapter.stopStreaming()
    let result = try await buffer.triggerClip(requestedSeconds: 10.0)
    try? FileManager.default.removeItem(at: tempDir)

    let expected = Double(frameCountPerRun - 1) * nominalCadenceSeconds // first→last timestamp
    let fidelity = expected > 0 ? result.duration / expected : 0
    return RunResult(run: run, fps: fps, clipDuration: result.duration,
                     frameCount: result.frameCount, expectedDuration: expected,
                     cadenceFidelity: fidelity)
}

// MARK: - Main

var results: [RunResult] = []
do {
    print("P10-T4 frame-cadence probe — \(totalRuns) runs × \(frameCountPerRun) frames @ \(Int(nominalCadenceSeconds * 1000))ms (fake-source substitution for DAT hardware, DEV-3)")
    for run in 1...totalRuns {
        let r = try await runCadence(run)
        results.append(r)
        print(String(format: "  run=%d fps=%.3f clip_dur=%.3fs (expected %.3fs) frames=%d fidelity=%.4f",
                     r.run, r.fps ?? -1, r.clipDuration, r.expectedDuration, r.frameCount, r.cadenceFidelity))
    }
} catch {
    print("PROBE ERROR: \(error)")
    exit(1)
}

let fpsValues = results.compactMap { $0.fps }
let fidelityValues = results.map { $0.cadenceFidelity }
let durationValues = results.map { $0.clipDuration }

print("\n=== SUMMARY (n=\(totalRuns)) ===")
if !fpsValues.isEmpty {
    let s = summarize(fpsValues)
    print(String(format: "  reported fps:        median=%.3f p95=%.3f min=%.3f max=%.3f", s.median, s.p95, s.min, s.max))
} else {
    print("  reported fps:        NOT OBSERVED (no .streaming state captured)")
}
let sd = summarize(durationValues)
print(String(format: "  clip duration (s):   median=%.3f p95=%.3f min=%.3f max=%.3f", sd.median, sd.p95, sd.min, sd.max))
let sf = summarize(fidelityValues)
print(String(format: "  cadence fidelity:    median=%.4f p95=%.4f min=%.4f max=%.4f  (1.0 = output preserves delivery cadence)", sf.median, sf.p95, sf.min, sf.max))
let frameCounts = results.map { $0.frameCount }
print("  frame counts:        \(frameCounts) (expected \(frameCountPerRun) per run — no coalescing at 300ms > 250ms poll)")

// JSONL for traceability
let jsonlPath = "docs/merge-evidence/P10-T4/results/frame-cadence.jsonl"
try? FileManager.default.createDirectory(atPath: (jsonlPath as NSString).deletingLastPathComponent,
                                         withIntermediateDirectories: true)
var jsonlLines: [String] = []
for r in results {
    var parts = ["\"run\":\(r.run)", "\"fps\":\(r.fps.map { String(format: "%.4f", $0) } ?? "null")",
                 "\"clip_duration_s\":\(String(format: "%.4f", r.clipDuration))",
                 "\"expected_duration_s\":\(String(format: "%.4f", r.expectedDuration))",
                 "\"frame_count\":\(r.frameCount)",
                 "\"cadence_fidelity\":\(String(format: "%.5f", r.cadenceFidelity))"]
    jsonlLines.append("{\(parts.joined(separator: ","))}")
}
try? jsonlLines.joined(separator: "\n").write(toFile: jsonlPath, atomically: true, encoding: .utf8)
print("\nraw: \(jsonlPath)")

// Pass criterion: cadence fidelity within ±10% of 1.0 (pipeline preserves delivery cadence)
let fidelityOk = sf.median >= 0.9 && sf.median <= 1.1
print(fidelityOk ? "PROBE RESULT: PASS (cadence fidelity median within ±10% of 1.0)"
                 : "PROBE RESULT: FAIL (cadence fidelity median outside ±10%)")
exit(fidelityOk ? 0 : 1)