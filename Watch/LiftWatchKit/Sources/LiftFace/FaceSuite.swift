import Foundation

/// The one shared container the watch app and its complications read and write.
/// The group is the watch's own, separate from the phone's.
public enum FaceSuite {
    public static let appGroup = "group.com.dugcanlift.watch"

    /// The App Group's defaults, or `.standard` where the group is not
    /// available (a unit-test host, or a build signed without the capability).
    public static func defaults() -> UserDefaults {
        UserDefaults(suiteName: appGroup) ?? .standard
    }
}
