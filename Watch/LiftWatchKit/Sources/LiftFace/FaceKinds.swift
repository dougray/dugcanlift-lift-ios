import Foundation

/// The complication kinds, named once so the extension that declares one and
/// the watch app that reloads it cannot disagree.
public enum FaceKinds {
    public static let today = "LiftToday"
    public static let steps = "LiftSteps"
}
