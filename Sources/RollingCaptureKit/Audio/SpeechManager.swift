import Foundation
import Speech
import AVFoundation
import os

// MARK: - Audio Player for Local Server WAV/MP3 data

public class AudioDataPlayer: NSObject, AVAudioPlayerDelegate {
    public static let shared = AudioDataPlayer()
    private var player: AVAudioPlayer?
    private var completion: (() -> Void)?
    /// P4-T2: pending pipeline playback (SpeechPipeline WAVPlaying). The completion-only
    /// API cannot distinguish "played" from "init failed", and stop() must not orphan a
    /// waiter — the pipeline needs failure/cancellation awareness (contract: TTS failure
    /// → text only, never silent fake audio). All access is main-actor (callers:
    /// SpeechManager + @MainActor pipeline; delegate callbacks hop via Task { @MainActor }).
    private var feedbackContinuation: CheckedContinuation<Void, Error>?

    public func play(data: Data, completion: @escaping () -> Void) {
        self.completion = nil
        player?.stop()
        player = nil

        self.completion = completion
        do {
            #if os(iOS)
            try? AudioSessionManager.shared.configureForVoiceChat()
            #endif

            player = try AVAudioPlayer(data: data)
            player?.delegate = self
            player?.prepareToPlay()
            player?.play()
        } catch {
            print("[AudioPlayer] Error: \(error.localizedDescription)")
            let cb = self.completion
            self.completion = nil
            cb?()
        }
    }

    /// P4-T2 pipeline playback: same lifecycle as play(data:completion:) but reports
    /// init/playback failure (throws) instead of silently completing. Barge-in stop()
    /// resumes the waiter with cancellation — never orphaned, never fake audio success.
    @MainActor
    public func playWithFeedback(data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            player?.stop()
            player = nil
            completion = nil
            feedbackContinuation = continuation
            do {
                #if os(iOS)
                try? AudioSessionManager.shared.configureForVoiceChat()
                #endif

                let newPlayer = try AVAudioPlayer(data: data)
                newPlayer.delegate = self
                newPlayer.prepareToPlay()
                newPlayer.play()
                player = newPlayer
            } catch {
                feedbackContinuation = nil
                continuation.resume(throwing: error)
            }
        }
    }

    /// Manual stop/interrupt MUST NOT invoke the didFinish auto-listen callback.
    public func stop() {
        completion = nil
        if let feedback = feedbackContinuation {
            feedbackContinuation = nil
            feedback.resume(throwing: CancellationError()) // barge-in: pipeline stays silent
        }
        player?.stop()
        player = nil
    }

    public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            if let feedback = self.feedbackContinuation {
                self.feedbackContinuation = nil
                if flag {
                    feedback.resume()
                } else {
                    feedback.resume(throwing: AudioPlaybackError.playbackFailed)
                }
                return
            }
            let cb = self.completion
            self.completion = nil
            cb?()
        }
    }
}

/// P4-T2: playback failure signal for the pipeline (didFinish with successfully=false).
public enum AudioPlaybackError: Error {
    case playbackFailed
}

// MARK: - 16kHz Mono PCM WAV Encoder for Local Cohere Transcribe 2 Server-STT

// P2-T1 adaptation: `private` → internal (test seam) so the macOS
// characterization tests can pin PCM encoding via @testable import.
enum WAVEncoder {
    static func encodePCM16Mono(samples: [Int16], sampleRate: UInt32 = 16000) -> Data {
        let dataByteCount = UInt32(samples.count * MemoryLayout<Int16>.size)
        let chunkSize = 36 + dataByteCount
        let byteRate = sampleRate * 2
        let blockAlign: UInt16 = 2
        let bitsPerSample: UInt16 = 16

        var data = Data(capacity: Int(44 + dataByteCount))
        data.append(contentsOf: "RIFF".utf8)
        appendLE(&data, chunkSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLE(&data, UInt32(16))
        appendLE(&data, UInt16(1))
        appendLE(&data, UInt16(1))
        appendLE(&data, sampleRate)
        appendLE(&data, byteRate)
        appendLE(&data, blockAlign)
        appendLE(&data, bitsPerSample)
        data.append(contentsOf: "data".utf8)
        appendLE(&data, dataByteCount)

        samples.withUnsafeBufferPointer { ptr in
            if let base = ptr.baseAddress {
                data.append(UnsafeBufferPointer(
                    start: UnsafeRawPointer(base).assumingMemoryBound(to: UInt8.self),
                    count: Int(dataByteCount)
                ))
            }
        }
        return data
    }

    private static func appendLE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}

// MARK: - Thread-Safe FIFO Audio Capture State (with 250ms pre-roll)

// P4-T2: the VAD/clip state machine moved verbatim to VADClipProcessor (SpeechPipeline.swift,
// P5-T1 handoff item 8 — the VAD → 16kHz PCM → upload chain is now testable/consumed).
private struct CaptureBufferState: Sendable {
    var active: Bool = false
    var vad = VADClipProcessor()
}

// MARK: - Speech Manager (Local Cohere 2 Server-STT + On-Device Apple Fallback + Greek/EN TTS)

@MainActor
public class SpeechManager: NSObject, ObservableObject {
    @Published public var transcribedText: String = ""
    @Published public var isListening: Bool = false
    @Published public var isSpeaking: Bool = false

