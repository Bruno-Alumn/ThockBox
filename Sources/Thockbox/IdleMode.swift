import Foundation

struct IdleMode {
    private(set) var lastActivity: Date

    init(now: Date = Date()) {
        lastActivity = now
    }

    mutating func recordActivity(now: Date = Date()) {
        lastActivity = now
    }

    /// The clock was set back: pull a future timestamp back to `now` so
    /// inactivity still counts from here instead of waiting out the jump.
    mutating func clamp(to now: Date) {
        if lastActivity > now { lastActivity = now }
    }

    func isIdle(at now: Date = Date(), timeoutMinutes: Int) -> Bool {
        guard timeoutMinutes > 0 else { return false }
        return now.timeIntervalSince(lastActivity) >= TimeInterval(timeoutMinutes) * 60
    }

    /// How long until it's idle if nothing is typed. Never longer than the
    /// timeout: a last key dated in the future (the clock was set back)
    /// would have it waited for by that much more. Without a timeout it's
    /// never idle.
    func timeLeft(at now: Date = Date(), timeoutMinutes: Int) -> TimeInterval {
        guard timeoutMinutes > 0 else { return .infinity }
        let timeout = TimeInterval(timeoutMinutes) * 60
        return min(max(timeout - now.timeIntervalSince(lastActivity), 0), timeout)
    }
}
