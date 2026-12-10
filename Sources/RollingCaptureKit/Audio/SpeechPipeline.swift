import Foundation
import AVFoundation

// P4-T2 — STT/TTS pipeline core (master plan §8 P4-T2 contract):
//   Server STT → Apple fallback → TTS (Chatterbox/iOS). Language el-GR/en-US auto;
//   bridge down → Apple fallback; TTS failure → text only (never crash, never silent
//   fake audio).
//
// Design (R9 — every wire shape below was read from the actual sources, not guessed):
//   - Server STT oracle: bridge/server.py handle_transcribe (:848-897) — POST
//     /transcribe, multipart/form-data, parts `language` (text, default "auto") +
//     `audio`/`file` (bytes; .wav filename); response {ok, engine, text, language, ms}
//     on 200, {error} on 4xx/5xx; 503 when the local worker is unavailable.
//     bridge/audio_worker.py handle_transcribe (:146-185) — language normalization
//     (el-GR → el, auto → model detection) and the Cohere → whisper engine fallback.
//   - TTS oracle: the bridge has NO standalone /tts endpoint — Chatterbox TTS runs
//     inside the turn flow (server.py _run_turn :1186-1196 → reply.audio_url, served
//     via /files/{filename}; audio_worker.handle_tts :196-247 writes the WAV and
//     returns output_path). The client-side Chatterbox path is therefore: fetch the
//     reply audio URL → play; failure → Apple device voice; failure → text only.
//   - Multipart bytes: reused from the P5-T1-pinned BridgeMultipartBody.audioBody
//     builder (Transport/** is read-only here) — the SAME byte layout P5-T1
//     black-boxed against /upload (HTTP 204) and pinned in TransportTests.
//   - VAD: the tap-closure state machine is extracted verbatim into VADClipProcessor
//     (P5-T1 handoff item 8) so the VAD → 16kHz PCM → upload chain is testable and
//     consumed; SpeechManager's tap now drives it.
//
// Isolation model: ServerSTTTranscribing/TTSAudioProviding/BridgeAudioFetching are
// Sendable (they cross the MainActor boundary into non-isolated pipeline calls);
// DeviceSpeechSpeaking/WAVPlaying are @MainActor (their production conformers wrap
// MainActor-only runtime objects — AVSpeechSynthesizer / AudioDataPlayer). All tests
// inject fakes; no mic, network or synthesizer is touched on macOS.

// MARK: - Language auto-detection (contract: el-GR / en-US auto)

public enum SpeechLanguageDetector {
    /// Greek scalar blocks: Greek (0x0370-0x03FF) + Greek Extended/polytonic
    /// (0x1F00-0x1FFF) — the SAME ranges the pre-P4-T2 TTS voice picker used.
    public static func containsGreek(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x0370...0x03FF).contains(scalar.value) || (0x1F00...0x1FFF).contains(scalar.value)
        }
    }

    /// el-GR when the text contains Greek, otherwise en-US (contract language auto).
    public static func locale(for text: String) -> String {
        containsGreek(text) ? "el-GR" : "en-US"
    }

    /// Resolve a requested STT locale. "auto"/empty → first available of el-GR, en-US;
    /// an explicit locale → itself when available. nil = nothing available (the caller
    /// applies its own fallback). `isAvailable` is injected so macOS tests can drive it
    /// (production passes SFSpeechRecognizer availability).
    public static func resolveSTTLocale(
        _ requested: String, isAvailable: (String) -> Bool
    ) -> String? {
        let trimmed = requested.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "auto" {
            for candidate in ["el-GR", "en-US"] where isAvailable(candidate) { return candidate }
            return nil
        }
        // Explicit locale: case is PRESERVED (locale IDs are canonical el-GR/en-US;
        // only the "auto" keyword is matched case-insensitively).
        return isAvailable(trimmed) ? trimmed : nil
    }
}

// MARK: - Server STT seam (contract: server STT → Apple fallback)

/// Parsed /transcribe success payload (server.py :861-897 → audio_worker :161-167).
public struct ServerSTTResult: Equatable, Sendable {
    public let text: String
    public let language: String?
    public let engine: String?

    public init(text: String, language: String? = nil, engine: String? = nil) {
        self.text = text
        self.language = language
        self.engine = engine
    }
}

