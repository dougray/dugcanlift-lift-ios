import Foundation

/// Which state a complication's snapshot is built from.
///
/// The gallery and the face picker ask for a snapshot in a preview, and a sample is
/// right there. Anywhere else the system shows the snapshot as the face's own, so it
/// must be the real day: a sample there is somebody else's calories on the wrist. The
/// real day is only read when it is wanted, because a preview does not wait on a
/// Health query.
public enum SnapshotSource {
    /// `sample` in a preview. Otherwise the real day, or `sample` when it could not be
    /// read: a snapshot has to answer, and the timeline that follows corrects it.
    public static func resolve<T>(isPreview: Bool, sample: @autoclosure () -> T,
                                  real: () async -> T?) async -> T {
        if isPreview { return sample() }
        if let day = await real() { return day }
        return sample()
    }
}
