import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Signals that a response exceeded the configured byte limit before it was fully buffered.
struct AIHTTPResponseTooLarge: Error, Equatable {
    let maximumBytes: Int
}

/// The outbound JSON payload is rejected before URLSession can buffer or send it.
public struct AIRequestBodyTooLarge: Error, Equatable, LocalizedError, Sendable {
    public let maximumBytes: Int

    public init(maximumBytes: Int) {
        self.maximumBytes = maximumBytes
    }

    public var errorDescription: String? {
        "Το αίτημα προς το AI είναι πολύ μεγάλο για ασφαλή αποστολή. Μείωσε το κείμενο ή τα καρέ εικόνας και δοκίμασε ξανά."
    }
}

/// Redirects are rejected so an authenticated POST body cannot be replayed to
/// an origin that was never accepted by the provider endpoint validator.
struct AIHTTPRedirectRejected: Error, Equatable {}

/// URLSession delegate that accumulates only bounded response bodies.
/// It also enforces the limit when Content-Length is absent or inaccurate.
final class BoundedURLSessionDataLoader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct PendingResponse {
        let maximumBytes: Int
        let continuation: CheckedContinuation<(Data, URLResponse), Error>
        var response: URLResponse?
        var data = Data()
    }

    private let lock = NSLock()
    private var pending: [Int: PendingResponse] = [:]
    private var session: URLSession!

    init(configuration: URLSessionConfiguration = .default) {
        super.init()
        self.session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    func data(for request: URLRequest, maximumBytes: Int) async throws -> (Data, URLResponse) {
        precondition(maximumBytes > 0)
        let cancellation = DataTaskCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.dataTask(with: request)
                cancellation.install(task)
                lock.lock()
                pending[task.taskIdentifier] = PendingResponse(
                    maximumBytes: maximumBytes,
                    continuation: continuation
                )
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            cancellation.cancel()
        }
    }

    func invalidate() {
        session.invalidateAndCancel()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var continuation: CheckedContinuation<(Data, URLResponse), Error>?
        lock.lock()
        if let state = pending.removeValue(forKey: task.taskIdentifier) {
            continuation = state.continuation
        }
        lock.unlock()

        // Do not let URLSession replay the original body or Authorization header.
        completionHandler(nil)
        continuation?.resume(throwing: AIHTTPRedirectRejected())
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        var oversizedContinuation: CheckedContinuation<(Data, URLResponse), Error>?
        var maximumBytes: Int?
        lock.lock()
        if let state = pending[dataTask.taskIdentifier] {
            if response.expectedContentLength > Int64(state.maximumBytes) {
                oversizedContinuation = state.continuation
                maximumBytes = state.maximumBytes
                pending.removeValue(forKey: dataTask.taskIdentifier)
            } else {
                var updated = state
                updated.response = response
                pending[dataTask.taskIdentifier] = updated
            }
        }
        lock.unlock()

        if let oversizedContinuation {
            oversizedContinuation.resume(throwing: AIHTTPResponseTooLarge(maximumBytes: maximumBytes ?? 1))
            completionHandler(.cancel)
        } else {
            completionHandler(.allow)
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive data: Data
    ) {
        var oversizedContinuation: CheckedContinuation<(Data, URLResponse), Error>?
        var maximumBytes: Int?
        lock.lock()
        if var state = pending[dataTask.taskIdentifier] {
            if data.count > state.maximumBytes - state.data.count {
                oversizedContinuation = state.continuation
                maximumBytes = state.maximumBytes
                pending.removeValue(forKey: dataTask.taskIdentifier)
            } else {
                state.data.append(data)
                pending[dataTask.taskIdentifier] = state
            }
        }
        lock.unlock()

        if let oversizedContinuation {
            oversizedContinuation.resume(throwing: AIHTTPResponseTooLarge(maximumBytes: maximumBytes ?? 1))
            dataTask.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        lock.lock()
        let state = pending.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        guard let state else { return }

        if let error {
            state.continuation.resume(throwing: error)
        } else if let response = state.response {
            state.continuation.resume(returning: (state.data, response))
        } else {
            state.continuation.resume(throwing: URLError(.badServerResponse))
        }
    }
}

private final class DataTaskCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var isCancelled = false

    func install(_ task: URLSessionDataTask) {
        lock.lock()
        self.task = task
        let shouldCancel = isCancelled
        lock.unlock()
        if shouldCancel { task.cancel() }
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let task = self.task
        lock.unlock()
        task?.cancel()
    }
}

/// Production HTTP client για OpenAI-compatible AI endpoints.
/// Retry/timeout + cancelation · ποτέ δεν επιστρέφει Authorization ή raw body στο UI.
public enum AIHTTPClient {
    public static let defaultTimeoutSeconds: TimeInterval = 30.0
    public static let hermesTimeoutSeconds: TimeInterval = 20.0
    public static let defaultMaximumRequestBytes: Int = 10 * 1024 * 1024
    // P8-T4: the bounded retry policy is a pure type (AIRetryPolicy — the
    // ReconnectBackoff pattern); these public constants mirror it for callers.
    public static let maxRetryCount: Int = AIRetryPolicy.production.maxRetryCount
    public static let retryBaseDelaySeconds: TimeInterval = AIRetryPolicy.production.baseDelaySeconds

    public struct RequestConfig: Sendable {
        public let url: URL
        public let bearerToken: String
        public let body: Data
        public let maximumRequestBytes: Int
        public let timeout: TimeInterval
        public let errorDomain: String
        public let httpRejectedCode: Int
        public let responseTooLargeCode: Int
        public let maximumResponseBytes: Int
        public let transportCode: Int
        public let retryExhaustedCode: Int
        public let httpRejectedMessagePrefix: String
        public let transportMessage: String

