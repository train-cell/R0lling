import Foundation

// P5-T1 — pure multipart body builders with injectable boundary (handoff item 4
// from P2-T3: the runtime UUID boundary stays at the call site). Byte layout is
// pinned by TransportTests and matches what server.py:919-975 parses (parts read
// by field name; exact HTTP 204 response required).

public enum BridgeMultipartBody {
    /// Image upload body: text fields first, then the JPEG part (frame.jpg),
    /// closed with "\r\n--{boundary}--\r\n" (pre-P5 VisionBridgeClient.swift:328-348).
    public static func imageBody(fields: [(name: String, value: String)], imageData: Data, boundary: String) -> Data {
        var body = Data()
        appendFields(fields, to: &body, boundary: boundary)
        body.append(partBoundary(boundary))
        body.append(utf8("Content-Disposition: form-data; name=\"image\"; filename=\"frame.jpg\"\r\n"))
        body.append(utf8("Content-Type: image/jpeg\r\n\r\n"))
        body.append(imageData)
        body.append(utf8("\r\n--\(boundary)--\r\n"))
        return body
    }

    /// Audio upload body: text fields, then the WAV part (utterance.wav), an
    /// optional JPEG part, closed with "--{boundary}--\r\n" (pre-P5
    /// VisionBridgeClient.swift:366-395 — note the bare "\r\n" after the audio
    /// bytes and no leading CRLF before the closing boundary).
    public static func audioBody(fields: [(name: String, value: String)], audioData: Data, image: Data?, boundary: String) -> Data {
        var body = Data()
        appendFields(fields, to: &body, boundary: boundary)
        body.append(partBoundary(boundary))
        body.append(utf8("Content-Disposition: form-data; name=\"audio\"; filename=\"utterance.wav\"\r\n"))
        body.append(utf8("Content-Type: audio/wav\r\n\r\n"))
        body.append(audioData)
        body.append(utf8("\r\n"))
        if let image {
            body.append(partBoundary(boundary))
            body.append(utf8("Content-Disposition: form-data; name=\"image\"; filename=\"frame.jpg\"\r\n"))
            body.append(utf8("Content-Type: image/jpeg\r\n\r\n"))
            body.append(image)
            body.append(utf8("\r\n"))
        }
        body.append(utf8("--\(boundary)--\r\n"))
        return body
    }

    private static func appendFields(_ fields: [(name: String, value: String)], to body: inout Data, boundary: String) {
        for (key, value) in fields {
            body.append(partBoundary(boundary))
            body.append(utf8("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n"))
            body.append(utf8("\(value)\r\n"))
        }
    }

    private static func partBoundary(_ boundary: String) -> Data {
        utf8("--\(boundary)\r\n")
    }

    /// Total UTF-8 encoding (Data(String.utf8) never fails; no optional, no crash).
    private static func utf8(_ string: String) -> Data {
        Data(string.utf8)
    }
}