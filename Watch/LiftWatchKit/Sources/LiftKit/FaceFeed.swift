import Combine
import Foundation
import LiftFace
import LiftSync

/// The watch's side of the face: the ledger of what was logged here, and the
/// phone's goals and totals, kept in the App Group so the app and its
/// complications read the same ones. One object, so the one place that records a
/// food, hears an acknowledgement or sees the session change tells the face
/// once, and only when something actually changed.
public final class FaceFeed: ObservableObject {
    /// Bumped on every real change, for a view that wants to redraw.
    @Published public private(set) var revision = 0
    /// Called once per real change: the app reloads its complications here.
    public var onChange: () -> Void = {}

    private let ledger: DayLedgerStore
    private let inputs: FaceInputStore
    private let now: () -> Date

    public init(ledger: DayLedgerStore = .init(), inputs: FaceInputStore = .init(),
                now: @escaping () -> Date = Date.init) {
        self.ledger = ledger
        self.inputs = inputs
        self.now = now
    }

    private func changed() {
        revision += 1
        onChange()
    }

    /// A food with known macros, kept the moment it is logged. The standalone
    /// food log forgets it on export or acknowledgement; the ledger never does,
    /// so the face does not lose the day's food when the phone takes it over.
    public func recordFood(_ food: WatchFood, grams: Double, loggedAt: Date, syncID: UUID?) {
        let entry = DayLedger.Entry(food: food, grams: grams, loggedAt: loggedAt, syncID: syncID)
        ledger.append(entry, now: now())
        changed()
    }

    /// The phone has stored the food: marks it, never removes it. The phone's
    /// next total counts it, and until then the entry still counts here.
    public func acknowledgeFood(syncID: UUID, at date: Date) {
        if ledger.acknowledge(syncID: syncID, at: date) { changed() }
    }

    public func receive(context: [String: Any]) {
        if inputs.receive(context: context) { changed() }
    }

    /// The running session, or nil when it ends. A new `updatedAt` alone is not a
    /// change: it would reload the complications for nothing.
    public func publishWorkout(_ snapshot: WorkoutFaceSnapshot?) {
        let current = inputs.workout
        if current == snapshot { return }
        if var a = current, var b = snapshot {
            a.updatedAt = b.updatedAt
            b.updatedAt = a.updatedAt
            if a == b { return }
        }
        inputs.setWorkout(snapshot)
        changed()
    }

    /// A process that was killed mid-workout leaves its snapshot behind; nothing
    /// is lifting now, so a launch clears it.
    public func launch() {
        guard inputs.workout != nil else { return }
        inputs.setWorkout(nil)
        changed()
    }

    /// Today's count, remembered. No change is announced: the complication that
    /// shows steps reloads on its own schedule and when the app becomes active.
    public func recordSteps(count: Int, dayKey: String) {
        inputs.recordStepsRead(count: count, dayKey: dayKey)
    }

    public func cachedSteps(todayKey: String) -> (dayKey: String, count: Int)? {
        inputs.cachedSteps(todayKey: todayKey).map { (dayKey: todayKey, count: $0) }
    }

    public var stepsEverRead: Bool { inputs.stepsEverRead }

    public func faceInputs(steps: StepsState) -> FaceInputs {
        FaceInputs.load(ledger: ledger, inputs: inputs, steps: steps)
    }
}