/// The server-STT seam. Production conformer: HTTPBridgeSTTClient below (POST
/// /transcribe). Tests inject fakes. Throws = transport/HTTP failure; the pipeline maps
/// throws + timeout + empty text to the Apple-fallback trigger (contract).
public protocol ServerSTTTranscribing: Sendable {
    func transcribe(wavData: Data, language: String) async throws -> ServerSTTResult
}

/// Why the server path could not produce a transcript (structural reasons only — R7:
/// never embed audio content).
public enum ServerSTTFallbackReason: Equatable, Sendable {
    case transportFailed(String)
    case timedOut
    case emptyTranscript
}

public enum ServerSTTOutcome: Equatable, Sendable {
    case transcript(String, engine: String?)
    case fallbackRequired(ServerSTTFallbackReason)
}

/// Server-STT attempt classification: the decision layer of the contract
/// "server STT → Apple fallback". SpeechManager maps .fallbackRequired to
/// startAppleOnDeviceSTT(); .transcript delivers the text.
public enum ServerSTTPipeline {
    /// Client-side bound for one /transcribe attempt. The server worker itself is
    /// bounded at 45s (server.py :889); the client fails over to Apple well before.
    public static let defaultTimeout: TimeInterval = 20

    public static func classify(
        wavData: Data,
        language: String,
        timeout: TimeInterval = defaultTimeout,
        client: ServerSTTTranscribing?
    ) async -> ServerSTTOutcome {
        guard let client else {
            return .fallbackRequired(.transportFailed("server STT not configured"))
        }
        do {
            let result = try await withTimeout(timeout) {
                try await client.transcribe(wavData: wavData, language: language)
            }
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                return .fallbackRequired(.emptyTranscript) // server heard nothing → Apple fallback
            }
            return .transcript(text, engine: result.engine)
        } catch is AttemptTimeout {
            return .fallbackRequired(.timedOut)
        } catch {
            return .fallbackRequired(.transportFailed(error.localizedDescription))
        }
    }

    struct AttemptTimeout: Error {}

    /// Race the operation against a sleep; first completion wins, the loser is
    /// cancelled. Non-throwing task group + captured outcome box: child errors never
    /// leak through the group-exit path (proven pattern; cf. swift-async-algorithms
    /// withTimeout). Deterministic: exactly one outcome is stored.
    static func withTimeout(
        _ seconds: TimeInterval,
        _ work: @escaping @Sendable () async throws -> ServerSTTResult
    ) async throws -> ServerSTTResult {
        let box = OutcomeBox()
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                do { box.store(.success(try await work())) }
                catch { box.store(.failure(error)) }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                box.store(.failure(AttemptTimeout()))
            }
            _ = await group.next() // first child to finish
            group.cancelAll()      // stop the other promptly
        }
        // Both children have finished; read the winner.
        guard let outcome = box.take() else { throw AttemptTimeout() } // unreachable safety net
        return try outcome.get()
    }

    final class OutcomeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Result<ServerSTTResult, Error>?

        func store(_ result: Result<ServerSTTResult, Error>) {
            lock.lock(); defer { lock.unlock() }
            if stored == nil { stored = result } // first completion wins
        }

        func take() -> Result<ServerSTTResult, Error>? {
            lock.lock(); defer { lock.unlock() }
            let value = stored
            stored = nil
            return value
        }
    }
}

// MARK: - Production server-STT client (POST /transcribe)

/// POST /transcribe multipart with the P5-T1-pinned audioBody builder (part names
/// `language` + `audio`, filename utterance.wav — exactly what server.py handle_transcribe
/// parses). Token travels in the Authorization header ONLY (R7; P2-T3 finding F3).
public struct HTTPBridgeSTTClient: ServerSTTTranscribing {
    public let baseURL: URL
    public let token: String // dummy in tests; Keychain-sourced via config in production
    public let timeoutInterval: TimeInterval

    /// Injectable data-task seam — contract-diff tests pin the exact request bytes
    /// without network; production defaults to an ephemeral URLSession.
    private let dataTask: @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public init(
        baseURL: URL,
        token: String,
        timeoutInterval: TimeInterval = 45, // server worker bound (server.py :889)
        dataTask: (@Sendable (URLRequest) async throws -> (Data, URLResponse))? = nil
    ) {
        self.baseURL = baseURL
        self.token = token
        self.timeoutInterval = timeoutInterval
        if let dataTask {
            self.dataTask = dataTask
        } else {
            let session = URLSession(configuration: .ephemeral) // URLSession is Sendable (verified)
            self.dataTask = { request in try await session.data(for: request) }
        }
    }

