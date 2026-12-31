import Foundation

/// What the face knows about today's steps. There is no zero for "cannot
/// know": a confident `0` beside a moving Activity ring reads as a broken app.
public enum StepsState: Equatable, Sendable {
    case count(Int)
    /// Not asked yet, or asked and nothing ever read (HealthKit hides a refusal).
    case needsPermission
    /// A read failed (a locked watch): the line is left out.
    case unknown
}

/// A steps state held in memory with the day it was read for. The app keeps the
/// last one between reads; across midnight, or on a wake the next morning, it is
/// yesterday's until the new read lands, and must not be drawn as today's.
public struct StepsForDay: Equatable, Sendable {
    public var dayKey: String
    public var state: StepsState

    public init(dayKey: String, state: StepsState) {
        self.dayKey = dayKey
        self.state = state
    }

    /// A count only on the day it was read; the permission line is about the
    /// watch, not the day, so it carries over.
    public func state(onDay key: String) -> StepsState {
        if case .count = state, dayKey != key { return .unknown }
        return state
    }
}
