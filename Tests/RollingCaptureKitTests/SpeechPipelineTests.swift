import XCTest
@testable import RollingCaptureKit

// P4-T2 STT/TTS pipeline tests (master plan §8 P4-T2 contract):
//   Server STT → Apple fallback → TTS (Chatterbox/iOS). Language el-GR/en-US auto;
//   bridge down → Apple fallback; TTS failure → text only (never crash, never silent
//   fake audio). Depends on P4-T1 (single session owner) + P5-T1 (transport seam).
//
// Everything here runs on macOS against INJECTED FAKES (R9 — the production seams are
// read from Sources/RollingCaptureKit/Audio/SpeechPipeline.swift; iOS-only runtime APIs
// stay behind seams). The VAD tests pin the extracted VADClipProcessor — the same state
// machine that feeds SpeechManager's CoreAudio tap (P5-T1 handoff item 8: the
// VAD → 16kHz PCM → transport-upload chain is now consumed and testable).
//
// Server wire contract (READ-ONLY oracle, bridge/server.py handle_transcribe :848-897 +
// bridge/audio_worker.py handle_transcribe :146-185): POST /transcribe multipart with
// parts `language` + `audio`/`file`; response {ok, engine, text, language, ms} on 200,
// {error} on 4xx/5xx. The request-format tests below are the client-side contract-diff
// pins for the G4(a) black-box probe against :18799 (R14 — never :18790).

private let dummyToken = "dummy-token-not-real" // R7: dummy tokens only

// MARK: - Fakes (injected at the seams; no network, no mic, no synthesizer)

private final class FakeSTTClient: ServerSTTTranscribing, @unchecked Sendable {
    enum Behavior {
        case result(ServerSTTResult)
        case failure(Error)
        case delay(TimeInterval, ServerSTTResult) // simulates a slow/unresponsive bridge
    }

    private let lock = NSLock()
    private let behavior: Behavior
    private var recorded: [(wavBytes: Int, language: String)] = []

    init(behavior: Behavior) { self.behavior = behavior }

    var calls: [(wavBytes: Int, language: String)] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    func transcribe(wavData: Data, language: String) async throws -> ServerSTTResult {
        lock.lock()
        recorded.append((wavData.count, language))
        lock.unlock()
        switch behavior {
        case .result(let value): return value
        case .failure(let error): throw error
        case .delay(let seconds, let value):
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            return value
        }
    }
}

private final class RequestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [URLRequest] = []

    func record(_ request: URLRequest) {
        lock.lock(); requests.append(request); lock.unlock()
    }

    func single() throws -> URLRequest {
        lock.lock(); defer { lock.unlock() }
        XCTAssertEqual(requests.count, 1)
        return try XCTUnwrap(requests.first)
    }
}

private final class FakeFetcher: BridgeAudioFetching, @unchecked Sendable {
    enum Behavior { case success(Data); case failure(Error) }
    private let lock = NSLock()
    private let behavior: Behavior
    private var recorded: [(url: String, token: String)] = []

    init(behavior: Behavior) { self.behavior = behavior }

    var calls: [(url: String, token: String)] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    func fetch(url: URL, token: String) async throws -> Data {
        lock.lock(); recorded.append((url.absoluteString, token)); lock.unlock()
        switch behavior {
        case .success(let data): return data
        case .failure(let error): throw error
        }
    }
}

private final class FakeDeviceSpeaker: DeviceSpeechSpeaking {
    private let lock = NSLock()
    private let succeeds: Bool
    private var recorded: [(text: String, language: String)] = []

    init(succeeds: Bool) { self.succeeds = succeeds }

    var calls: [(text: String, language: String)] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    @discardableResult
    func speak(text: String, language: String) -> Bool {
        lock.lock(); recorded.append((text, language)); lock.unlock()
        return succeeds
    }
}

private final class FakePlayer: WAVPlaying {
    private let lock = NSLock()
    private var failure: Error?
    private var recorded: [Data] = []

    init(fails: Bool = false) { self.failure = fails ? FakeTTSError.playbackFailed : nil }

    var played: [Data] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    func play(wavData: Data) async throws {
        lock.lock()
        if let failure { lock.unlock(); throw failure }
        recorded.append(wavData)
        lock.unlock()
    }

    enum FakeTTSError: Error { case playbackFailed }
}

