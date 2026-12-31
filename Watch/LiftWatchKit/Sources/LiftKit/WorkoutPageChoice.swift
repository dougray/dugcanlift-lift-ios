import Foundation

/// The workout pager's remembered page, for one workout only. A page chosen in
/// one workout (Summary, at the end) must never be where the next one opens, so
/// the choice is cleared whenever the workout changes or ends.
public struct WorkoutPageChoice<Page: Hashable> {
    public var chosen: Page?
    private var draftID: UUID?

    public init() {}

    /// Call with the live draft's id (nil when there is none), on every change.
    public mutating func observe(draftID: UUID?) {
        guard draftID != self.draftID else { return }
        self.draftID = draftID
        chosen = nil
    }
}

/// Where the first screen's vertical pager opens: on the face, except while a run
/// failed to reach Health, whose notice and Try Again live on the start page.
public enum StartPagerPage {
    case face, start

    public static func landing(failedExportPending: Bool) -> StartPagerPage {
        failedExportPending ? .start : .face
    }
}
