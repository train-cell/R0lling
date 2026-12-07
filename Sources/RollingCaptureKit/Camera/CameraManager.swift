import Foundation
import AVFoundation
#if canImport(UIKit)
import UIKit
#endif
import os
import OSLog

private struct CameraCaptureState: Sendable {
    var frameInterval: TimeInterval = 1.0
    var jpegQuality: CGFloat = 0.72
    var lastCaptureTime: Date = .distantPast
    var lastCodeValue: String?
    var lastCodeTime: Date = .distantPast
}

// MARK: - Detected Code Model

public struct DetectedCode: Equatable {
    public let type: String
    public let value: String
    public let timestamp: Date

    public static func == (lhs: DetectedCode, rhs: DetectedCode) -> Bool {
        lhs.type == rhs.type && lhs.value == rhs.value
    }
}

// MARK: - Camera Manager

// Platform guard (P2-T1 adaptation): the manager and its delegate extensions
// depend on UIKit (UIImage, UIImpactFeedbackGenerator). DetectedCode and
// CameraError below stay unguarded (pure Foundation) for the macOS build.
#if canImport(UIKit)
public class CameraManager: NSObject, ObservableObject, FrameSource {
    @Published public var latestFrame: Data?
    @Published public var latestImage: UIImage?
    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var connectionStatus: FrameSourceStatus = .disconnected
    @Published public var frameCount: Int = 0
    @Published public var lastDetectedCode: DetectedCode?

    public let sourceType: FrameSourceType = .iPhone

    public let captureSession = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let metadataOutput = AVCaptureMetadataOutput()
    private let processingQueue = DispatchQueue(label: "camera.processing", qos: .userInitiated)
    private let metadataQueue = DispatchQueue(label: "camera.metadata")
    private nonisolated let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private nonisolated let maxFrameDimension: CGFloat = 1024
    private nonisolated let captureState = OSAllocatedUnfairLock(initialState: CameraCaptureState())
    private nonisolated let codeDebounceInterval: TimeInterval = 3.0
    private var isConfigured = false

    // Supported barcode types
    private let supportedCodeTypes: [AVMetadataObject.ObjectType] = [
        .qr,
        .ean13,
        .ean8,
        .code128,
        .code39,
        .upce,
        .pdf417,
        .aztec,
        .dataMatrix
    ]

    public func configure(frameInterval: TimeInterval = 1.0, jpegQuality: CGFloat = 0.72) {
        captureState.withLock { state in
            state.frameInterval = frameInterval
            state.jpegQuality = jpegQuality
        }
    }

    public func start() throws {
        guard !isRunning else { return }

        if !isConfigured {
            captureSession.beginConfiguration()
            // Use 1080p for sharp preview
            captureSession.sessionPreset = .hd1920x1080

            // Clear any existing inputs/outputs
            for input in captureSession.inputs {
                captureSession.removeInput(input)
            }
            for output in captureSession.outputs {
                captureSession.removeOutput(output)
            }

            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: camera) else {
                captureSession.commitConfiguration()
                throw CameraError.noCameraAvailable
            }

            // Set 30fps on the camera device
            do {
                try camera.lockForConfiguration()
                camera.activeVideoMinFrameDuration = CMTimeMake(value: 1, timescale: 30)
                camera.activeVideoMaxFrameDuration = CMTimeMake(value: 1, timescale: 30)
                // Enable auto-focus for clarity
                if camera.isFocusModeSupported(.continuousAutoFocus) {
                    camera.focusMode = .continuousAutoFocus
                }
                // Enable auto-exposure
                if camera.isExposureModeSupported(.continuousAutoExposure) {
                    camera.exposureMode = .continuousAutoExposure
                }
                camera.unlockForConfiguration()
            } catch {
                print("[Camera] Could not configure device: \(error)")
            }

            if captureSession.canAddInput(input) {
                captureSession.addInput(input)
            }

            // Video output for frame capture
            videoOutput.setSampleBufferDelegate(self, queue: processingQueue)
            videoOutput.alwaysDiscardsLateVideoFrames = true
            // Request high-quality pixel format
            videoOutput.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]

            if captureSession.canAddOutput(videoOutput) {
                captureSession.addOutput(videoOutput)
            }

