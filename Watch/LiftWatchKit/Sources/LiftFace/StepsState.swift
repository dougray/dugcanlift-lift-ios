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
