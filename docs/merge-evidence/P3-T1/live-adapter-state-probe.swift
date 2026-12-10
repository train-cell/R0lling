// P3-T1 G4(a) independent probe — standalone executable, NOT XCTest.
// Drives LiveMetaGlassesAdapter through the full state chain (disconnected → connecting →
// streaming → error) with a fake LiveGlassesTransport, bypassing the adapter's real-DAT
// path entirely (no MWDAT modules on macOS). Run command + output: g4-independent.log.
//
// Compile (from repo root, after `swift build --target R0lling --scratch-path .build-p3t1`):
//   xcrun swiftc -sdk "$(xcrun --show-sdk-path)" -target arm64-apple-macos14.0 \
//     -I .build-p3t1/out/Products/Debug \
//     docs/merge-evidence/P3-T1/live-adapter-state-probe.swift \
//     .build-p3t1/debug/libR0lling.a .build-p3t1/debug/libRollingCaptureKit.a \
//     -o /private/var/folders/wh/r6p39p_14955ntkrfjt6ks8w0000gn/T/opencode/p3t1-live-adapter-probe
import Foundation
import R0lling
import RollingCaptureKit

// MARK: - Probe-local fake transport (independent of the test file's fake)

@MainActor
final class ProbeFakeTransport: LiveGlassesTransport {
    var latestFrame: Data?
    private(set) var isRunning = false
    let sourceType: FrameSourceType = .rayBan
    private(set) var connectionStatus: FrameSourceStatus = .disconnected
    var deviceDisplayName: String = "Probe Ray-Ban"
    var batteryPercent: Int? = 64
    var telemetry = LiveGlassesTelemetry(linkState: .connected, batteryPercent: 64)
    private(set) var capturedFrameCount = 0
    var stuck = false
    var failRestarts = false

    func start() throws {
        connectionStatus = .connecting
        if failRestarts {
            connectionStatus = .error("probe restart failed")
            return
        }
        if !stuck {
            isRunning = true
            connectionStatus = .connected
        }
    }

    func stop() {
        isRunning = false
        connectionStatus = .disconnected
    }

    func consumeFrame() -> Data? { latestFrame }

    // Script hooks (mirror the test fake's hook surface).
    func completeConnection() {
        stuck = false
        isRunning = true
        connectionStatus = .connected
    }

    func simulateStreamLoss(_ message: String) {
        isRunning = false
        connectionStatus = .error(message)
    }
}

// MARK: - Probe-local recording buffer

actor ProbeBufferRecorder: RollingBufferServiceProtocol {
    private(set) var appended = 0
    private(set) var interrupts: [String] = []
    var currentState: BufferState { .idle }
    var availableDuration: Double { 0 }
    var streamGeneration: UInt64 { 1 }
    func startBuffering(targetSeconds: Double) async throws {}
    func stopBuffering() async {}
    func pauseBuffering() async {}
    func resumeBuffering() async {}
    func markStreamInterrupted(reason: String) async { interrupts.append(reason) }
    func appendSample(sample: BufferedSample) async { appended += 1 }
    func triggerClip(requestedSeconds: Double) async throws -> ClipExportResult {
        throw NSError(domain: "ProbeBufferRecorder", code: -1)
    }
    func clearBuffer() async {}
}

// MARK: - Probe scenario

var failures = 0
func check(_ label: String, _ condition: Bool, _ detail: String = "") {
    let mark = condition ? "PASS" : "FAIL"
    if !condition { failures += 1 }
    print("[\(mark)] \(label)\(detail.isEmpty ? "" : " — \(detail)")")
}

func stateKey(_ state: GlassesConnectionState) -> String {
    switch state {
    case .disconnected: return "disconnected"
    case .searching: return "searching"
    case .connecting: return "connecting"
    case .connected(let name, let battery): return "connected(\(name),\(String(describing: battery)))"
    case .streaming(let fps, _): return "streaming(fps=\(fps))"
    case .paused(let reason): return "paused(\(reason))"
    case .error(let message): return "error(\(message))"
    }
}

@MainActor
func runProbe() async {
    let fake = ProbeFakeTransport()
    fake.stuck = true // hold .connecting until the probe releases it
    let buffer = ProbeBufferRecorder()
    let adapter = LiveMetaGlassesAdapter(
        frameSource: fake,
        bufferService: buffer,
        connectionSettleTimeout: 10
    )

    // 1. disconnected (honest initial state)
    check("initial state is .disconnected", await adapter.connectionState == .disconnected,
          stateKey(await adapter.connectionState))
    check("initial isSimulationMode == false", !(await adapter.isSimulationMode))

    // 2. connecting → connected
    let connection = Task { try await adapter.connectDevice() }
    var sawConnecting = false
    for _ in 0..<100 {
        if await adapter.connectionState == .connecting { sawConnecting = true; break }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    check("connectDevice publishes .connecting", sawConnecting)
    fake.completeConnection()
    try? await connection.value
    check("settles to .connected with transport identity",
          await adapter.connectionState == .connected(deviceName: "Probe Ray-Ban", batteryPercent: 64),
          stateKey(await adapter.connectionState))

    // 3. streaming + frame ingestion
    try? await adapter.startStreaming()
    check("startStreaming reaches .streaming", (await adapter.connectionState).isLive,
          stateKey(await adapter.connectionState))
    await fake.deliverFrameProbe(Data([0xFF, 0xD8]))
    var appended = 0
    for _ in 0..<60 {
        appended = await buffer.appended
        if appended > 0 { break }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }
    check("ingestion loop appends delivered frame to buffer", appended == 1, "appended=\(appended)")

    // 4. stream loss → policy exhaustion → error
    await adapter.setReconnectPolicy(
        GlassesReconnectPolicy(maxReconnectAttempts: 1, reconnectDelayNanoseconds: 1_000_000)
    )
    fake.failRestarts = true
    fake.simulateStreamLoss("probe stream died")
    var sawError = false
    for _ in 0..<100 {
        let current = await adapter.connectionState
        if case .error(let message) = current {
            sawError = message.contains("Live stream lost")
            break
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }
    check("stream loss after policy exhaustion surfaces .error", sawError,
          stateKey(await adapter.connectionState))
    let interrupts = await buffer.interrupts
    check("buffer marked interrupted (live_stream_lost)", interrupts.contains("live_stream_lost"),
          "interrupts=\(interrupts)")

    // 5. factory selection surface (macOS: no DAT modules → simulation fallback, D4)
    #if canImport(MWDATCore) && canImport(MWDATCamera)
    print("[INFO] DAT-linked build — factory live branch compiled (device check is DEV-3 blocked)")
    #else
    let simAdapter = GlassesAdapterFactory.makeAdapter(simulationModeRequested: true)
    check("factory returns simulation adapter when requested", simAdapter is MetaGlassesAdapter)
    let fallback = GlassesAdapterFactory.makeAdapter(simulationModeRequested: false)
    check("factory falls back to simulation without DAT (D4)", fallback is MetaGlassesAdapter)
    check("isLiveGlassesAvailable == false on macOS", !GlassesAdapterFactory.isLiveGlassesAvailable)
    check("registrationState == unavailable on macOS", GlassesAdapterFactory.registrationState == "unavailable")
    #endif
}

// Probe-local frame delivery hook (keeps the fake's surface minimal).
extension ProbeFakeTransport {
    func deliverFrameProbe(_ data: Data) {
        latestFrame = data
        capturedFrameCount += 1
    }
}

await runProbe()
print(failures == 0 ? "PROBE RESULT: ALL PASS" : "PROBE RESULT: \(failures) FAILURES")
exit(failures == 0 ? 0 : 1)