    public func transcribe(wavData: Data, language: String) async throws -> ServerSTTResult {
        var request = URLRequest(url: baseURL.appendingPathComponent("transcribe"))
        request.httpMethod = "POST"
        request.timeoutInterval = timeoutInterval
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let boundary = "VisionBridge-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = BridgeMultipartBody.audioBody(
            fields: [("language", language)],
            audioData: wavData,
            image: nil,
            boundary: boundary)

        let (data, response) = try await dataTask(request)
        guard let http = response as? HTTPURLResponse else { throw BridgeSTTError.invalidResponse }
        guard http.statusCode == 200 else { throw BridgeSTTError.httpStatus(http.statusCode) }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw BridgeSTTError.invalidPayload
        }
        guard json["ok"] as? Bool == true else {
            // Server error strings are structural ("Audio file not found", "audio too
            // large") — no audio content, R7-safe.
            throw BridgeSTTError.serverReported(json["error"] as? String ?? "transcription failed")
        }
        return ServerSTTResult(
            text: json["text"] as? String ?? "",
            language: json["language"] as? String,
            engine: json["engine"] as? String)
    }

    public enum BridgeSTTError: Error, LocalizedError {
        case invalidResponse
        case httpStatus(Int)
        case invalidPayload
        case serverReported(String)

        public var errorDescription: String? {
            switch self {
            case .invalidResponse: return "Bridge returned a non-HTTP response"
            case .httpStatus(let code): return "Bridge /transcribe failed with HTTP \(code)"
            case .invalidPayload: return "Bridge /transcribe returned an unparseable payload"
            case .serverReported(let message): return "Bridge /transcribe error: \(message)"
            }
        }
    }
}

// MARK: - TTS seams (contract: Chatterbox/iOS TTS; failure → text only)

/// Fetch Chatterbox WAV bytes from a bridge audio URL (reply.audio_url — the turn-flow
/// TTS path; see the file header for why no standalone /tts endpoint exists).
public protocol BridgeAudioFetching: Sendable {
    func fetch(url: URL, token: String) async throws -> Data
}

/// Apple on-device TTS fallback seam (@MainActor — the production conformer wraps
/// AVSpeechSynthesizer, which the app only touches from the main actor).
@MainActor
public protocol DeviceSpeechSpeaking: Sendable {
    /// Speak `text` with the voice for `language`. Returns true when the utterance was
    /// queued; false = device TTS unavailable → the pipeline falls to text-only.
    @discardableResult func speak(text: String, language: String) -> Bool
}

/// Playback sink for bridge audio (@MainActor — the production conformer wraps
/// AudioDataPlayer; failure-aware so empty/failed audio is never reported as success).
@MainActor
public protocol WAVPlaying: Sendable {
    /// Play WAV data to completion. Throws on failure — the pipeline must never report
    /// fake audio success (contract: TTS failure → text only).
    func play(wavData: Data) async throws
}

/// Text-addressable Chatterbox synthesis (future direct endpoint / turn-flow reuse).
/// No such endpoint exists in the bridge today (header note) — this seam keeps the
/// synthesis flow testable and ready; the live Chatterbox path is BridgeAudioFetching.
public protocol TTSAudioProviding: Sendable {
    func synthesize(text: String, language: String) async throws -> Data
}

public enum TTSPipelineError: Error, LocalizedError {
    case emptyAudio          // provider/fetcher returned no bytes — never played (no fake audio)
    case noPlayer            // synthesized audio exists but no playback sink is configured
    case remoteAudioUnavailable(Int)

    public var errorDescription: String? {
        switch self {
        case .emptyAudio: return "TTS audio payload was empty"
        case .noPlayer: return "No audio playback sink configured"
        case .remoteAudioUnavailable(let code): return "Remote TTS audio unavailable (HTTP \(code))"
        }
    }
}

public enum TTSPipelineOutcome: Equatable, Sendable {
    case bridgeAudioPlayed   // Chatterbox WAV fetched + played
    case deviceVoiceSpoken   // Apple on-device voice spoke it (bridge path failed)
    case textOnly(String)    // both failed — caller presents text only; never fake audio
}

/// The tested TTS ordering core: bridge Chatterbox audio → Apple device voice →
/// text-only. Production wiring lives in SpeechManager (playRemoteAudio); tests inject
/// fakes for every seam.
public struct TTSPipeline {
    public let fetcher: BridgeAudioFetching?
    public let deviceSpeaker: DeviceSpeechSpeaking?
    public let player: WAVPlaying?

