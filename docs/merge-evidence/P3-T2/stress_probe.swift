// P3-T2 G4(a)/(b) VM-level substitution probe (XCTest-independent).
// Master plan §8 P3-T2 independent check: "Manual εναλλαγή πολλές φορές + έλεγχος
// ότι η μνήμη παραμένει σταθερή". Hardware manual switching is BLOCKED per DEV-3
// (VM-only policy; never faked). This probe substitutes at the VM level:
//   (a) 50 rapid iPhone↔Ray-Ban source switches through CaptureSourceCoordinator
//       with recording fakes — asserts no double-start, no zombie sessions, exact
//       start/stop accounting, linear frame-buffer counters (stable allocation).
//   (b) JPEG validity probe — ImageIO-encoded photo bytes through the fake capture
//       pipeline pass a structural JPEG check (SOI + APPn + EOI) and decode.
// Limits: MetalFrameBufferPool / DAT H264 buffers are NOT part of this seam (the
// coordinator moves Data? bytes only); device memory checks stay BLOCKED DEV-3.
// Compile: xcrun swiftc FrameSource.swift CaptureSourceCoordinator.swift stress_probe.swift

import Foundation
#if canImport(ImageIO)
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
#endif

// MARK: - Recording fakes (mirror FrameSourceContractTests semantics)

@MainActor
final class ProbeEventLog {
    private(set) var events: [String] = []
    func record(_ event: String) { events.append(event) }
}

@MainActor
class ProbeFrameSource: FrameSource {
    var latestFrame: Data?
    private(set) var isRunning = false
    let sourceType: FrameSourceType
    private(set) var connectionStatus: FrameSourceStatus = .disconnected
    let log: ProbeEventLog
    private(set) var startCallCount = 0
    private(set) var stopCallCount = 0
    private(set) var frameBufferCount = 0

    init(sourceType: FrameSourceType, log: ProbeEventLog) {
        self.sourceType = sourceType
        self.log = log
    }

    func start() throws {
        log.record("\(sourceType.rawValue).start")
        startCallCount += 1
        guard !isRunning else { return }
        connectionStatus = .connecting
        isRunning = true
        connectionStatus = .connected
    }

    func stop() {
        log.record("\(sourceType.rawValue).stop")
        stopCallCount += 1
        guard isRunning else { return }
        isRunning = false
        connectionStatus = .disconnected
    }

    func consumeFrame() -> Data? { latestFrame }

    func deliverFrame(_ data: Data) {
        latestFrame = data
        frameBufferCount += 1
    }
}

@MainActor
final class ProbePhotoSource: ProbeFrameSource, HighResPhotoSource {
    var photoResult: Data?
    func captureHighResPhoto() async -> Data? {
        log.record("\(sourceType.rawValue).captureHighResPhoto")
        guard isRunning else { return latestFrame }
        return photoResult ?? latestFrame
    }
}

// MARK: - JPEG structural oracle (independent of any production encoder)

func inspectJPEG(_ data: [UInt8]) -> (soi: Bool, appn: Bool, eoi: Bool) {
    guard data.count >= 4 else { return (false, false, false) }
    let soi = data[0] == 0xFF && data[1] == 0xD8
    let appn = soi && data[2] == 0xFF && (0xE0...0xEF).contains(data[3])
    let eoi = data[data.count - 2] == 0xFF && data[data.count - 1] == 0xD9
    return (soi, appn, eoi)
}

func makeJPEG() -> Data? {
    #if canImport(ImageIO)
    guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil, width: 8, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
                              space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 6))
    guard let image = ctx.makeImage() else { return nil }
    let mutable = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(mutable, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return mutable as Data
    #else
    return nil
    #endif
}

func jpegDecodes(_ data: Data) -> Bool {
    #if canImport(ImageIO)
    guard let src = CGImageSourceCreateWithData(data as CFData, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return false }
    return img.width > 0 && img.height > 0
    #else
    return false
    #endif
}

// MARK: - Probe body

var failures = 0
func check(_ condition: Bool, _ label: String) {
    if condition {
        print("PASS  \(label)")
    } else {
        failures += 1
        print("FAIL  \(label)")
    }
}

