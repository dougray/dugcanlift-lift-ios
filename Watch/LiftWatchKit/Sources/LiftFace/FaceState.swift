import Foundation
import LiftSync

/// Everything the face reads, gathered once so every surface draws from the same values.
public struct FaceInputs: Equatable, Sendable {
    public var ledger: [DayLedger.Entry]
    public var phone: DayTotals?
    public var goals: DayGoals?
    public var steps: StepsState
    /// True once a steps read has ever worked on this watch. After that a new day
    /// opens at a real zero; before it, a zero would be a guess.
    public var stepsEverRead: Bool
    public var workout: WorkoutFaceSnapshot?

    public init(ledger: [DayLedger.Entry], phone: DayTotals?, goals: DayGoals?, steps: StepsState,
                stepsEverRead: Bool, workout: WorkoutFaceSnapshot?) {
        self.ledger = ledger
        self.phone = phone
        self.goals = goals
        self.steps = steps
        self.stepsEverRead = stepsEverRead
        self.workout = workout
    }

    public static func load(ledger: DayLedgerStore, inputs: FaceInputStore, steps: StepsState) -> FaceInputs {
        FaceInputs(ledger: ledger.ledger.entries, phone: inputs.totals, goals: inputs.goals, steps: steps,
                   stepsEverRead: inputs.stepsEverRead, workout: inputs.workout)
    }
}

/// The face at one moment: the day, and the workout over it while one is live.
public struct FaceState: Equatable, Sendable {
    public enum Mode: Equatable, Sendable { case day, workout }

    public var mode: Mode
    public var day: DayFace
    public var workout: WorkoutFaceSnapshot?

    /// Where a tap on the face goes: the food log on a day, the workout during one.
    public var link: WatchLink { mode == .workout ? .workout : .log }

    public static func make(now: Date, calendar: Calendar = .current, locale: Locale = .current,
                            inputs: FaceInputs) -> FaceState {
        let day = DayFaceBuilder.build(now: now, calendar: calendar, locale: locale, ledger: inputs.ledger,
                                       phone: inputs.phone, goals: inputs.goals, steps: inputs.steps)
        if let workout = inputs.workout, workout.isLive(at: now) {
            return FaceState(mode: .workout, day: day, workout: workout)
        }
        return FaceState(mode: .day, day: day, workout: nil)
    }
}
