import XCTest
@testable import RollingCaptureKit

// P2-T3 WAVEncoder gap tests (master plan §8: "PCM encoding"). The four existing
// characterization tests (CharacterizationTests.swift) pin the canonical 44-byte
// header, little-endian sample bytes with ±Int16 boundaries, the empty case and a
// custom 44.1kHz rate. Real gaps filled here (R9 — encoder read first):
//   - The encoder is MONO-ONLY by design (channels=1, blockAlign=2 hardcoded,
//     SpeechManager.swift:61-71); there is no channel-count parameter, so a
//     stereo case does not exist to test. The mono pin is asserted in the header.
//   - The default sampleRate parameter (16000) is the STT pipeline contract
//     (local Cohere 2 Server-STT expects 16kHz; SpeechManager.swift:328 passes it
//     explicitly, but the default must match or future callers silently break).
//   - Scale + full fidelity at the actual VAD buffer boundaries: preRollLimit is
//     4000 samples = 250ms @ 16kHz (SpeechManager.swift:104) and maxClipSamples
//     is 16000*25; a 1-second (16000-sample) clip and odd counts around the
//     pre-roll limit exercise UInt32 chunk-size arithmetic beyond toy sizes.
// Round-trip verification uses an INDEPENDENT parser (reads the produced bytes;
// never re-runs the encoder) per tdd_guide oracle rules.

// MARK: - Independent little-endian WAV parser (test oracle)

private struct ParsedWAV {
    let riffMagic: String
    let waveMagic: String
    let chunkSize: UInt32
    let fmtMagic: String
    let fmtChunkSize: UInt32
    let audioFormat: UInt16
    let channels: UInt16
    let sampleRate: UInt32
    let byteRate: UInt32
    let blockAlign: UInt16
    let bitsPerSample: UInt16
    let dataMagic: String
    let dataByteCount: UInt32
    let payload: [UInt8]

    /// Reinterprets the payload as little-endian Int16 samples.
    var int16Samples: [Int16] {
        stride(from: 0, to: payload.count - 1, by: 2).map {
            Int16(bitPattern: UInt16(payload[$0]) | (UInt16(payload[$0 + 1]) << 8))
        }
    }
}

private func parseWAV(_ data: Data) throws -> ParsedWAV {
    // Header layout pinned by the WAV spec + CharacterizationTests oracle.
    func u16(_ o: Int) -> UInt16 {
        UInt16(data[data.startIndex + o]) | (UInt16(data[data.startIndex + o + 1]) << 8)
    }
    func u32(_ o: Int) -> UInt32 {
        UInt32(data[data.startIndex + o]) | (UInt32(data[data.startIndex + o + 1]) << 8)
        | (UInt32(data[data.startIndex + o + 2]) << 16) | (UInt32(data[data.startIndex + o + 3]) << 24)
    }
    func str(_ o: Int, _ n: Int) -> String {
        String(decoding: data[data.startIndex + o ..< data.startIndex + o + n], as: UTF8.self)
    }
    XCTAssertEqual(data.count >= 44, true, "WAV must have at least a 44-byte header")
    let payloadStart = data.startIndex + 44
    let payload = Array(data[payloadStart...])
    return ParsedWAV(
        riffMagic: str(0, 4), waveMagic: str(8, 4), chunkSize: u32(4),
        fmtMagic: str(12, 4), fmtChunkSize: u32(16), audioFormat: u16(20),
        channels: u16(22), sampleRate: u32(24), byteRate: u32(28),
        blockAlign: u16(32), bitsPerSample: u16(34), dataMagic: str(36, 4),
        dataByteCount: u32(40), payload: payload
    )
}

// MARK: - Gap tests

final class WAVEncoderGapTests: XCTestCase {

    /// The default sampleRate parameter is 16kHz — the Server-STT contract.
    func testDefaultSampleRateParameterIs16kHz() throws {
        let wav = WAVEncoder.encodePCM16Mono(samples: [Int16(1234)]) // no explicit rate
        let parsed = try parseWAV(wav)
        XCTAssertEqual(parsed.sampleRate, 16000)
        XCTAssertEqual(parsed.byteRate, 32000) // rate * channels(1) * bits/8(2)
    }

    /// One second of samples (16000 @ 16kHz): every header field, the UInt32
    /// chunk-size arithmetic at scale, mono channel pin, and byte-exact payload
    /// fidelity through an independent parser.
    func testOneSecondOfSamplesRoundTripsThroughIndependentParser() throws {
        let samples: [Int16] = (0..<16000).map { Int16(($0 * 37) % 65536 - 32768) }
        let wav = WAVEncoder.encodePCM16Mono(samples: samples, sampleRate: 16000)
        let parsed = try parseWAV(wav)

        XCTAssertEqual(parsed.riffMagic, "RIFF")
        XCTAssertEqual(parsed.waveMagic, "WAVE")
        XCTAssertEqual(parsed.chunkSize, 36 + UInt32(samples.count * 2)) // 32036
        XCTAssertEqual(parsed.fmtMagic, "fmt ")
        XCTAssertEqual(parsed.fmtChunkSize, 16)
        XCTAssertEqual(parsed.audioFormat, 1)   // PCM
        XCTAssertEqual(parsed.channels, 1)      // mono-only encoder (no stereo API exists)
        XCTAssertEqual(parsed.sampleRate, 16000)
        XCTAssertEqual(parsed.byteRate, 32000)
        XCTAssertEqual(parsed.blockAlign, 2)
        XCTAssertEqual(parsed.bitsPerSample, 16)
        XCTAssertEqual(parsed.dataMagic, "data")
        XCTAssertEqual(parsed.dataByteCount, UInt32(samples.count * 2)) // 32000
        XCTAssertEqual(wav.count, 44 + samples.count * 2)
        XCTAssertEqual(parsed.int16Samples, samples) // byte-exact little-endian fidelity
    }

    /// Sample counts at the actual VAD buffer boundaries (preRollLimit = 4000
    /// samples = 250ms @ 16kHz, SpeechManager.swift:104): the exact limit and an
    /// odd count one past it, with payload fidelity at both sizes.
    func testSampleCountsAtPreRollBoundaryEncodeFaithfully() throws {
        for count in [4000, 4001] {
            let samples: [Int16] = (0..<count).map { Int16(($0 * 91) % 65536 - 32768) }
            let wav = WAVEncoder.encodePCM16Mono(samples: samples, sampleRate: 16000)
            let parsed = try parseWAV(wav)
            XCTAssertEqual(parsed.chunkSize, 36 + UInt32(count * 2), "count=\(count)")
            XCTAssertEqual(parsed.dataByteCount, UInt32(count * 2), "count=\(count)")
            XCTAssertEqual(parsed.int16Samples, samples, "count=\(count)")
        }
    }
}