        public init(
            url: URL,
            bearerToken: String,
            body: Data,
            timeout: TimeInterval,
            maximumRequestBytes: Int = AIHTTPClient.defaultMaximumRequestBytes,
            errorDomain: String,
            httpRejectedCode: Int,
            responseTooLargeCode: Int,
            maximumResponseBytes: Int = 8 * 1024 * 1024,
            transportCode: Int,
            retryExhaustedCode: Int,
            httpRejectedMessagePrefix: String,
            transportMessage: String
        ) {
            self.url = url
            self.bearerToken = bearerToken
            self.body = body
            self.maximumRequestBytes = max(1, maximumRequestBytes)
            self.timeout = timeout
            self.errorDomain = errorDomain
            self.httpRejectedCode = httpRejectedCode
            self.responseTooLargeCode = responseTooLargeCode
            self.maximumResponseBytes = max(1, maximumResponseBytes)
            self.transportCode = transportCode
            self.retryExhaustedCode = retryExhaustedCode
            self.httpRejectedMessagePrefix = httpRejectedMessagePrefix
            self.transportMessage = transportMessage
        }
    }

    /// Εκτελεί POST με Bearer auth, retries σε transient failures, σεβασμό cancelation.
    public static func postJSON(_ config: RequestConfig) async throws -> Data {
        try await postJSON(config, using: Self.responseLoader)
    }

    static func postJSON(_ config: RequestConfig, using responseLoader: BoundedURLSessionDataLoader) async throws -> Data {
        guard config.body.count <= config.maximumRequestBytes else {
            throw AIRequestBodyTooLarge(maximumBytes: config.maximumRequestBytes)
        }

        var lastError: Error?
        // P8-T4: bounded retry decisions + capped-exponential delays come from the
        // pure policy (single source of truth; behavior identical to the former
        // inline constants — pinned by AIHTTPClientTests + AIFailureBehaviorRetryPolicyTests).
        let retryPolicy = AIRetryPolicy.production

        for attempt in 0...retryPolicy.maxRetryCount {
            try Task.checkCancellation()

            R0llingTelemetry.shared.log(.ai, stathmi: .info, "AI HTTP POST αίτημα προς \(config.url.host ?? "endpoint") (\(config.body.count) bytes, attempt \(attempt + 1))")

            var request = URLRequest(url: config.url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(config.bearerToken)", forHTTPHeaderField: "Authorization")
            request.timeoutInterval = config.timeout
            request.httpBody = config.body

            do {
                try Task.checkCancellation()
                let (data, response) = try await responseLoader.data(
                    for: request,
                    maximumBytes: config.maximumResponseBytes
                )

                guard let httpResponse = response as? HTTPURLResponse else {
                    throw AIErrorTaxonomy.makeError(
                        domain: config.errorDomain,
                        code: config.httpRejectedCode,
                        message: "\(config.httpRejectedMessagePrefix) (HTTP -1)."
                    )
                }

                if (200...299).contains(httpResponse.statusCode) {
                    R0llingTelemetry.shared.log(.ai, stathmi: .info, "AI HTTP επιτυχία HTTP \(httpResponse.statusCode) (\(data.count) bytes)")
                    return data
                }

                // SEC-005: status-only · όχι raw body.
                let rejected = AIErrorTaxonomy.makeError(
                    domain: config.errorDomain,
                    code: config.httpRejectedCode,
                    message: "\(config.httpRejectedMessagePrefix) (HTTP \(httpResponse.statusCode))."
                )
                R0llingTelemetry.shared.log(.ai, stathmi: .error, "AI HTTP απόρριψη: HTTP \(httpResponse.statusCode)")

                if retryPolicy.shouldRetry(httpStatus: httpResponse.statusCode, attempt: attempt) {
                    lastError = rejected
                    try await sleepBackoff(attempt: attempt, policy: retryPolicy)
                    continue
                }
                throw rejected
            } catch is CancellationError {
                throw CancellationError()
            } catch is AIHTTPResponseTooLarge {
                throw AIErrorTaxonomy.makeError(
                    domain: config.errorDomain,
                    code: config.responseTooLargeCode,
                    message: "Η απάντηση του AI υπερβαίνει το επιτρεπόμενο μέγεθος."
                )
            } catch is AIHTTPRedirectRejected {
                throw AIErrorTaxonomy.makeError(
                    domain: config.errorDomain,
                    code: config.transportCode,
                    message: "Το AI endpoint επέστρεψε μη επιτρεπτή ανακατεύθυνση."
                )
            } catch let typed as NSError where typed.domain == config.errorDomain {
                if typed.code == config.httpRejectedCode || typed.code == config.responseTooLargeCode {
                    throw typed
                }
                lastError = typed
                if retryPolicy.canRetry(attempt: attempt) {
                    try await sleepBackoff(attempt: attempt, policy: retryPolicy)
                    continue
                }
                throw typed
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                    throw CancellationError()
                }
                lastError = error
                if retryPolicy.canRetry(attempt: attempt) {
                    try await sleepBackoff(attempt: attempt, policy: retryPolicy)
                    continue
                }
            }
        }

        if let nsError = lastError as? NSError, nsError.domain == config.errorDomain {
            throw nsError
        }

        throw AIErrorTaxonomy.makeError(
            domain: config.errorDomain,
            code: config.retryExhaustedCode,
            message: config.transportMessage,
            underlying: lastError
        )
    }

    private static func sleepBackoff(attempt: Int, policy: AIRetryPolicy) async throws {
        try Task.checkCancellation()
        let delay = policy.delaySeconds(beforeRetryOfAttempt: attempt)
        let nanos = UInt64(delay * 1_000_000_000)
        try await Task.sleep(nanoseconds: nanos)
    }

    private static let responseLoader = BoundedURLSessionDataLoader()
}
