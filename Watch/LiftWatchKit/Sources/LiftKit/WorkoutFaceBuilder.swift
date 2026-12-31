import Foundation
import LiftFace
import LiftSync

/// The running session as the face shows it. Pure: the app calls it whenever the
/// session changes and stores what comes back.
public enum WorkoutFaceBuilder {
    /// nil when no lifting session is running (no draft, or one already finished).
    public static func snapshot(draft: WorkoutDraft?, guided: GuidedSession?, rest: RestTimer,
                                unit: WeightUnit, rir: Bool, now: Date) -> WorkoutFaceSnapshot? {
        guard let draft, !draft.isFinished else { return nil }

        let title: String
        let prescription: String?
        if let guided {
            if let exercise = guided.currentExercise {
                // The numbers positionText prints, so a superset or an each-side
                // exercise reads on the face as it does in the app.
                var text = FaceWords.plannedTitle(exercise.name, guided.currentSetNumber, guided.currentSetCount)
                let marks = [guided.currentSide?.shortLabel, guided.currentKind?.label].compactMap { $0 }
                if !marks.isEmpty { text += " · " + marks.joined(separator: " ") }
                title = text
                prescription = guided.currentPrescription?.headline(unit: unit, side: guided.currentSide)
            } else {
                title = String(localized: "Plan done")
                prescription = nil
            }
        } else {
            title = FaceWords.freestyleTitle(draft.completedSetCount + 1)
            // The set logged most recently, not the last exercise in the list. A tie
            // falls back to list order, later first: Wear's rule, so both watches
            // name the same set.
            let last = draft.exercises.flatMap(\.sets).enumerated()
                .filter { $0.element.completedAt != nil }
                .max { a, b in
                    let (x, y) = (a.element.completedAt ?? .distantPast, b.element.completedAt ?? .distantPast)
                    return x == y ? a.offset < b.offset : x < y
                }?.element
            prescription = last?.display(unit: unit, rir: rir)
        }

        var restEndsAt: Date?
        if let startedAt = rest.startedAt {
            let end = startedAt.addingTimeInterval(rest.interval)
            if end > now { restEndsAt = end }
        }
        return WorkoutFaceSnapshot(title: title, prescription: prescription, restEndsAt: restEndsAt, updatedAt: now)
    }
}
