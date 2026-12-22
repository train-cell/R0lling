import Foundation
#if canImport(Glibc)
import Glibc
#endif

// P8-T4 (master plan §8): «timeout → retry policy» — the bounded retry policy for
// AI HTTP calls, extracted as a PURE, deterministic value type following the
// repo's established backoff-seam pattern (`ReconnectBackoff`, P5-T1: "the
// schedule extracted as a pure, injectable function").
//
// Contract properties (pinned by Tests/R0llingTests/AIFailureBehaviorTests.swift):
//   - BOUNDED attempts: totalAttempts = maxRetryCount + 1 (production: 3). No
//     infinite loop — the attempt bound ends the retry loop by construction.
//   - CAPPED exponential backoff: delay = base · 2^attempt, clamped to the
//     schedule length (total function, ReconnectBackoff-style). Production:
//     0.4s → 0.8s, then the typed error surfaces.
//   - Alignment with transport backoff: same SHAPE as `ReconnectBackoff`
//     (deterministic, capped-exponential, finite). Intentionally shorter than
//     the WS reconnect schedule (2/4/8/15/30s): a request retry budget must
//     not stall the UI for minutes — after exhaustion the caller gets a typed
//     error state (7006/7106), never a fabricated answer.
//   - Retryable statuses: transient HTTP codes only; permanent rejections
//     (400/401/403/404/422…) fail fast on the first attempt. Transport-level
//     failures (timeout, connection refused) retry within the bound.

/// Bounded retry policy for `AIHTTPClient.postJSON` (P8-T4).
public struct AIRetryPolicy: Sendable, Equatable {
    /// Production schedule — the single source of truth for the retry bounds
    /// (`AIHTTPClient.maxRetryCount` / `retryBaseDelaySeconds` mirror it).
    public static let production = AIRetryPolicy(maxRetryCount: 2, baseDelaySeconds: 0.4)

    /// Transient HTTP statuses worth retrying (moved verbatim from AIHTTPClient).
    public static let retryableStatusCodes: Set<Int> = [408, 425, 429, 500, 502, 503, 504]

    /// Number of retries AFTER the initial attempt (production: 2 → 3 total).
    public let maxRetryCount: Int
    /// Base delay for the capped-exponential schedule (production: 0.4s).
    public let baseDelaySeconds: TimeInterval

    public init(maxRetryCount: Int, baseDelaySeconds: TimeInterval) {
        precondition(maxRetryCount >= 0, "maxRetryCount must be non-negative")
        precondition(baseDelaySeconds > 0, "baseDelaySeconds must be positive")
        self.maxRetryCount = maxRetryCount
        self.baseDelaySeconds = baseDelaySeconds
    }

    /// Total HTTP attempts (initial + retries). Bounded — never infinite.
    public var totalAttempts: Int { maxRetryCount + 1 }

    /// Whether another attempt is allowed after the given 0-based attempt index.
    public func canRetry(attempt: Int) -> Bool { attempt < maxRetryCount }

    /// Capped-exponential delay before the retry of the given 0-based attempt.
    /// Clamped to the schedule (ReconnectBackoff pattern): out-of-range attempts
    /// clamp to the first/last entry — total function, no crash path.
    public func delaySeconds(beforeRetryOfAttempt attempt: Int) -> TimeInterval {
        let index = min(max(attempt, 0), max(0, maxRetryCount - 1))
        return baseDelaySeconds * pow(2.0, Double(index))
    }

    /// Full retry decision: `httpStatus == nil` means a transport-level failure
    /// (timeout, connection refused), which retries within the attempt bound.
    public func shouldRetry(httpStatus: Int?, attempt: Int) -> Bool {
        guard canRetry(attempt: attempt) else { return false }
        if let httpStatus { return Self.retryableStatusCodes.contains(httpStatus) }
        return true
    }
}