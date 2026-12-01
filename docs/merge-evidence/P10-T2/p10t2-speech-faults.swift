// P10-T2 fault-injection probe — STT failure · slow network · TTS failure.
// Owning code (read first, R9): Sources/RollingCaptureKit/Audio/SpeechPipeline.swift —
//   - ServerSTTPipeline.classify (:106-180): throws/timeout/empty → .fallbackRequired(reason)
//     (transportFailed / timedOut / emptyTranscript); success → .transcript. The Apple-fallback
//     trigger is STRUCTURAL — the pipeline never fabricates a transcript and never crashes.
//   - TTSPipeline (:318-386): bridge audio → device voice → text-only. Empty audio is never
//     played (TTSPipelineError.emptyAudio); player failure falls back instead of silently
//     completing (contract: TTS failure → text only, never fake audio).
// Fakes injected at every seam (no mic/network/synthesizer touched — same isolation model
// as the committed SpeechPipelineTests). Synthetic fixtures only (R7).
//
// Compile: same pattern as p10t2-persistence-faults.swift (libR0lling.a + libRollingCaptureKit.a).

import Foundation
import R0lling
import RollingCaptureKit

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: String = "") {
    if ok {
        print("[PASS] \(label)")
    } else {
        failures += 1
        print("[FAIL] \(label)\(detail.isEmpty ? "" : " — \(detail)")")
    }
}

let wav = Data(repeating: 0x01, count: 3200) // synthetic 16kHz PCM stand-in

// MARK: - Fakes (ServerSTTTranscribing)

struct ThrowingSTTClient: ServerSTTTranscribing {
    func transcribe(wavData: Data, language: String) async throws -> ServerSTTResult {
        throw NSError(domain: "probe", code: 7, userInfo: [NSLocalizedDescriptionKey: "connection refused"])
    }
}

struct HangingSTTClient: ServerSTTTranscribing {
    func transcribe(wavData: Data, language: String) async throws -> ServerSTTResult {
        try await Task.sleep(nanoseconds: 10_000_000_000) // never completes within the probe
        return ServerSTTResult(text: "unreachable")
    }
}

struct EmptySTTClient: ServerSTTTranscribing {
    func transcribe(wavData: Data, language: String) async throws -> ServerSTTResult {
        ServerSTTResult(text: "   ") // whitespace-only = heard nothing
    }
}

struct GoodSTTClient: ServerSTTTranscribing {
    func transcribe(wavData: Data, language: String) async throws -> ServerSTTResult {
        ServerSTTResult(text: "γειά σου", language: "el", engine: "whisper")
    }
}

// MARK: - Scenario 14/17: STT failure + slow network → typed fallback classification

// Bridge down / transport failure (also covers "bridge down" at the STT seam).
let transportOutcome = await ServerSTTPipeline.classify(wavData: wav, language: "auto", client: ThrowingSTTClient())
if case .fallbackRequired(.transportFailed) = transportOutcome {
    check("STT transport failure → fallbackRequired(transportFailed)", true)
} else {
    check("STT transport failure → fallbackRequired(transportFailed)", false, "got \(transportOutcome)")
}

// Unconfigured client → fallback, never fabrication.
let unconfigured = await ServerSTTPipeline.classify(wavData: wav, language: "auto", client: nil)
if case .fallbackRequired(.transportFailed) = unconfigured {
    check("STT unconfigured → fallbackRequired (no fabrication)", true)
} else {
    check("STT unconfigured → fallbackRequired (no fabrication)", false, "got \(unconfigured)")
}

// Slow network: client bound (0.3s) fires before the 10s hang → .timedOut, loser cancelled.
let t0 = Date()
let timeoutOutcome = await ServerSTTPipeline.classify(wavData: wav, language: "auto", timeout: 0.3, client: HangingSTTClient())
let elapsed = Date().timeIntervalSince(t0)
if case .fallbackRequired(.timedOut) = timeoutOutcome {
    check("slow network → fallbackRequired(timedOut)", true)
    check("slow network: timeout bound respected (<2s, got \(String(format: "%.2f", elapsed))s)", elapsed < 2.0)
} else {
    check("slow network → fallbackRequired(timedOut)", false, "got \(timeoutOutcome)")
}

// Empty transcript → fallback (server heard nothing).
let emptyOutcome = await ServerSTTPipeline.classify(wavData: wav, language: "auto", client: EmptySTTClient())
if case .fallbackRequired(.emptyTranscript) = emptyOutcome {
    check("empty transcript → fallbackRequired(emptyTranscript)", true)
} else {
    check("empty transcript → fallbackRequired(emptyTranscript)", false, "got \(emptyOutcome)")
}

// Healthy path still delivers the transcript (fault probes didn't break success).
let goodOutcome = await ServerSTTPipeline.classify(wavData: wav, language: "auto", client: GoodSTTClient())
if case .transcript("γειά σου", engine: "whisper") = goodOutcome {
    check("healthy STT → transcript delivered", true)
} else {
    check("healthy STT → transcript delivered", false, "got \(goodOutcome)")
}

// MARK: - Fakes (TTS seams)

struct FailingFetcher: BridgeAudioFetching {
    func fetch(url: URL, token: String) async throws -> Data {
        throw NSError(domain: "probe", code: 8, userInfo: [NSLocalizedDescriptionKey: "audio fetch failed"])
    }
}

