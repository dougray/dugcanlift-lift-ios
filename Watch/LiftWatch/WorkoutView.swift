import LiftKit
import SwiftUI

struct WorkoutView: View {
    @EnvironmentObject private var session: WorkoutSessionModel
    @Binding var path: [FaceDestination]
    /// nil is the default page. Owned by `RootView` so a `liftwatch://workout`
    /// link can reset it from outside.
    @Binding var chosen: Page?

    enum Page: Hashable { case face, now, exercises, rest, summary }

    /// Where the pager opens: the LIFT Face is page 0 above it, and the page the
    /// lifter lands on is what it always was.
    private var defaultPage: Page { session.guided != nil ? .now : .exercises }

    var body: some View {
        TabView(selection: Binding(get: { chosen ?? defaultPage }, set: { chosen = $0 })) {
            LiftFaceView(path: $path, openWorkout: { chosen = defaultPage })
                .tag(Page.face)
            // Only a planned session gets a Now page. With no plan this is
            // the same three pages it has always been.
            if session.guided != nil {
                NowView().tag(Page.now)
            }
            ExerciseListView().tag(Page.exercises)
            RestTimerView().tag(Page.rest)
            SummaryView().tag(Page.summary)
        }
        .tabViewStyle(.verticalPage)
    }
}

struct ExerciseListView: View {
    @EnvironmentObject private var session: WorkoutSessionModel

    var body: some View {
        List {
            if let draft = session.draft {
                ForEach(draft.exercises) { exercise in
                    NavigationLink {
                        // Opening an exercise out of order moves the guided
                        // session with it: LogSetView does that as it
                        // appears (see its `seed()`), not a tap gesture on
                        // this row, so a VoiceOver activation moves it too.
                        LogSetView(exerciseID: exercise.id)
                    } label: {
                        ExerciseRow(exercise: exercise, unit: session.unit,
                                    groupLabel: session.groupLabel(for: exercise.id)?.text,
                                    rir: session.showsRIR)
                    }
                }
            }
            NavigationLink("Add Exercise") { ExercisePickerView() }
        }
        .navigationTitle(session.draft?.name ?? String(localized: "Workout"))

    }
}

struct ExerciseRow: View {
    let exercise: DraftExercise
    let unit: WeightUnit
    /// "Superset A · A1" when the plan grouped this exercise, so the list
    /// shows the rounds the Now page trains.
    var groupLabel: String? = nil
    /// Effort as RIR, following the phone (`WorkoutSessionModel.showsRIR`).
    var rir = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let groupLabel {
                Text(groupLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(DclTheme.accent2Text)
                    .lineLimit(1)
            }
            Text(exercise.displayName)
                .font(.headline)
                .lineLimit(1)
            if let last = exercise.sets.last {
                Text(last.display(unit: unit, rir: rir))
                    .font(.caption2)
                    .foregroundStyle(DclTheme.muted)
            } else {
                Text("No sets yet")
                    .font(.caption2)
                    .foregroundStyle(DclTheme.muted)
            }
        }
    }
}

/// A short, static list is the right shape for the watch: the full reference
/// database lives on the phone, and scrolling thousands of rows on a wrist is
/// not a feature.
struct ExercisePickerView: View {
    @EnvironmentObject private var session: WorkoutSessionModel
    @Environment(\.dismiss) private var dismiss

    private static let common: [(refID: String, name: String, equipment: String)] = [
        ("bench-barbell", "Bench Press", "barbell"),
        ("squat-barbell", "Squat", "barbell"),
        ("deadlift-barbell", "Deadlift", "barbell"),
        ("ohp-barbell", "Overhead Press", "barbell"),
        ("row-barbell", "Bent Over Row", "barbell"),
        ("pullup-bodyweight", "Pull Up", "bodyweight")
    ]

    var body: some View {
        List(Self.common, id: \.refID) { item in
            Button(item.name) {
                session.addExercise(refID: item.refID, name: item.name, equipment: item.equipment)
                dismiss()
            }
        }
        .navigationTitle("Exercise")
    }
}
