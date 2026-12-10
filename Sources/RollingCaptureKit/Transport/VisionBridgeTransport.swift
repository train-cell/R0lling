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
/// - When the server rejects the Bearer token at handshake (HTTP 401), conformers
///   SHOULD deliver `.failure(VisionBridgeAuthError.tokenRejected)` — the client's
///   backoff policy must NOT retry a rejected token (P5-T4: "expired token → clear
///   error, not a silent loop"). The production transport confirms rejection with an
///   authenticated /activity probe (the 401 status is invisible in URLSession errors).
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

/// Typed authentication failure: the bridge rejected the Bearer token at
/// handshake (HTTP 401). Distinct from transient transport failures — the
/// reconnect backoff policy MUST NOT retry a rejected token (P5-T4 contract:
/// "expired token → clear error, not a silent loop"). Static, token-free
/// description (R7 / F-KN-4 discipline).
public enum VisionBridgeAuthError: Error, LocalizedError, Equatable {
    case tokenRejected

    public var errorDescription: String? {
        switch self {
        case .tokenRejected:
            return "Vision Bridge rejected the token — re-pair or update it in Settings"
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
    /// P5-T4: kept for the auth-failure probe (headers are replayed on /activity;
    /// never logged, never in URLs — R7). Cleared with the session on teardown.
    private var lastConnectRequest: VisionBridgeConnectRequest?

    // MARK: - VisionBridgeTransport

    func connect(request: VisionBridgeConnectRequest, handler: @escaping (VisionBridgeTransportEvent) -> Void) {
        // Supersede any previous session BEFORE creating the new one, so stale
        // receive/close callbacks are dropped by the task-identity guards below
        // (pre-P5 ordering, VisionBridgeClient.swift:139-147).
        teardownSession()
        self.handler = handler
        self.lastConnectRequest = request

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

    /// Derives the authenticated /activity probe URL from a WS connect URL
    /// (ws→http, wss→https; same host/port; path forced to /activity; query and
    /// fragment dropped — the probe carries auth in HEADERS only, R7). Returns nil
    /// for non-WS schemes. P5-T4: the production transport uses this to confirm a
    /// -1011 handshake rejection with an authenticated probe (R9: the HTTP 401
    /// status is NOT visible in the URLSessionWebSocketTask error — see
    /// docs/merge-evidence/P5-T4/r9-error-shape.log).
    static func authProbeURL(from wsURL: URL) -> URL? {
        guard var comps = URLComponents(url: wsURL, resolvingAgainstBaseURL: false) else { return nil }
        switch comps.scheme?.lowercased() {
        case "ws": comps.scheme = "http"
        case "wss": comps.scheme = "https"
        default: return nil
        }
        guard let host = comps.host, !host.isEmpty else { return nil }
        comps.path = "/activity"
        comps.query = nil
        comps.fragment = nil
        return comps.url
    }

    private func teardownSession() {
        let oldTask = webSocketTask
        let oldSession = urlSession
        webSocketTask = nil
        urlSession = nil
        handler = nil
        lastConnectRequest = nil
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
                // P5-T4: a handshake rejection (-1011) is confirmed with an
                // authenticated /activity probe before delivery — the 401 status
                // is invisible in the URLSession error (R9 evidence:
                // docs/merge-evidence/P5-T4/r9-error-shape.log). Other failures
                // are transport errors and pass through unchanged.
                if Self.isHandshakeRejection(error) {
                    self.probeAuthThenDeliver(task: task, originalError: error)
                } else {
                    self.handler?(.failure(error))
                }
            }
        }
    }

    // MARK: - P5-T4 auth-failure classification (production transport)

    /// R9 grounding (r9-error-shape.log): the real bridge answers a wrong-token WS
    /// handshake with HTTP 401 BEFORE upgrade; URLSessionWebSocketTask surfaces it
    /// as NSURLErrorDomain -1011 ("bad response") with NO HTTP status in userInfo.
    /// -1011 is ambiguous (any non-101 response), so it triggers the probe; -1004
    /// (cannot connect) and all other codes are plain transport failures.
    /// (Raw code pinned as a named constant: the NSURLError Swift enum is not in
    /// scope under this toolchain's Foundation.)
    private static let badServerResponseCode = -1011

    private static func isHandshakeRejection(_ error: Error) -> Bool {
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code == Self.badServerResponseCode
    }

    /// Confirms a handshake rejection with an authenticated GET /activity (the same
    /// Bearer headers as the WS request; server.py:543-569 — 401 = rejected token,
    /// 200/429/5xx = not an auth rejection). ONLY HTTP 401 is reclassified as
    /// .tokenRejected; everything else keeps the original transport error → normal
    /// backoff. Delivery is marshalled to main (the transport's delegate queue) and
    /// re-checked against session identity: a superseded/cancelled session during
    /// the probe drops the result (no zombie callback).
    private func probeAuthThenDeliver(task: URLSessionWebSocketTask, originalError: Error) {
        guard let request = lastConnectRequest,
              let probeURL = Self.authProbeURL(from: request.url) else {
            handler?(.failure(originalError))
            return
        }
        var probeRequest = URLRequest(url: probeURL)
        probeRequest.timeoutInterval = 3
        for (field, value) in request.headers {
            probeRequest.setValue(value, forHTTPHeaderField: field)
        }
        let session = URLSession(configuration: .ephemeral)
        session.dataTask(with: probeRequest) { [weak self] _, response, _ in
            session.invalidateAndCancel()
            DispatchQueue.main.async { [weak self] in
                guard let self, task === self.webSocketTask else { return } // superseded/cancelled mid-probe
                let status = (response as? HTTPURLResponse)?.statusCode
                if status == 401 {
                    self.handler?(.failure(VisionBridgeAuthError.tokenRejected))
                } else {
                    self.handler?(.failure(originalError))
                }
            }
        }.resume()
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