    // STT Config
    private var useServerSTT: Bool = true
    private var sttLocaleId: String = "el-GR"
    private var speechRecognizer: SFSpeechRecognizer? = SFSpeechRecognizer(locale: Locale(identifier: "el-GR"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private var shouldAutoRestartSTT = false
    private var appleSTTRetryCount = 0

    // P4-T2 server-STT seam (contract: server STT → Apple fallback). nil client →
    // legacy turn flow (onAudioUtterance → ViewModel uploads via /upload). The app
    // layer injects HTTPBridgeSTTClient (or a fake in tests) via configureServerSTT.
    private var serverSTTClient: ServerSTTTranscribing?
    private var serverSTTTimeout: TimeInterval = ServerSTTPipeline.defaultTimeout

    // Thread-safe FIFO capture state for Cohere 2 Server-STT (accessed synchronously on CoreAudio thread)
    private nonisolated let captureState = OSAllocatedUnfairLock(initialState: CaptureBufferState())
    private let targetAudioFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    private let vadEnergyThreshold: Float = 0.018

    // Tracked remote TTS fetch task (cancelled immediately on barge-in)
    private var remoteAudioTask: Task<Void, Never>?

    // Fallback TTS — Apple AVSpeechSynthesizer (Greek + English auto-detect)
    private let appleSynthesizer = AVSpeechSynthesizer()

    // Pause detection & callbacks
    private var silenceTimer: Timer?
    private var pauseThreshold: TimeInterval = 1.4
    public var onSpeechPause: ((String) -> Void)?
    public var onAudioUtterance: ((Data) -> Void)?
    public var onSpeechFinished: (() -> Void)?

    public override init() {
        super.init()
        appleSynthesizer.delegate = self
    }

    // MARK: - Configuration

    public func configureSTT(useServerSTT: Bool, locale: String) {
        self.useServerSTT = useServerSTT
        self.sttLocaleId = locale
        // P4-T2 contract (language el-GR/en-US auto): "auto"/empty resolves to the first
        // available of el-GR, en-US; explicit locales keep the pre-P4-T2 behavior
        // (en-US fallback when the requested recognizer cannot be constructed).
        let resolved = SpeechLanguageDetector.resolveSTTLocale(locale) { id in
            SFSpeechRecognizer(locale: Locale(identifier: id)) != nil
        }
        self.speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: resolved ?? "en-US"))
    }

    /// P4-T2: configure the server-STT bridge client (contract: server STT → Apple
    /// fallback). Passing nil restores the legacy turn flow (onAudioUtterance →
    /// ViewModel /upload). The timeout bounds one /transcribe attempt client-side.
    public func configureServerSTT(
        client: ServerSTTTranscribing?,
        timeout: TimeInterval = ServerSTTPipeline.defaultTimeout
    ) {
        self.serverSTTClient = client
        self.serverSTTTimeout = timeout
    }

    public func setPauseThreshold(_ threshold: TimeInterval) {
        pauseThreshold = max(0.6, threshold)
    }

    // MARK: - Authorization

    public func requestAuthorization() async -> Bool {
        let micGranted = await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
        if useServerSTT {
            return micGranted
        }
        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        return micGranted && speechStatus == .authorized
    }

    // MARK: - Listening (Server-STT via Cohere 2 OR On-Device Apple STT)

    public func startListening() throws {
        if isSpeaking {
            stopSpeaking()
        }
        stopListening()

        #if os(iOS)
        try? AudioSessionManager.shared.configureForVoiceChat()
        #endif
        audioEngine.reset()

        if useServerSTT {
            try startServerSTTRecording()
        } else {
            try startAppleOnDeviceSTT()
        }
    }

    private func startServerSTTRecording() throws {
        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        guard recordingFormat.channelCount > 0, recordingFormat.sampleRate > 0 else {
            throw NSError(domain: "SpeechManager", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "Audio input not ready — try again"])
        }

