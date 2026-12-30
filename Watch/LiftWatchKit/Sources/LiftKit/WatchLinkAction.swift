import Foundation
import LiftFace

/// What the app does with a `liftwatch://` link, given what is on screen. The
/// rule is one line: a link never interrupts what the lifter or runner is doing,
/// and never invents a workout that is not running.
public enum WatchLinkAction: Equatable {
    case ignore
    /// Open the food log over the face.
    case pushLog
    /// Select the live workout's own page.
    case showWorkout

    public static func resolve(_ link: WatchLink, route: WatchRoute) -> WatchLinkAction {
        switch (route, link) {
        case (.outdoorActivity, _): return .ignore
        case (.workout, .log): return .ignore
        case (.workout, .workout): return .showWorkout
        case (.start, .log): return .pushLog
        case (.start, .workout): return .ignore
        }
    }
}
