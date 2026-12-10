import Foundation

// P5-T4 R9 evidence probe: what error shape does URLSessionWebSocketTask
// deliver for (a) HTTP 401 handshake rejection, (b) connection refused,
// (c) successful upgrade? Grounds the auth-failure classifier design.
// Dummy tokens only (R7). Usage: ws_error_probe.swift <port> <token-presented> <token-expected-or-empty>

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: ws_error_probe.swift <port> <presented-token> [expected-token]")
    exit(2)
}
let port = args[1]
let presentedToken = args[2]
let expectedToken = args.count > 3 ? args[3] : ""

func describe(_ error: Error) -> String {
    let ns = error as NSError
    var parts = ["domain=\(ns.domain)", "code=\(ns.code)", "desc=\(ns.localizedDescription)"]
    let keys = ns.userInfo.keys.sorted()
    if !keys.isEmpty { parts.append("userInfoKeys=\(keys)") }
    if let response = ns.userInfo["NSURLErrorFailingURLResponse"] as? HTTPURLResponse {
        parts.append("httpStatus=\(response.statusCode)")
    }
    return parts.joined(separator: " ")
}

func probe(label: String, port: String, token: String?) {
    let semaphore = DispatchSemaphore(value: 0)
    var urlRequest = URLRequest(url: URL(string: "ws://127.0.0.1:\(port)/ws")!)
    if let token, !token.isEmpty {
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }
    let session = URLSession(configuration: .ephemeral)
    let task = session.webSocketTask(with: urlRequest)
    task.resume()
    print("[\(label)] connecting ws://127.0.0.1:\(port)/ws token=\(token == nil ? "<none>" : "present")")
    task.receive { result in
        switch result {
        case .success(let message):
            if case .string(let text) = message {
                print("[\(label)] SUCCESS frame: \(text.prefix(120))")
            } else {
                print("[\(label)] SUCCESS non-string frame")
            }
        case .failure(let error):
            print("[\(label)] FAILURE: \(describe(error))")
        }
        semaphore.signal()
    }
    // Give the receive a bounded window; for the success case we exit after 1 frame.
    _ = semaphore.wait(timeout: .now() + 6)
    task.cancel(with: .goingAway, reason: nil)
    session.invalidateAndCancel()
}

// (a)+(c): against the live disposable bridge
probe(label: "presented", port: port, token: presentedToken.isEmpty ? nil : presentedToken)
if !expectedToken.isEmpty, expectedToken != presentedToken {
    probe(label: "correct-token", port: port, token: expectedToken)
}
// (b): connection-refused shape (port with no listener)
probe(label: "refused", port: "18899", token: presentedToken)
exit(0)