        // Capture converter & targetFormat by value so CoreAudio thread never touches MainActor state
        guard let converter = AVAudioConverter(from: recordingFormat, to: targetAudioFormat) else {
            throw NSError(domain: "SpeechManager", code: -4,
                          userInfo: [NSLocalizedDescriptionKey: "Could not create 16kHz audio converter"])
        }
        let dstFormat = targetAudioFormat
        let threshold = vadEnergyThreshold
        let lock = captureState

        lock.withLock { state in
            state.active = true
            state.vad = VADClipProcessor() // fresh VAD state per listening session
        }

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: recordingFormat) { [weak self] buffer, _ in
            let rms = Self.computeRMS(buffer: buffer)
            let ratio = 16000.0 / recordingFormat.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
            var pcmChunk: [Int16] = []

            if let outBuf = AVAudioPCMBuffer(pcmFormat: dstFormat, frameCapacity: capacity) {
                var consumed = false
                var err: NSError?
                converter.convert(to: outBuf, error: &err) { _, outStatus in
                    if consumed {
                        outStatus.pointee = .noDataNow
                        return nil
                    }
                    consumed = true
                    outStatus.pointee = .haveData
                    return buffer
                }
                if let ch = outBuf.int16ChannelData?[0], outBuf.frameLength > 0 {
                    pcmChunk = Array(UnsafeBufferPointer(start: ch, count: Int(outBuf.frameLength)))
                }
            }

            // Strictly FIFO synchronous accumulation inside OSAllocatedUnfairLock —
            // VAD state machine extracted verbatim to VADClipProcessor (P4-T2; the
            // pre-extraction inline logic is pinned behavior-identical by
            // SpeechPipelineTests section E).
            let immutableChunk = pcmChunk
            let event: VADClipProcessor.Event = lock.withLock { state in
                state.vad.feed(
                    rms: rms, threshold: threshold, chunk: immutableChunk, active: state.active)
            }

            if event.started || event.voiced || event.hitMax {
                Task { @MainActor [weak self] in
                    guard let self, self.isListening else { return }
                    if event.started {
                        self.transcribedText = "Ακούω (Cohere 2)..."
                    }
                    if event.hitMax {
                        self.finalizeServerSTTClip()
                    } else if event.voiced {
                        self.resetSilenceTimer()
                    }
                }
            }
        }

