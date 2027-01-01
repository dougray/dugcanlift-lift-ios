import Foundation

/// The rest countdown's digits, "01:12", the same on both watches (Wear's
/// `RestTimer.format`): two digits each side of the colon, rounded rather than
/// truncated, and never below zero, so a countdown that ended while nobody was
/// looking reads 00:00 and never counts back up.
///
/// The app's own face draws this and redraws each second while a rest runs
/// (`FaceRedraw`). A complication cannot tick, so it keeps the system's own timer
/// text, which counts by itself and cannot be formatted.
public enum RestClock {
    public static func text(secondsLeft: TimeInterval) -> String {
        let total = Int(max(0, secondsLeft).rounded())
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    public static func text(until end: Date, now: Date) -> String {
        text(secondsLeft: end.timeIntervalSince(now))
    }
}

/// When the app's face next has to redraw: every whole second while a rest runs,
/// and at the instant it ends, then once a minute. The rest's end is a redraw of
/// its own, so a face that was off screen when the rest ended still comes back
/// without the countdown.
public enum FaceRedraw {
    public static func next(after date: Date, restEndsAt: Date?) -> Date {
        let t = date.timeIntervalSinceReferenceDate
        if let end = restEndsAt, end > date {
            return min(Date(timeIntervalSinceReferenceDate: t.rounded(.down) + 1), end)
        }
        return Date(timeIntervalSinceReferenceDate: (t / 60).rounded(.down) * 60 + 60)
    }
}

/// What the rest line of the workout face says, decided here so a test can read it
/// and the view only draws it.
public enum RestLine: Equatable, Sendable {
    /// The app's own face: the digits "01:12", redrawn each second.
    case clock(String)
    /// A complication: the system's own timer text for this end time. It counts by
    /// itself and cannot be formatted.
    case systemTimer(until: Date)
}

extension WorkoutFaceSnapshot {
    /// nil when no rest is set. `ticks` is the app's face, which redraws each second.
    public func restLine(ticks: Bool, now: Date) -> RestLine? {
        guard let end = restEndsAt else { return nil }
        return ticks ? .clock(RestClock.text(until: end, now: now)) : .systemTimer(until: end)
    }
}