private final class FakeProvider: TTSAudioProviding, @unchecked Sendable {
    enum Behavior { case success(Data); case failure(Error) }
    private let lock = NSLock()
    private let behavior: Behavior
    private var recorded: [(text: String, language: String)] = []

    init(behavior: Behavior) { self.behavior = behavior }

    var calls: [(text: String, language: String)] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    func synthesize(text: String, language: String) async throws -> Data {
        lock.lock(); recorded.append((text, language)); lock.unlock()
        switch behavior {
        case .success(let data): return data
        case .failure(let error): throw error
        }
    }
}

/// Ordered trace of seam calls (fetch-before-play ordering proofs).
private final class CallTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []

    func append(_ entry: String) {
        lock.lock(); entries.append(entry); lock.unlock()
    }

    var all: [String] {
        lock.lock(); defer { lock.unlock() }
        return entries
    }
}

private struct TracedFetcher: BridgeAudioFetching {
    let trace: CallTrace
    func fetch(url: URL, token: String) async throws -> Data {
        trace.append("fetch:\(url.lastPathComponent)")
        return Data([0x52, 0x49, 0x46, 0x46]) // "RIFF" — non-empty payload
    }
}

private struct TracedPlayer: WAVPlaying {
    let trace: CallTrace
    @MainActor func play(wavData: Data) async throws { trace.append("play:\(wavData.count)") }
}

// Small valid 16kHz mono PCM WAV used as pipeline payload.
private let smallWAV = WAVEncoder.encodePCM16Mono(samples: [1, 2, 3, 4], sampleRate: 16000)

// MARK: - Tests

