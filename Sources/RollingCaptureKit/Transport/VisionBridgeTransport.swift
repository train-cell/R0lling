import Foundation

// P5-T1 — the network seam (master plan §8 P5-T1 contract): ALL channel-mode
// logic runs against this protocol, so tests inject a fake transport (design
// requirement 1). The production URLSession implementation lives at the bottom
// of this file; pure wire encode/decode lives in BridgeMessage/BridgeOutbound/
// BridgeMultipart, the reconnect schedule in ReconnectBackoff.

/// The network seam (master plan §8 P5-T1 contract): ALL channel-mode logic runs
/// against this protocol, so tests inject a fake transport (design requirement 1).
///
/// Semantics every conformer MUST honor:
/// - `connect` may be called repeatedly; each call supersedes any previous session
///   and events from the superseded session must NOT be delivered afterwards.
/// - `send`/`ping` completions fire exactly once per call; with no active session
///   they fail with `VisionBridgeTransportError.noActiveSession` (total functions).
/// - `cancel` is idempotent and callable from any state; `connect` after `cancel`
///   establishes a fresh session. No zombie callbacks survive cancellation.
public protocol VisionBridgeTransport: AnyObject {
    func connect(request: VisionBridgeConnectRequest, handler: @escaping (VisionBridgeTransportEvent) -> Void)
    func send(text: String, completion: @escaping (Error?) -> Void)
    func ping(completion: @escaping (Error?) -> Void)
    func cancel()
}

/// Connection parameters. The Bearer token travels in `headers` ONLY — never in
/// `url` (R7; P2-T3 finding F3: Foundation percent-decodes URL hosts, so URL
/// strings are not a safe or canonical token carrier).
public struct VisionBridgeConnectRequest {
    public let url: URL
    public let headers: [String: String]

    public init(url: URL, headers: [String: String] = [:]) {
        self.url = url
        self.headers = headers
    }
}

/// Events delivered by a transport session.
public enum VisionBridgeTransportEvent {
    /// A text frame arrived (binary frames are UTF-8 decoded before delivery).
    case message(String)
    /// The session failed (receive error). Consumer reports + reconnects.
    case failure(Error)
    /// The session closed via the protocol-level close handshake (no error report).
    case closed
}

public enum VisionBridgeTransportError: Error, LocalizedError {
    case noActiveSession

    public var errorDescription: String? {
        switch self {
        case .noActiveSession:
            return "No active Vision Bridge session"
        }
    }
}

/// Production transport: URLSessionWebSocketTask behind the VisionBridgeTransport
/// seam. Faithfully reproduces the pre-P5 socket semantics (VisionBridgeClient.swift
/// :131-213, :496-570): fresh session per connect, stale-callback identity guards
/// (the `task === webSocket` pattern), delegate close events, ping liveness.
final class URLSessionVisionBridgeTransport: NSObject, VisionBridgeTransport, URLSessionWebSocketDelegate {
    private var urlSession: URLSession?
    private var webSocketTask: URLSessionWebSocketTask?
    private var handler: ((VisionBridgeTransportEvent) -> Void)?

    // MARK: - VisionBridgeTransport

    func connect(request: VisionBridgeConnectRequest, handler: @escaping (VisionBridgeTransportEvent) -> Void) {
        // Supersede any previous session BEFORE creating the new one, so stale
        // receive/close callbacks are dropped by the task-identity guards below
        // (pre-P5 ordering, VisionBridgeClient.swift:139-147).
        teardownSession()
        self.handler = handler

        let session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
        urlSession = session
        var urlRequest = URLRequest(url: request.url)
        for (field, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: field)
        }
        let task = session.webSocketTask(with: urlRequest)
        webSocketTask = task
        task.resume()
        receiveNext(for: task)
    }

    func send(text: String, completion: @escaping (Error?) -> Void) {
        guard let task = webSocketTask else {
            completion(VisionBridgeTransportError.noActiveSession)
            return
        }
        task.send(.string(text)) { error in completion(error) }
    }

    func ping(completion: @escaping (Error?) -> Void) {
        guard let task = webSocketTask else {
            completion(VisionBridgeTransportError.noActiveSession)
            return
        }
        task.sendPing { error in completion(error) }
    }

    func cancel() {
        teardownSession()
    }

    // MARK: - Private

    private func teardownSession() {
        let oldTask = webSocketTask
        let oldSession = urlSession
        webSocketTask = nil
        urlSession = nil
        handler = nil
        oldTask?.cancel(with: .goingAway, reason: nil)
        oldSession?.invalidateAndCancel()
    }

    private func receiveNext(for task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            // Stale/superseded/cancelled sessions are dropped here (pre-P5
            // `task === self.webSocket` guard, VisionBridgeClient.swift:185/:200).
            guard let self, task === self.webSocketTask else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text):
                    self.handler?(.message(text))
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        self.handler?(.message(text))
                    }
                @unknown default:
                    break
                }
                self.receiveNext(for: task)
            case .failure(let error):
                self.handler?(.failure(error))
            }
        }
    }

    // MARK: - URLSessionWebSocketDelegate

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol proto: String?) {
        print("[Bridge] WebSocket opened")
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        print("[Bridge] WebSocket closed: \(closeCode.rawValue)")
        guard webSocketTask === self.webSocketTask else { return } // stale/superseded/cancelled
        handler?(.closed)
    }
}