        audioEngine.prepare()
        try audioEngine.start()
        isListening = true
        transcribedText = ""
    }

    private func finalizeServerSTTClip() {
        let samples: [Int16] = captureState.withLock { state in
            let out = state.vad.finalizeClip()
            if !out.isEmpty {
                // Clip ≥ minClipSamples (0.4s): release the capture buffers; listening
                // is stopped below (the session owner releases the mic claim).
                state.active = false
            }
            return out
        }

        guard !samples.isEmpty else {
            // Brief noise (<0.4s): keep microphone alive instead of killing listening!
            transcribedText = ""
            return
        }
        stopListening()
        let wav = WAVEncoder.encodePCM16Mono(samples: samples, sampleRate: 16000)

        // P4-T2 contract: server STT → Apple fallback. With a configured bridge client,
        // transcribe via /transcribe here; failure/timeout/empty → on-device Apple STT.
        // Without a client: legacy turn flow (ViewModel uploads via /upload → Hermes).
        if let client = serverSTTClient {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let outcome = await ServerSTTPipeline.classify(
                    wavData: wav,
                    language: self.sttLocaleId,
                    timeout: self.serverSTTTimeout,
                    client: client)
                switch outcome {
                case .transcript(let text, _):
                    self.transcribedText = text
                    self.onSpeechPause?(text)
                case .fallbackRequired:
                    // Bridge down/timeout/empty → Apple on-device fallback (contract).
                    try? self.startAppleOnDeviceSTT()
                }
            }
        } else {
            onAudioUtterance?(wav)
        }
    }

    private func startAppleOnDeviceSTT() throws {
        guard let recognizer = speechRecognizer else {
            throw NSError(domain: "SpeechManager", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "Speech recognizer unavailable"])
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        // Local-first hard rule: NEVER silently send audio to Apple cloud servers.
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        } else {
            throw NSError(domain: "SpeechManager", code: -3,
                          userInfo: [NSLocalizedDescriptionKey: "On-device STT pack missing for \(sttLocaleId). Enable Local Server STT (Cohere 2) in Settings."])
        }

        recognitionRequest = request
        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        guard recordingFormat.channelCount > 0, recordingFormat.sampleRate > 0 else {
            throw NSError(domain: "SpeechManager", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "Audio input not ready — try again"])
        }

        // Capture local `request` directly instead of reading MainActor `self?.recognitionRequest`
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: recordingFormat) { buffer, _ in
            request.append(buffer)
        }

        audioEngine.prepare()
        try audioEngine.start()
        shouldAutoRestartSTT = true
        appleSTTRetryCount = 0

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let result {
                    self.appleSTTRetryCount = 0
                    self.transcribedText = result.bestTranscription.formattedString
                    self.resetSilenceTimer()
                    if result.isFinal { self.handleFinalResult() }
                }
                if let error {
                    print("[Speech] Apple STT task ended: \(error.localizedDescription)")
                    let hadText = !self.transcribedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    if hadText {
                        self.handleFinalResult()
                    } else if self.shouldAutoRestartSTT && self.isListening && self.appleSTTRetryCount < 3 {
                        self.appleSTTRetryCount += 1
                        let allowRestart = self.shouldAutoRestartSTT
                        self.stopListening()
                        self.shouldAutoRestartSTT = allowRestart
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                            guard let self, self.shouldAutoRestartSTT else { return }
                            try? self.startListening()
                        }
                    } else {
                        self.stopListening()
                    }
                }
            }
        }

        isListening = true
        transcribedText = ""
    }

    public func stopListening() {
        shouldAutoRestartSTT = false
        silenceTimer?.invalidate()
        silenceTimer = nil
        captureState.withLock { state in
            state.active = false
            state.vad = VADClipProcessor() // full reset — no stale clip survives stop
        }
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isListening = false
    }

    private func resetSilenceTimer() {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: pauseThreshold, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.handleSpeechPause() }
        }
    }

    private func handleSpeechPause() {
        if useServerSTT {
            let hasSpeech = captureState.withLock { $0.vad.speechDetected }
            if hasSpeech {
                finalizeServerSTTClip()
            }
            return
        }
        let text = transcribedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        stopListening()
        onSpeechPause?(text)
    }

    private func handleFinalResult() {
        let text = transcribedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        stopListening()
        onSpeechPause?(text)
    }

    nonisolated private static func computeRMS(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let count = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<count {
            let s = channelData[i]
            sum += s * s
        }
        return sqrt(sum / Float(count))
    }

    // MARK: - TTS (Local Mac Chatterbox v3 WAV OR On-Device Apple Greek/EN Fallback)

    public func speak(_ text: String) {
        remoteAudioTask?.cancel()
        remoteAudioTask = nil
        isSpeaking = true
        speakWithApple(text)
    }

    public func stopSpeaking() {
        remoteAudioTask?.cancel()
        remoteAudioTask = nil
        AudioDataPlayer.shared.stop()
        appleSynthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
    }

    public func playRemoteAudio(url: URL, token: String = "", fallbackText: String? = nil, completion: @escaping () -> Void) {
        remoteAudioTask?.cancel()
        isSpeaking = true
        // P4-T2: the fallback ordering (bridge Chatterbox audio → Apple device voice →
        // text-only) runs through the tested TTSPipeline (SpeechPipeline.swift).
        // Production conformers: URLSession fetcher (15s, Bearer header — parity with
        // the pre-P4-T2 request) + AudioDataPlayer sink (failure-aware) + Apple speaker.
        let pipeline = TTSPipeline(
            fetcher: URLSessionBridgeAudioFetcher(),
            deviceSpeaker: AppleDeviceSpeaker(synthesizer: appleSynthesizer),
            player: AudioDataPlayerWAVOutput())
        remoteAudioTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await pipeline.playReplyAudio(url: url, token: token, fallbackText: fallbackText)
            guard !Task.isCancelled else { return } // parity: cancellation stays silent (no completion)
            switch outcome {
            case .bridgeAudioPlayed:
                print("[Speech] Playing local server TTS via bridge audio URL")
                self.isSpeaking = false
                self.onSpeechFinished?()
                completion()
            case .deviceVoiceSpoken:
                break // parity: Apple fallback lifecycle — delegate resets isSpeaking; no completion
            case .textOnly:
                // Contract: TTS failure → text only (never crash, never fake audio).
                self.isSpeaking = false
                completion()
            }
        }
    }

    private func speakWithApple(_ text: String) {
        #if os(iOS)
        try? AudioSessionManager.shared.configureForVoiceChat()
        #endif

        // P4-T2: shared with the pipeline's device fallback (DRY) — language auto
        // (el-GR/en-US) + premium/enhanced voice selection, parity with the pre-P4-T2 logic.
        AppleDeviceSpeaker(synthesizer: appleSynthesizer).speak(
            text: text,
            language: SpeechLanguageDetector.locale(for: text))
    }
}

// MARK: - AVSpeechSynthesizerDelegate

extension SpeechManager: AVSpeechSynthesizerDelegate {
    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
            self.onSpeechFinished?()
        }
    }

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechSynthesizer) {
        Task { @MainActor in self.isSpeaking = false }
    }
}
