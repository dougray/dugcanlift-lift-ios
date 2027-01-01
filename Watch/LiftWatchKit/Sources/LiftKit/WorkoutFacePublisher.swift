import Foundation
import LiftFace
import LiftSync

/// Tells the face what the running session looks like, whenever any of what the
/// face prints changes: the draft, the guided position, the rest, the phone's
/// kg/lb and the RIR setting. The two settings are inputs like the others, because
/// the face writes the prescription in the unit and a freestyle set's effort in
/// the scale, so a change from the phone has to reach the complications before the
/// next set is logged.
///
/// It is here and not in the watch app's session model so a test can drive it. The
/// model keeps the state the screens read and forwards each of these five to the
/// property of the same name.
///
/// Publishing is once per main-actor turn however many inputs changed together, and
/// reads the newest of each when it runs. The feed drops a publish that changes
/// nothing, so setting an input to the value it has tells no one.
@MainActor
public final class WorkoutFacePublisher {
    public var draft: WorkoutDraft? { didSet { schedule() } }
    public var guided: GuidedSession? { didSet { schedule() } }
    public var rest: RestTimer { didSet { schedule() } }
    public var unit: WeightUnit { didSet { schedule() } }
    public var rir: Bool { didSet { schedule() } }

    private let feed: FaceFeed
    private let now: () -> Date
    private var pending: Task<Void, Never>?

    public init(feed: FaceFeed, unit: WeightUnit, rir: Bool, now: @escaping () -> Date = Date.init) {
        self.feed = feed
        self.unit = unit
        self.rir = rir
        self.rest = RestTimer()
        self.now = now
    }

    /// Returns once the publish a change has scheduled has run.
    public func settled() async {
        await pending?.value
    }

    private func schedule() {
        guard pending == nil else { return }
        pending = Task { @MainActor [weak self] in
            guard let self else { return }
            self.pending = nil
            self.feed.publishWorkout(
                WorkoutFaceBuilder.snapshot(draft: self.draft, guided: self.guided, rest: self.rest,
                                            unit: self.unit, rir: self.rir, now: self.now()))
        }
    }
}
