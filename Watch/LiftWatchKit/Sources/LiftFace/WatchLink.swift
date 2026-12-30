import Foundation

/// Where a complication tap goes: `liftwatch://log` or `liftwatch://workout`.
/// A tap is only a request; the app decides whether it can be honoured
/// (`WatchLinkAction`), so a link can never interrupt a recording.
public enum WatchLink: Equatable, Sendable {
    case log, workout

    public static let scheme = "liftwatch"

    public var url: URL {
        switch self {
        case .log: return URL(string: "liftwatch://log")!
        case .workout: return URL(string: "liftwatch://workout")!
        }
    }

    /// Scheme `liftwatch` and host `log` or `workout`, in any case, with no path.
    /// A query is ignored; anything else is nil.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              url.path.isEmpty || url.path == "/" else { return nil }
        switch url.host?.lowercased() {
        case "log": self = .log
        case "workout": self = .workout
        default: return nil
        }
    }
}