final class SpeechPipelineTests: XCTestCase {

    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Tests/RollingCaptureKitTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repository root
    }

    private func sourceContent(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func slice(_ content: String, from startMarker: String, to endMarker: String) -> String? {
        guard let start = content.range(of: startMarker),
              let end = content.range(of: endMarker, range: start.upperBound..<content.endIndex)
        else { return nil }
        return String(content[start.lowerBound..<end.lowerBound])
    }

    // MARK: A. Language auto-detection (contract: el-GR/en-US auto)

    func testGreekTextDetectsElGR() {
        XCTAssertTrue(SpeechLanguageDetector.containsGreek("Γειά σου κόσμε"))
        XCTAssertEqual(SpeechLanguageDetector.locale(for: "Γειά σου κόσμε"), "el-GR")
        // Mixed script with Greek letters → el-GR (any Greek scalar triggers).
        XCTAssertEqual(SpeechLanguageDetector.locale(for: "Hello κόσμε"), "el-GR")
    }

    func testLatinTextDetectsEnUS() {
        XCTAssertFalse(SpeechLanguageDetector.containsGreek("Hello world"))
        XCTAssertEqual(SpeechLanguageDetector.locale(for: "Hello world"), "en-US")
        // Polytonic Greek (Greek Extended block 0x1F00-0x1FFF) also counts as Greek.
        XCTAssertTrue(SpeechLanguageDetector.containsGreek("ἄνθρωπε"))
        XCTAssertEqual(SpeechLanguageDetector.locale(for: "ἄνθρωπε"), "el-GR")
    }

    func testResolveSTTLocaleAutoAndExplicit() {
        // "auto" → first available of el-GR / en-US.
        XCTAssertEqual(
            SpeechLanguageDetector.resolveSTTLocale("auto") { $0 == "el-GR" }, "el-GR")
        XCTAssertEqual(
            SpeechLanguageDetector.resolveSTTLocale("auto") { $0 == "en-US" }, "en-US")
        // Empty string behaves like "auto".
        XCTAssertEqual(
            SpeechLanguageDetector.resolveSTTLocale("") { _ in true }, "el-GR")
        // Explicit available locale → itself.
        XCTAssertEqual(
            SpeechLanguageDetector.resolveSTTLocale("en-US") { $0 == "en-US" }, "en-US")
        // Explicit unavailable locale → nil (caller applies its own fallback).
        XCTAssertNil(
            SpeechLanguageDetector.resolveSTTLocale("de-DE") { $0 == "el-GR" || $0 == "en-US" })
        // Nothing available → nil.
        XCTAssertNil(SpeechLanguageDetector.resolveSTTLocale("auto") { _ in false })
    }

    // MARK: B. Server STT pipeline (success / empty / error / timeout / unconfigured)

    func testServerSTTSuccessReturnsTranscript() async {
        let client = FakeSTTClient(behavior: .result(
            ServerSTTResult(text: "Γειά σου", language: "el", engine: "cohere-transcribe-2")))
        let outcome = await ServerSTTPipeline.classify(
            wavData: smallWAV, language: "auto", timeout: 5, client: client)

        XCTAssertEqual(outcome, .transcript("Γειά σου", engine: "cohere-transcribe-2"))
        XCTAssertEqual(client.calls.count, 1)
        XCTAssertEqual(client.calls.first?.language, "auto")
        XCTAssertEqual(client.calls.first?.wavBytes, smallWAV.count)
    }

    func testServerSTTEmptyTranscriptRequiresFallback() async {
        // Contract: empty transcript (server heard nothing) → Apple fallback, not a
        // silent dead end. Whitespace-only counts as empty.
        for text in ["", "   ", "\n"] {
            let client = FakeSTTClient(behavior: .result(ServerSTTResult(text: text)))
            let outcome = await ServerSTTPipeline.classify(
                wavData: smallWAV, language: "auto", timeout: 5, client: client)
            XCTAssertEqual(outcome, .fallbackRequired(.emptyTranscript), "text=\(text.debugDescription)")
        }
    }

    func testServerSTTTransportErrorRequiresFallback() async {
        struct BridgeDown: Error {}
        let client = FakeSTTClient(behavior: .failure(BridgeDown()))
        let outcome = await ServerSTTPipeline.classify(
            wavData: smallWAV, language: "auto", timeout: 5, client: client)

        guard case .fallbackRequired(.transportFailed) = outcome else {
            return XCTFail("bridge-down must map to transportFailed fallback, got \(outcome)")
        }
        XCTAssertEqual(client.calls.count, 1)
    }

    func testServerSTTTimeoutRequiresFallback() async {
        // The fake sleeps 2s; the pipeline timeout is 0.2s → classify must return
        // .timedOut promptly (bounded wait — benchmark_methodology: no unbounded hangs).
        let client = FakeSTTClient(behavior: .delay(2.0, ServerSTTResult(text: "late")))
        let start = Date()
        let outcome = await ServerSTTPipeline.classify(
            wavData: smallWAV, language: "auto", timeout: 0.2, client: client)
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertEqual(outcome, .fallbackRequired(.timedOut))
        XCTAssertLessThan(elapsed, 1.5, "timeout must fire without waiting for the slow client")
        XCTAssertEqual(client.calls.count, 1)
    }

    func testServerSTTUnconfiguredClientRequiresFallback() async {
        // No bridge client configured → immediate Apple fallback (never a silent stall).
        let outcome = await ServerSTTPipeline.classify(
            wavData: smallWAV, language: "auto", timeout: 5, client: nil)
        guard case .fallbackRequired(.transportFailed) = outcome else {
            return XCTFail("unconfigured client must fall back, got \(outcome)")
        }
    }

    // MARK: C. HTTPBridgeSTTClient wire contract (client-side contract-diff for G4a)

    func testTranscribeRequestMatchesServerMultipartContract() async throws {
        let recorder = RequestRecorder()
        let client = HTTPBridgeSTTClient(
            baseURL: URL(string: "http://127.0.0.1:18799")!, // R14: test port, never :18790
            token: dummyToken,
            dataTask: { request in
                recorder.record(request)
                let response = HTTPURLResponse(
                    url: request.url!, statusCode: 200,
                    httpVersion: nil, headerFields: nil)!
                return (Data("{\"ok\":true,\"text\":\"x\"}".utf8), response)
            })

        _ = try await client.transcribe(wavData: smallWAV, language: "auto")
        let request = try recorder.single()

        // Endpoint + auth (token in header ONLY — R7).
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/transcribe")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(dummyToken)")

        // Multipart envelope with a boundary (server parses parts by NAME).
        let contentType = try XCTUnwrap(request.value(forHTTPHeaderField: "Content-Type"))
        XCTAssertTrue(contentType.hasPrefix("multipart/form-data; boundary="))
        let boundary = String(contentType.dropFirst("multipart/form-data; boundary=".count))
        XCTAssertFalse(boundary.isEmpty)

        // Byte-level body pins — server handle_transcribe reads `language` (text part)
        // and `audio`/`file` (bytes; .wav filename → pcm_s16le passthrough in
        // audio_worker._to_wav16k). Exact layout comes from the P5-T1-pinned
        // BridgeMultipartBody.audioBody builder (same bytes black-boxed on /upload).
        let body = try XCTUnwrap(request.httpBody)
        let bodyText = String(decoding: body, as: UTF8.self) // lossy — structural pins only
        XCTAssertTrue(bodyText.contains("Content-Disposition: form-data; name=\"language\"\r\n\r\nauto\r\n"),
            "server reads the `language` part (default auto)")
        XCTAssertTrue(bodyText.contains("Content-Disposition: form-data; name=\"audio\"; filename=\"utterance.wav\"\r\n"))
        XCTAssertTrue(bodyText.contains("Content-Type: audio/wav\r\n\r\n"))
        // The exact WAV payload bytes are present between the audio part header and the
        // closing boundary (byte-exact, not lossy-string based).
        let audioHeader = Data("Content-Type: audio/wav\r\n\r\n".utf8)
        let headerRange = try XCTUnwrap(body.range(of: audioHeader))
        let payloadStart = headerRange.upperBound
        XCTAssertEqual(body[payloadStart..<payloadStart + smallWAV.count], smallWAV,
            "the 16kHz PCM WAV bytes must reach the server unmodified")
        let closing = Data("\r\n--\(boundary)--\r\n".utf8)
        XCTAssertEqual(body.count, payloadStart + smallWAV.count + closing.count,
            "body = parts + audio bytes + closing boundary (no trailing garbage)")
    }

    func testTranscribeResponseParsingAndErrorMapping() async throws {
        func clientResponding(status: Int, json: String) -> HTTPBridgeSTTClient {
            HTTPBridgeSTTClient(
                baseURL: URL(string: "http://127.0.0.1:18799")!,
                token: dummyToken,
                dataTask: { request in
                    let response = HTTPURLResponse(
                        url: request.url!, statusCode: status,
                        httpVersion: nil, headerFields: nil)!
                    return (Data(json.utf8), response)
                })
        }

        // 200 + ok:true → parsed result.
        let ok = try await clientResponding(
            status: 200,
            json: "{\"ok\":true,\"engine\":\"cohere-transcribe-2\",\"text\":\"Γειά\",\"language\":\"el\",\"ms\":12}"
        ).transcribe(wavData: smallWAV, language: "auto")
        XCTAssertEqual(ok.text, "Γειά")
        XCTAssertEqual(ok.language, "el")
        XCTAssertEqual(ok.engine, "cohere-transcribe-2")

        // 200 + ok:false → serverReported error (structural message only).
        do {
            _ = try await clientResponding(status: 200, json: "{\"ok\":false,\"error\":\"Audio file not found\"}")
                .transcribe(wavData: smallWAV, language: "auto")
            XCTFail("ok:false must throw")
        } catch let error as HTTPBridgeSTTClient.BridgeSTTError {
            guard case .serverReported = error else { return XCTFail("expected serverReported, got \(error)") }
        }

        // 503 (worker unavailable) → httpStatus error.
        do {
            _ = try await clientResponding(status: 503, json: "{\"error\":\"local STT worker unavailable\"}")
                .transcribe(wavData: smallWAV, language: "auto")
            XCTFail("503 must throw")
        } catch let error as HTTPBridgeSTTClient.BridgeSTTError {
            guard case .httpStatus(503) = error else { return XCTFail("expected httpStatus(503), got \(error)") }
        }
    }

    // MARK: D. TTS pipeline (Chatterbox path → Apple fallback → text only)

    @MainActor
    func testReplyAudioBridgePathPlayedInOrder() async {
        let trace = CallTrace()
        let pipeline = TTSPipeline(
            fetcher: TracedFetcher(trace: trace),
            deviceSpeaker: FakeDeviceSpeaker(succeeds: true),
            player: TracedPlayer(trace: trace))

        let outcome = await pipeline.playReplyAudio(
            url: URL(string: "http://127.0.0.1:18799/files/abc.wav")!,
            token: dummyToken, fallbackText: "fallback text")

        XCTAssertEqual(outcome, .bridgeAudioPlayed)
        XCTAssertEqual(trace.all, ["fetch:abc.wav", "play:4"],
            "bridge audio must be fetched BEFORE playback (ordering pin)")
    }

    @MainActor
    func testReplyAudioFetchFailureFallsBackToDeviceVoice() async {
        struct FetchFailed: Error {}
        let speaker = FakeDeviceSpeaker(succeeds: true)
        let pipeline = TTSPipeline(
            fetcher: FakeFetcher(behavior: .failure(FetchFailed())),
            deviceSpeaker: speaker,
            player: FakePlayer())

        let outcome = await pipeline.playReplyAudio(
            url: URL(string: "http://127.0.0.1:18799/files/abc.wav")!,
            token: dummyToken, fallbackText: "Γειά σου κόσμε")

        XCTAssertEqual(outcome, .deviceVoiceSpoken)
        // Device fallback speaks the fallback text with auto-detected language.
        XCTAssertEqual(speaker.calls.map { "\($0.text)|\($0.language)" }, ["Γειά σου κόσμε|el-GR"])
    }

    @MainActor
    func testReplyAudioWithoutFallbackTextGoesTextOnly() async {
        struct FetchFailed: Error {}
        let speaker = FakeDeviceSpeaker(succeeds: true)
        let pipeline = TTSPipeline(
            fetcher: FakeFetcher(behavior: .failure(FetchFailed())),
            deviceSpeaker: speaker,
            player: FakePlayer())

        for fallback in [nil, "", "  "] {
            let outcome = await pipeline.playReplyAudio(
                url: URL(string: "http://127.0.0.1:18799/files/abc.wav")!,
                token: dummyToken, fallbackText: fallback)
            // Contract: TTS failure → text only. Device speaker must NOT be called with
            // empty text (that would be a silent fake-audio path).
            XCTAssertEqual(outcome, .textOnly((fallback ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        XCTAssertEqual(speaker.calls.count, 0)
    }

    @MainActor
    func testReplyAudioPlayerFailureFallsBackToDeviceVoice() async {
        // Documented P4-T2 improvement: a player failure (previously completed silently
        // in playRemoteAudio) now falls back instead — contract: TTS failure → text only,
        // never silent fake audio.
        let speaker = FakeDeviceSpeaker(succeeds: true)
        let pipeline = TTSPipeline(
            fetcher: FakeFetcher(behavior: .success(smallWAV)),
            deviceSpeaker: speaker,
            player: FakePlayer(fails: true))

        let outcome = await pipeline.playReplyAudio(
            url: URL(string: "http://127.0.0.1:18799/files/abc.wav")!,
            token: dummyToken, fallbackText: "Hello world")

        XCTAssertEqual(outcome, .deviceVoiceSpoken)
        XCTAssertEqual(speaker.calls.map { "\($0.text)|\($0.language)" }, ["Hello world|en-US"])
    }

    @MainActor
    func testSynthesizeEmptyAudioIsNeverPlayed() async {
        // Contract: never silent fake audio — an empty provider payload must NOT reach
        // the player; it falls back to device voice.
        let trace = CallTrace()
        let speaker = FakeDeviceSpeaker(succeeds: true)
        let pipeline = TTSPipeline(
            fetcher: nil,
            deviceSpeaker: speaker,
            player: TracedPlayer(trace: trace))

        let outcome = await pipeline.synthesizeAndSpeak(
            text: "Γειά σου", provider: FakeProvider(behavior: .success(Data())))

        XCTAssertEqual(outcome, .deviceVoiceSpoken)
        XCTAssertEqual(trace.all, [], "empty audio must never be played")
        XCTAssertEqual(speaker.calls.map { "\($0.text)|\($0.language)" }, ["Γειά σου|el-GR"])
    }

    @MainActor
    func testSynthesizeLanguageAutoElGRenUS() async {
        let greekProvider = FakeProvider(behavior: .success(smallWAV))
        let latinProvider = FakeProvider(behavior: .success(smallWAV))
        let pipeline = TTSPipeline(fetcher: nil, deviceSpeaker: nil, player: FakePlayer())

        _ = await pipeline.synthesizeAndSpeak(text: "Ρε απόλυτα", provider: greekProvider)
        _ = await pipeline.synthesizeAndSpeak(text: "Absolutely", provider: latinProvider)

        XCTAssertEqual(greekProvider.calls.map { "\($0.text)|\($0.language)" }, ["Ρε απόλυτα|el-GR"],
            "Greek text → el-GR (contract language auto)")
        XCTAssertEqual(latinProvider.calls.map { "\($0.text)|\($0.language)" }, ["Absolutely|en-US"],
            "Latin text → en-US (contract language auto)")
    }

    @MainActor
    func testSpeakBridgeAndDeviceFailureGoesTextOnly() async {
        struct SynthFailed: Error {}
        let pipeline = TTSPipeline(
            fetcher: nil,
            deviceSpeaker: FakeDeviceSpeaker(succeeds: false), // device TTS unavailable
            player: FakePlayer())

        let outcome = await pipeline.synthesizeAndSpeak(
            text: "Hello", provider: FakeProvider(behavior: .failure(SynthFailed())))

        // Contract: TTS failure → text only (never crash, never fake audio).
        XCTAssertEqual(outcome, .textOnly("Hello"))
    }

    @MainActor
    func testEmptyTextIsTextOnlyWithoutProviderCall() async {
        let provider = FakeProvider(behavior: .success(smallWAV))
        let speaker = FakeDeviceSpeaker(succeeds: true)
        let pipeline = TTSPipeline(fetcher: nil, deviceSpeaker: speaker, player: FakePlayer())

        let outcome = await pipeline.synthesizeAndSpeak(text: "   ", provider: provider)

        XCTAssertEqual(outcome, .textOnly(""))
        XCTAssertEqual(provider.calls.count, 0, "empty text must not hit the bridge")
        XCTAssertEqual(speaker.calls.count, 0)
    }

    // MARK: E. VAD clip processor (P5-T1 handoff item 8 — VAD → 16kHz PCM chain)

    func testVADPreRollFlushedIntoClipOnSpeechStart() {
        var vad = VADClipProcessor()
        // 50 silent chunks × 100 samples → pre-roll caps at 4000 (250ms @ 16kHz).
        for _ in 0..<50 {
            let event = vad.feed(
                rms: 0.001, threshold: 0.018,
                chunk: [Int16](repeating: 10, count: 100), active: true)
            XCTAssertFalse(event.started)
            XCTAssertFalse(event.voiced)
        }
        // First voiced chunk → started; pre-roll flushes into the clip.
        let event = vad.feed(
            rms: 0.5, threshold: 0.018,
            chunk: [Int16](repeating: 200, count: 100), active: true)
        XCTAssertTrue(event.started)
        XCTAssertTrue(event.voiced)
        XCTAssertEqual(vad.clipSampleCount, 4100, "clip = capped pre-roll (4000) + voiced chunk (100)")
    }

    func testVADBelowMinClipDiscardedAndStateReset() {
        var vad = VADClipProcessor()
        let event = vad.feed(
            rms: 0.5, threshold: 0.018,
            chunk: [Int16](repeating: 7, count: 100), active: true) // 0.1s < 0.4s minimum
        XCTAssertTrue(event.started)

        let clip = vad.finalizeClip()
        XCTAssertTrue(clip.isEmpty, "sub-minimum noise must be discarded (mic stays alive)")
        XCTAssertEqual(vad.clipSampleCount, 0)

        // State reset: the next voiced chunk starts a fresh clip (not stuck in speech).
        let again = vad.feed(
            rms: 0.5, threshold: 0.018,
            chunk: [Int16](repeating: 9, count: 10), active: true)
        XCTAssertTrue(again.started, "speechDetected must reset after a discarded clip")
    }

    func testVADMaxClipSignalsHitMax() {
        var vad = VADClipProcessor()
        var hitMaxAt: Int?
        // First chunk is voiced → started with no pre-roll; 1600-sample chunks after.
        for index in 0..<250 {
            let event = vad.feed(
                rms: 0.9, threshold: 0.018,
                chunk: [Int16](repeating: Int16(index % 100), count: 1600), active: true)
            if event.hitMax {
                hitMaxAt = vad.clipSampleCount
                break
            }
            XCTAssertFalse(event.hitMax)
        }
        XCTAssertEqual(hitMaxAt, VADClipProcessor.maxClipSamples,
            "hitMax must fire exactly at 25s × 16kHz = 400000 samples")
    }

    func testVADThresholdBoundaryIsInclusive() {
        var vad = VADClipProcessor()
        let below = vad.feed(
            rms: 0.0179, threshold: 0.018,
            chunk: [Int16](repeating: 5, count: 10), active: true)
        XCTAssertFalse(below.voiced)
        XCTAssertFalse(below.started)

        let atThreshold = vad.feed( // parity with pre-extraction `rms >= threshold`
            rms: 0.018, threshold: 0.018,
            chunk: [Int16](repeating: 5, count: 10), active: true)
        XCTAssertTrue(atThreshold.voiced)
        XCTAssertTrue(atThreshold.started)
    }

    func testVADInactiveFeedIsNoOp() {
        var vad = VADClipProcessor()
        let event = vad.feed(
            rms: 0.9, threshold: 0.018,
            chunk: [Int16](repeating: 5, count: 10), active: false)
        XCTAssertEqual(event, VADClipProcessor.Event(started: false, voiced: false, hitMax: false))
        XCTAssertEqual(vad.clipSampleCount, 0, "inactive feeds must not accumulate")
    }

    func testVADClipEncodesToServerExpected16kHzWAV() throws {
        // The full chain pin: VAD-processed samples → WAVEncoder → a WAV whose fmt chunk
        // satisfies the server's passthrough probe (audio_worker._to_wav16k requires
        // {pcm_s16le, 16000, 1} to skip re-encoding) — i.e. server STT receives
        // properly formatted audio from the iOS VAD path.
        var vad = VADClipProcessor()
        for _ in 0..<5 {
            _ = vad.feed(
                rms: 0.9, threshold: 0.018,
                chunk: [Int16](repeating: 42, count: 1600), active: true)
        }
        let samples = vad.finalizeClip()
        XCTAssertEqual(samples.count, 8000) // ≥ minClipSamples (6400)

        let wav = WAVEncoder.encodePCM16Mono(samples: samples, sampleRate: 16000)
        XCTAssertEqual(Array(wav.prefix(4)), Array("RIFF".utf8))
        XCTAssertEqual(Array(wav[8..<12]), Array("WAVE".utf8))

        func u16(_ offset: Int) -> UInt16 {
            UInt16(wav[offset]) | (UInt16(wav[offset + 1]) << 8)
        }
        func u32(_ offset: Int) -> UInt32 {
            UInt32(wav[offset]) | (UInt32(wav[offset + 1]) << 8)
            | (UInt32(wav[offset + 2]) << 16) | (UInt32(wav[offset + 3]) << 24)
        }
        XCTAssertEqual(u16(20), 1, "audioFormat must be PCM (1) = pcm_s16le")
        XCTAssertEqual(u16(22), 1, "channels must be 1 (mono)")
        XCTAssertEqual(u32(24), 16000, "sampleRate must be 16000")
        XCTAssertEqual(u16(34), 16, "bitsPerSample must be 16")
        XCTAssertEqual(u32(40), UInt32(8000 * 2), "data chunk size must match the sample count")
    }

    // MARK: F. SpeechManager wiring (source-level pins — the mic runtime is iOS-only)

    func testSpeechManagerRoutesServerSTTFallbackAtSourceLevel() throws {
        let content = try sourceContent("Sources/RollingCaptureKit/Audio/SpeechManager.swift")

        // The server-STT clip path must run through the tested pipeline and fall back
        // to Apple on-device STT (contract: bridge down → Apple fallback).
        let finalizeSlice = slice(content,
            from: "private func finalizeServerSTTClip",
            to: "private func startAppleOnDeviceSTT")
        XCTAssertNotNil(finalizeSlice, "finalizeServerSTTClip marker moved — re-characterize")
        guard let finalizeSlice else { return }
        XCTAssertTrue(finalizeSlice.contains("ServerSTTPipeline.classify"),
            "server STT must run through the tested pipeline seam")
        XCTAssertTrue(finalizeSlice.contains("fallbackRequired"))
        XCTAssertTrue(finalizeSlice.contains("startAppleOnDeviceSTT"),
            "fallbackRequired must activate the Apple on-device path")

        // TTS ordering (bridge audio → Apple → text only) runs through TTSPipeline.
        let ttsSlice = slice(content,
            from: "public func playRemoteAudio",
            to: "private func speakWithApple")
        XCTAssertNotNil(ttsSlice, "playRemoteAudio marker moved — re-characterize")
        XCTAssertTrue(ttsSlice?.contains("TTSPipeline") == true,
            "playRemoteAudio must route through the tested TTSPipeline")
    }
}