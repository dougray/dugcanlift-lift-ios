import Foundation

/// What a HealthKit steps read said, with no HealthKit in it, so the rules below
/// are testable on the Mac.
public struct StepsReading: Equatable, Sendable {
    /// Whether this app has been asked for step access: `shouldRequest` is "never
    /// asked", `asked` is "asked, whatever the answer" (HealthKit hides a refusal),
    /// `unknown` is "could not tell".
    public enum Request: Equatable, Sendable { case shouldRequest, asked, unknown }

    public var request: Request
    /// Today's cumulative steps, nil when HealthKit holds none.
    public var sum: Double?
    /// The query itself errored (a locked watch, for one).
    public var failed: Bool

    public init(request: Request, sum: Double?, failed: Bool) {
        self.request = request
        self.sum = sum
        self.failed = failed
    }
}

public enum StepsResolver {
    /// Never a confident zero:
    /// - never asked: `.needsPermission`, whatever else came back;
    /// - the query failed: today's cached count, or nothing (`.unknown`);
    /// - a sum: that count;
    /// - no value: a zero only if a read has ever worked here (a new day, or a
    ///   person who has not moved), otherwise `.needsPermission`, because a refusal
    ///   looks exactly like no steps. Not a zero either once today already counted
    ///   some: a day's steps only add up, so "no data" after that is access taken
    ///   away, and the face says nothing.
    public static func state(_ reading: StepsReading, todayKey: String,
                             cache: (dayKey: String, count: Int)?, everRead: Bool) -> StepsState {
        if reading.request == .shouldRequest { return .needsPermission }
        if reading.failed {
            if let cache, cache.dayKey == todayKey { return .count(cache.count) }
            return .unknown
        }
        if let sum = reading.sum {
            return .count(sum.isFinite ? Int(max(0, sum).rounded(.towardZero)) : 0)
        }
        if let cache, cache.dayKey == todayKey, cache.count > 0 { return .unknown }
        return everRead ? .count(0) : .needsPermission
    }
}