            // Metadata output for QR/barcode detection
            if captureSession.canAddOutput(metadataOutput) {
                captureSession.addOutput(metadataOutput)
                metadataOutput.setMetadataObjectsDelegate(self, queue: metadataQueue)
                // Only set types that the output actually supports
                let available = metadataOutput.availableMetadataObjectTypes
                let desired = supportedCodeTypes.filter { available.contains($0) }
                metadataOutput.metadataObjectTypes = desired
                print("[Camera] QR/Barcode detection enabled for: \(desired.map { $0.rawValue })")
            }

            captureSession.commitConfiguration()
            isConfigured = true
        }

        connectionStatus = .connecting
        let session = captureSession
        let interval = captureState.withLock { $0.frameInterval }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            session.startRunning()
            DispatchQueue.main.async {
                self?.isRunning = true
                self?.connectionStatus = .connected
                print("[Camera] Started — capturing frames every \(interval)s")
            }
        }
    }

    public func stop() {
        guard isRunning else { return }
        captureSession.stopRunning()
        isRunning = false
        connectionStatus = .disconnected
    }

    public func consumeFrame() -> Data? {
        // Return latest frame but DON'T nil it — keep it available
        // until a new frame replaces it
        let frame = latestFrame
        if frame != nil {
            print("[Camera] Consuming frame (\(frame!.count) bytes)")
        } else {
            print("[Camera] No frame available to consume")
        }
        return frame
    }
}

// MARK: - Video Frame Capture

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    public nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Date()
        let quality: CGFloat? = captureState.withLock { state in
            guard now.timeIntervalSince(state.lastCaptureTime) >= state.frameInterval else { return nil }
            state.lastCaptureTime = now
            return state.jpegQuality
        }
        guard let jpegQuality = quality else { return }

        guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let ciImage = CIImage(cvPixelBuffer: imageBuffer)
        let extent = ciImage.extent
        let longest = max(extent.width, extent.height)
        let scaledImage: CIImage
        if longest > maxFrameDimension {
            let scale = maxFrameDimension / longest
            scaledImage = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        } else {
            scaledImage = ciImage
        }
        guard let cgImage = ciContext.createCGImage(scaledImage, from: scaledImage.extent) else { return }

        let uiImage = UIImage(cgImage: cgImage)
        guard let jpegData = uiImage.jpegData(compressionQuality: jpegQuality) else { return }

        Task { @MainActor [weak self] in
            self?.latestFrame = jpegData
            self?.latestImage = uiImage
            self?.frameCount += 1
        }
    }
}

// MARK: - QR/Barcode Metadata Detection

extension CameraManager: AVCaptureMetadataOutputObjectsDelegate {
    // P12-T6 F-P12T2-2: QR/barcode CONTENT is user-adjacent — os_log .private only,
    // never print() (console/sysdiagnose leak; P12-T2 item 5 / P12-T5 carry).
    private static let logger = Logger(subsystem: "com.personal.r0lling", category: "CameraMetadata")

    public nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let metadataObject = metadataObjects.first,
              let readableObject = metadataObject as? AVMetadataMachineReadableCodeObject,
              let stringValue = readableObject.stringValue else { return }

        let now = Date()
        let codeType = readableObject.type.rawValue

        let accepted: Bool = captureState.withLock { state in
            if stringValue == state.lastCodeValue && now.timeIntervalSince(state.lastCodeTime) < codeDebounceInterval {
                return false
            }
            state.lastCodeValue = stringValue
            state.lastCodeTime = now
            return true
        }
        guard accepted else { return }

        let detected = DetectedCode(
            type: codeType,
            value: stringValue,
            timestamp: now
        )

        Self.logger.debug("Detected metadata code: type=\(codeType, privacy: .public) value=\(stringValue.prefix(100), privacy: .private)")

        Task { @MainActor [weak self] in
            self?.lastDetectedCode = detected
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }
}
#endif

// MARK: - Camera Error

public enum CameraError: LocalizedError {
    case noCameraAvailable

    public var errorDescription: String? {
        switch self {
        case .noCameraAvailable:
            return "No camera available on this device"
        }
    }
}
