import Foundation

// P5-T1 — deterministic reconnect backoff (handoff item 5 from P2-T3: the
// schedule extracted as a pure, injectable function; design requirement 3).

/// Capped exponential reconnect schedule. Jitter policy AS IMPLEMENTED: none —
/// the schedule is fully deterministic (pre-P5 VisionBridgeClient.swift:521-523).
/// P5-T4 (reconnect/offline/token rotation) may inject jitter behind this seam
/// without touching client logic.
public struct ReconnectBackoff {
    /// Production schedule in seconds: 2, 4, 8, 15, then capped at 30 forever
    /// (never gives up permanently on mobile/elevator drops).
    public static let defaultSchedule: [Double] = [2.0, 4.0, 8.0, 15.0, 30.0]

    /// The attempt number at which the client surfaces the user-facing
    /// "check host/Tailscale" hint (pre-P5 VisionBridgeClient.swift:524-526).
    public static let persistentFailureAttempt = 5

    public let schedule: [Double]

    public init(schedule: [Double] = ReconnectBackoff.defaultSchedule) {
        precondition(!schedule.isEmpty, "ReconnectBackoff requires a non-empty schedule")
        self.schedule = schedule
    }

    /// Delay before the given 1-based attempt; capped exponential
    /// (index min(attempt-1, count-1)). Non-positive attempts clamp to the first
    /// entry — total function, no crash path.
    public func delay(forAttempt attempt: Int) -> Double {
        schedule[min(max(attempt, 1) - 1, schedule.count - 1)]
    }
}