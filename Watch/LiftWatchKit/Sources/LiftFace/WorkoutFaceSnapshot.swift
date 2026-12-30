import Foundation

/// What the face shows while a lifting session runs. The app writes it into the
/// App Group whenever the session changes and clears it when the session ends.
///
/// It carries the rest's **end time**, never seconds left: a complication cannot
/// tick, so a number of seconds would be wrong the moment it was drawn, while an
/// end time lets the system count down by itself.
public struct WorkoutFaceSnapshot: Codable, Equatable, Sendable {
    public var title: String
    public var prescription: String?
    public var restEndsAt: Date?
    public var updatedAt: Date

    /// A snapshot a killed app left behind goes quiet after this long, so a
    /// workout the watch never got to end does not own the face for ever.
    public static let maxAge: TimeInterval = 8 * 3600

    public init(title: String, prescription: String?, restEndsAt: Date?, updatedAt: Date) {
        self.title = title
        self.prescription = prescription
        self.restEndsAt = restEndsAt
        self.updatedAt = updatedAt
    }

    public func isLive(at date: Date) -> Bool {
        date.timeIntervalSince(updatedAt) <= Self.maxAge
    }

    public func resting(at date: Date) -> Bool {
        guard let restEndsAt else { return false }
        return restEndsAt > date
    }
}
