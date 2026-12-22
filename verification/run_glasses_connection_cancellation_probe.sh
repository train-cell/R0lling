#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch_dir="$(mktemp -d "${TMPDIR:-/tmp}/r0lling-glasses-cancel.XXXXXX")"
trap 'rm -rf "$scratch_dir"' EXIT

cat > "$scratch_dir/RuntimeShims.swift" <<'SWIFT'
import Foundation

public enum BufferState: Sendable, Equatable { case idle, active(durationAvailable: Double), paused, exporting(progress: Double), error(String) }
public struct ClipExportResult: Sendable, Equatable {
    public let fileURL: URL; public let relativePath: String; public let duration: Double
    public let hasAudio: Bool; public let frameCount: Int; public let timestamp: Date
    public let isPlayable: Bool; public let isSimulationPlaceholder: Bool; public let byteSize: Int64
    public let streamGeneration: UInt64
}
public struct BufferedSample: Sendable {
    public let timestampSeconds: Double; public let isKeyframe: Bool; public let isAudio: Bool
    public let data: Data; public let streamGeneration: UInt64
    public init(timestampSeconds: Double, isKeyframe: Bool, isAudio: Bool, data: Data, streamGeneration: UInt64 = 0) {
        self.timestampSeconds = timestampSeconds; self.isKeyframe = isKeyframe; self.isAudio = isAudio
        self.data = data; self.streamGeneration = streamGeneration
    }
}
public protocol RollingBufferServiceProtocol: AnyObject, Sendable {
    var currentState: BufferState { get async }
    var availableDuration: Double { get async }
    var streamGeneration: UInt64 { get async }
    func startBuffering(targetSeconds: Double) async throws
    func stopBuffering() async
    func pauseBuffering() async
    func resumeBuffering() async
    func markStreamInterrupted(reason: String) async
    func appendSample(sample: BufferedSample) async
    func triggerClip(requestedSeconds: Double) async throws -> ClipExportResult
    func clearBuffer() async
}
// BND-1: mirrors the CaptureKit-mediated availability surface of
// Sources/R0lling/Glasses/GlassesAdapterFactory.swift that MetaGlassesAdapter reads via
// `einaiDatSDKDiathesimo` (§4 boundary: no direct MWDAT import in R0lling; live availability
// is mediated by RollingCaptureKit). On this portable probe (no DAT modules) live glasses are
// never available — the simulation adapter is the only path. The former MetaDATStreamBridge
// shim was removed together with the superseded bridge (the adapter no longer references it).
public enum GlassesAdapterFactory {
    public static var isLiveGlassesAvailable: Bool { false }
}
SWIFT

swiftc -strict-concurrency=complete \
  "$scratch_dir/RuntimeShims.swift" \
  "$repo_root/Sources/R0lling/Telemetry/R0llingTelemetry.swift" \
  "$repo_root/Sources/R0lling/Glasses/MetaGlassesProtocol.swift" \
  "$repo_root/Sources/R0lling/Glasses/GlassesStreamLifecycle.swift" \
  "$repo_root/Sources/R0lling/Glasses/HeadGestureDetector.swift" \
  "$repo_root/Sources/R0lling/Glasses/MetaGlassesAdapter.swift" \
  "$repo_root/verification/glasses_connection_cancellation_probe.swift" \
  -o "$scratch_dir/glasses-probe"

# Portable timeout: GNU `timeout` on Linux CI; direct run where it is unavailable (macOS host).
if command -v timeout >/dev/null 2>&1; then
  timeout 5 "$scratch_dir/glasses-probe"
else
  "$scratch_dir/glasses-probe"
fi