    public init(
        fetcher: BridgeAudioFetching?,
        deviceSpeaker: DeviceSpeechSpeaking?,
        player: WAVPlaying?
    ) {
        self.fetcher = fetcher
        self.deviceSpeaker = deviceSpeaker
        self.player = player
    }

    /// Flow A — assistant reply carrying server (Chatterbox) audio: fetch + play the
    /// bridge URL → on failure speak `fallbackText` on-device → else text-only.
    /// Mirrors the pre-P4-T2 playRemoteAudio ordering (parity pinned by tests), with
    /// one intentional improvement: player failure now falls back instead of silently
    /// completing (contract: TTS failure → text only, never silent fake audio).
    @MainActor
    public func playReplyAudio(url: URL, token: String, fallbackText: String?) async -> TTSPipelineOutcome {
        if let fetcher, let player {
            do {
                let wav = try await fetcher.fetch(url: url, token: token)
                guard !wav.isEmpty else { throw TTSPipelineError.emptyAudio }
                try await player.play(wavData: wav)
                return .bridgeAudioPlayed
            } catch {
                // Barge-in/cancellation stays silent (stopSpeaking must not trigger a
                // device-voice fallback mid-cancel).
                guard !Task.isCancelled else { return .textOnly("") }
            }
        }
        return await deviceFallback(text: fallbackText ?? "")
    }

    /// Flow B — text → Chatterbox synthesis via a text-addressable provider:
    /// synthesize + play → on failure speak the text on-device → else text-only.
    /// Language auto: el-GR for Greek text, en-US otherwise (contract), unless given.
    @MainActor
    public func synthesizeAndSpeak(
        text: String, language: String? = nil, provider: TTSAudioProviding
    ) async -> TTSPipelineOutcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .textOnly(trimmed) }
        let lang = language ?? SpeechLanguageDetector.locale(for: trimmed)
        do {
            let wav = try await provider.synthesize(text: trimmed, language: lang)
            guard !wav.isEmpty else { throw TTSPipelineError.emptyAudio } // never play empty audio
            guard let player else { throw TTSPipelineError.noPlayer }
            try await player.play(wavData: wav)
            return .bridgeAudioPlayed
        } catch {
            guard !Task.isCancelled else { return .textOnly("") }
        }
        return await deviceFallback(text: trimmed)
    }

    /// Device fallback with auto-detected language; empty text or no device speaker →
    /// text-only (never a silent fake-audio path).
    @MainActor
    private func deviceFallback(text: String) async -> TTSPipelineOutcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let deviceSpeaker else { return .textOnly(trimmed) }
        let lang = SpeechLanguageDetector.locale(for: trimmed)
        return deviceSpeaker.speak(text: trimmed, language: lang) ? .deviceVoiceSpoken : .textOnly(trimmed)
    }
}

// MARK: - VAD clip processor (P5-T1 handoff item 8 — VAD → 16kHz PCM → upload chain)

/// Pure VAD/clip state machine extracted VERBATIM from SpeechManager's CoreAudio tap
/// (pre-extraction: SpeechManager.swift :255-284 feed logic + :307-330 finalize logic).
/// Behavior is identical — pinned by SpeechPipelineTests. This makes the chain that
/// feeds server STT (tap → resample to 16kHz mono Int16 → VAD gating → clip → WAV →
/// transport upload) testable and consumed on macOS.
struct VADClipProcessor: Sendable {
    static let preRollLimit = 4000        // 250ms @ 16kHz so the first syllable isn't clipped
    static let maxClipSamples = 16000 * 25 // 25s max single utterance
    static let minClipSamples = 6400      // 0.4s @ 16kHz — below this: noise, discard

    private(set) var speechDetected = false
    private var preRoll: [Int16] = []
    private var samples: [Int16] = []

    /// Test/observability seam: current clip length in samples.
    var clipSampleCount: Int { samples.count }

    struct Event: Equatable {
        let started: Bool // silence → speech transition (pre-roll flushed into the clip)
        let voiced: Bool  // this chunk's RMS ≥ threshold
        let hitMax: Bool  // clip reached maxClipSamples
    }

