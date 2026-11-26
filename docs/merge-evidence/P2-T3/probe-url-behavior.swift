// P2-T3 R9 probe: Foundation URL behavior for CaptureURLRoute edge fixtures.
// Run: xcrun swift probe-url-behavior.swift  (evidence of probed, not guessed, behavior)
import Foundation

func probe(_ raw: String) {
    guard let url = URL(string: raw) else {
        print("\(raw)  ->  URL(string:) == nil")
        return
    }
    let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
    print("\(raw)")
    print("   scheme=\(url.scheme ?? "nil") host=\(url.host ?? "nil") user=\(url.user ?? "nil") query=\(url.query ?? "nil") fragment=\(url.fragment ?? "nil")")
    print("   queryItems=\(comps?.queryItems?.map { "\($0.name)=\($0.value ?? "nil")" } ?? [])")
}

// Pairing-route edge fixtures
probe("visionbridge://pair?")
probe("visionbridge://pair")
probe("visionbridge://pair#frag")
probe("visionbridge://%70air?host=127.0.0.1")
probe("visionbridge://pair@evil.com/")
probe("visionbridge://pair.evil.com")
probe("VisionBridge://Pair?host=127.0.0.1")

// DAT-callback edge fixtures
probe("com.personal.r0lling://open?metaWearablesAction=")
probe("com.personal.r0lling://open?foo=1&metaWearablesAction=register&bar=2")
probe("com.personal.r0lling://open?metaWearablesAction=register#frag")
probe("com.personal.r0lling://open?metaweareablesaction=register")