@MainActor
func runStressProbe() async {
    let log = ProbeEventLog()
    let iphone = ProbeFrameSource(sourceType: .iPhone, log: log)
    let glasses = ProbePhotoSource(sourceType: .rayBan, log: log)
    let coordinator = CaptureSourceCoordinator(sources: [iphone, glasses])

    // Baseline.
    check(!iphone.isRunning && !glasses.isRunning, "baseline: no source running")
    check(iphone.frameBufferCount + glasses.frameBufferCount == 0, "baseline: frame buffers empty")

    // (a) 50 rapid alternating switches.
    let switchCount = 50
    var invariantViolations = 0
    for index in 0..<switchCount {
        let target: FrameSourceType = (index % 2 == 0) ? .iPhone : .rayBan
        do {
            try coordinator.activate(target)
        } catch {
            failures += 1
            print("FAIL  switch #\(index) threw: \(error)")
        }
        let runningCount = [iphone.isRunning, glasses.isRunning].filter { $0 }.count
        if runningCount != 1 { invariantViolations += 1 }
        (target == .iPhone ? iphone : glasses).deliverFrame(Data([0xFF, 0xD8, 0xFF, 0xE0]))
    }
    check(invariantViolations == 0, "50 switches: exactly one active session after EVERY switch (violations=\(invariantViolations))")
    check(iphone.startCallCount == 25 && glasses.startCallCount == 25, "no double-start: 25+25 starts for 50 switches (got \(iphone.startCallCount)+\(glasses.startCallCount))")
    check(iphone.stopCallCount == 25 && glasses.stopCallCount == 24, "every switch tore down the previous source (stops \(iphone.stopCallCount)+\(glasses.stopCallCount))")
    check(coordinator.activeSourceType == .rayBan, "final active source is the last requested (.rayBan)")

    // Event-trace replay: zombie/double-start detector.
    var running: FrameSourceType?
    var traceViolations = 0
    for event in log.events where !event.contains("captureHighResPhoto") {
        let parts = event.split(separator: ".", maxSplits: 1)
        guard parts.count == 2 else { traceViolations += 1; continue }
        let type: FrameSourceType = (String(parts[0]) == "iPhone Camera") ? .iPhone : .rayBan
        if String(parts[1]) == "start" {
            if running != nil { traceViolations += 1 } // start while another source runs
            running = type
        } else {
            if running != type { traceViolations += 1 } // stop without matching start
            running = nil
        }
    }
    check(traceViolations == 0, "event trace: no double-start, no orphan stop (violations=\(traceViolations))")
    check(running == .rayBan, "event trace final state: last source active (zombies=0)")

    // Stable allocation: buffer counters grew linearly with deliveries (25 each).
    check(iphone.frameBufferCount == 25 && glasses.frameBufferCount == 25,
          "frame buffers linear/bounded after 50 switches (iphone=\(iphone.frameBufferCount) glasses=\(glasses.frameBufferCount))")

    // Full teardown returns to baseline.
    coordinator.stopAll()
    check(!iphone.isRunning && !glasses.isRunning, "stopAll(): zero running sessions (baseline restored)")

    // (b) JPEG validity probe through the fake pipeline snap path.
    #if canImport(ImageIO)
    if let jpeg = makeJPEG() {
        glasses.photoResult = jpeg
        try? coordinator.activate(.rayBan)
        let snap = await coordinator.captureHighResPhoto()
        if let snap {
            let s = inspectJPEG([UInt8](snap))
            check(s.soi && s.appn && s.eoi, "JPEG probe: snap bytes pass SOI+APPn+EOI structural check")
            check(jpegDecodes(snap), "JPEG probe: snap bytes decode via ImageIO")
        } else {
            failures += 1
            print("FAIL  JPEG probe: snap returned nil")
        }
        // Negative control: non-JPEG bytes fail the structural check.
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let ns = inspectJPEG([UInt8](png))
        check(!ns.soi, "JPEG probe: PNG-magic negative control rejected")
    } else {
        print("SKIP  JPEG probe: ImageIO encode unavailable on this platform")
    }
    #else
    print("SKIP  JPEG probe: ImageIO unavailable")
    #endif

    print(failures == 0 ? "PROBE RESULT: ALL PASS" : "PROBE RESULT: \(failures) FAILURE(S)")
}

await runStressProbe()
exit(failures == 0 ? 0 : 1)