    /// Feed one resampled 16kHz mono Int16 chunk. `active == false` (listening stopped)
    /// → no-op event, state untouched (parity with the pre-extraction `guard state.active`).
    mutating func feed(rms: Float, threshold: Float, chunk: [Int16], active: Bool) -> Event {
        guard active else { return Event(started: false, voiced: false, hitMax: false) }
        let voiced = rms >= threshold // inclusive boundary (parity: `rms >= threshold`)
        var started = false
        if voiced && !speechDetected {
            speechDetected = true
            started = true
            if !preRoll.isEmpty {
                samples.append(contentsOf: preRoll)
                preRoll.removeAll(keepingCapacity: true)
            }
        }
        if speechDetected {
            if !chunk.isEmpty {
                samples.append(contentsOf: chunk)
            }
            let hitMax = samples.count >= Self.maxClipSamples
            return Event(started: started, voiced: voiced, hitMax: hitMax)
        } else {
            if !chunk.isEmpty {
                preRoll.append(contentsOf: chunk)
                if preRoll.count > Self.preRollLimit {
                    preRoll.removeFirst(preRoll.count - Self.preRollLimit)
                }
            }
            return Event(started: false, voiced: false, hitMax: false)
        }
    }

    /// Finalize the captured clip (parity with pre-extraction finalizeServerSTTClip):
    /// - clip ≥ minClipSamples → returns the samples; speech state fully reset (the
    ///   caller also deactivates listening + releases the buffers).
    /// - clip < minClipSamples → returns [] (brief noise): speechDetected + samples
    ///   cleared, pre-roll KEPT, mic stays alive for the next utterance.
    mutating func finalizeClip() -> [Int16] {
        if samples.count < Self.minClipSamples {
            speechDetected = false
            samples.removeAll(keepingCapacity: true)
            return []
        }
        let out = samples
        speechDetected = false
        samples.removeAll(keepingCapacity: false)
        preRoll.removeAll(keepingCapacity: false)
        return out
    }
}

// MARK: - Production conformers (macOS-compilable; runtime use is iOS/main-actor)

/// Fetch Chatterbox WAV from a bridge URL: Bearer header when token non-empty, 15s
/// timeout, 200-only success (parity with the pre-P4-T2 playRemoteAudio request).
public struct URLSessionBridgeAudioFetcher: BridgeAudioFetching {
    public let timeoutInterval: TimeInterval
    private let dataTask: @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public init(
        timeoutInterval: TimeInterval = 15,
        dataTask: (@Sendable (URLRequest) async throws -> (Data, URLResponse))? = nil
    ) {
        self.timeoutInterval = timeoutInterval
        if let dataTask {
            self.dataTask = dataTask
        } else {
            let session = URLSession(configuration: .ephemeral) // no-cache parity (pre-P4-T2)
            self.dataTask = { request in try await session.data(for: request) }
        }
    }

    public func fetch(url: URL, token: String) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeoutInterval
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await dataTask(request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw TTSPipelineError.remoteAudioUnavailable((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        return data
    }
}

/// Production device-TTS conformer: Apple AVSpeechSynthesizer with premium/enhanced
/// voice selection — parity with the pre-P4-T2 speakWithApple. AVSpeechSynthesizer is
/// only touched from the main actor (SpeechManager + @MainActor pipeline); the
/// @unchecked Sendable is justified by that invariant (same posture as before).
public final class AppleDeviceSpeaker: DeviceSpeechSpeaking, @unchecked Sendable {
    private let synthesizer: AVSpeechSynthesizer

    public init(synthesizer: AVSpeechSynthesizer) {
        self.synthesizer = synthesizer
    }

    @MainActor
    public func speak(text: String, language: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let utterance = AVSpeechUtterance(string: trimmed)
        if let premiumVoice = AVSpeechSynthesisVoice.speechVoices().first(where: {
            $0.language == language && ($0.quality == .premium || $0.quality == .enhanced)
        }) {
            utterance.voice = premiumVoice
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: language)
        }
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
        return true
    }
}

/// Production playback sink for TTSPipeline: failure-aware (throws on init/playback
/// failure; stop() resumes the waiter with cancellation — never orphaned, never fake
/// audio success). AudioDataPlayer is only touched from the main actor (invariant
/// documented there); @unchecked Sendable justified by that invariant.
public final class AudioDataPlayerWAVOutput: WAVPlaying, @unchecked Sendable {
    public let player: AudioDataPlayer

    public init(player: AudioDataPlayer = .shared) {
        self.player = player
    }

    @MainActor
    public func play(wavData: Data) async throws {
        try await player.playWithFeedback(data: wavData)
    }
}