struct EmptyFetcher: BridgeAudioFetching {
    func fetch(url: URL, token: String) async throws -> Data { Data() }
}

struct GoodFetcher: BridgeAudioFetching {
    func fetch(url: URL, token: String) async throws -> Data { Data([0x52, 0x49, 0x46, 0x46]) } // "RIFF" stand-in
}

@MainActor final class RecordingSpeaker: DeviceSpeechSpeaking {
    var spokeTexts: [String] = []
    var shouldSucceed = true
    @discardableResult func speak(text: String, language: String) -> Bool {
        spokeTexts.append(text)
        return shouldSucceed
    }
}

@MainActor final class RecordingPlayer: WAVPlaying {
    var playedData: [Data] = []
    var shouldThrow = false
    func play(wavData: Data) async throws {
        if shouldThrow {
            throw NSError(domain: "probe", code: 9, userInfo: [NSLocalizedDescriptionKey: "playback failed"])
        }
        playedData.append(wavData)
    }
}

struct FailingProvider: TTSAudioProviding {
    func synthesize(text: String, language: String) async throws -> Data {
        throw NSError(domain: "probe", code: 10, userInfo: [NSLocalizedDescriptionKey: "synthesis failed"])
    }
}

let replyURL = URL(string: "http://127.0.0.1:1/files/reply.wav")!

// MARK: - Scenario 13: TTS failure → device voice → text-only (never fake audio)

// Bridge audio fetch fails + device speaker available → device voice.
do {
    let speaker = RecordingSpeaker()
    let player = RecordingPlayer()
    let pipeline = TTSPipeline(fetcher: FailingFetcher(), deviceSpeaker: speaker, player: player)
    let outcome = await pipeline.playReplyAudio(url: replyURL, token: "dummy", fallbackText: "δοκιμή φωνής")
    check("TTS fetch failure → deviceVoiceSpoken", outcome == .deviceVoiceSpoken, "got \(outcome)")
    check("TTS fetch failure: device spoke the fallback text", speaker.spokeTexts == ["δοκιμή φωνής"])
    check("TTS fetch failure: player never played (no fake audio)", player.playedData.isEmpty)
}

// Bridge audio fetch fails + NO device speaker → text-only.
do {
    let pipeline = TTSPipeline(fetcher: FailingFetcher(), deviceSpeaker: nil, player: RecordingPlayer())
    let outcome = await pipeline.playReplyAudio(url: replyURL, token: "dummy", fallbackText: "μόνο κείμενο")
    check("TTS total failure → textOnly (never silent fake audio)", outcome == .textOnly("μόνο κείμενο"), "got \(outcome)")
}

// Empty audio payload is never played → device fallback.
do {
    let speaker = RecordingSpeaker()
    let player = RecordingPlayer()
    let pipeline = TTSPipeline(fetcher: EmptyFetcher(), deviceSpeaker: speaker, player: player)
    let outcome = await pipeline.playReplyAudio(url: replyURL, token: "dummy", fallbackText: "κενό ήχο")
    check("empty audio → never played, deviceVoiceSpoken", outcome == .deviceVoiceSpoken && player.playedData.isEmpty, "got \(outcome), played \(player.playedData.count)")
}

// Player failure → falls back to device voice (the P4-T2 improvement over silent completion).
do {
    let speaker = RecordingSpeaker()
    let player = RecordingPlayer()
    player.shouldThrow = true
    let pipeline = TTSPipeline(fetcher: GoodFetcher(), deviceSpeaker: speaker, player: player)
    let outcome = await pipeline.playReplyAudio(url: replyURL, token: "dummy", fallbackText: "απόκρουση αναπαραγωγής")
    check("player failure → deviceVoiceSpoken (not silent success)", outcome == .deviceVoiceSpoken, "got \(outcome)")
}

// Device speaker itself unavailable (returns false) → text-only.
do {
    let speaker = RecordingSpeaker()
    speaker.shouldSucceed = false
    let pipeline = TTSPipeline(fetcher: FailingFetcher(), deviceSpeaker: speaker, player: RecordingPlayer())
    let outcome = await pipeline.playReplyAudio(url: replyURL, token: "dummy", fallbackText: "τελικό κείμενο")
    check("device TTS unavailable → textOnly", outcome == .textOnly("τελικό κείμενο"), "got \(outcome)")
}

// Synthesis provider failure → device voice fallback (Flow B).
do {
    let speaker = RecordingSpeaker()
    let pipeline = TTSPipeline(fetcher: nil, deviceSpeaker: speaker, player: RecordingPlayer())
    let outcome = await pipeline.synthesizeAndSpeak(text: "synthesis failure", provider: FailingProvider())
    check("synthesis failure → deviceVoiceSpoken", outcome == .deviceVoiceSpoken, "got \(outcome)")
}

// Healthy TTS path still plays bridge audio (fault probes didn't break success).
do {
    let player = RecordingPlayer()
    let pipeline = TTSPipeline(fetcher: GoodFetcher(), deviceSpeaker: RecordingSpeaker(), player: player)
    let outcome = await pipeline.playReplyAudio(url: replyURL, token: "dummy", fallbackText: "x")
    check("healthy TTS → bridgeAudioPlayed", outcome == .bridgeAudioPlayed && player.playedData.count == 1, "got \(outcome)")
}

print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)