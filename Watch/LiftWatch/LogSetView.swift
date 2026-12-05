import LiftKit
import SwiftUI
import LiftSync
import WatchKit

/// Digital Crown entry rather than a keyboard — the user is holding a bar.
struct LogSetView: View {
    let exerciseID: UUID

    @EnvironmentObject private var session: WorkoutSessionModel
    @Environment(\.dismiss) private var dismiss

    @State private var weight: Double = 135

    /// One plate step in the unit on screen: 5 lb, or 2.5 kg.
    private var step: Double { session.unit == .kilograms ? 2.5 : 5 }
    @State private var reps: Int = 5
    @State private var rpe: Double = 8
    /// The limb this set is being done on. Seeded from the plan and then the
    /// lifter's, because the log records what happened rather than what was
    /// asked for.
    @State private var side: PlanSide?

    private var exercise: DraftExercise? { session.draft?.exercise(exerciseID) }
    private var prescription: PrescribedSet? { session.prescription(for: exerciseID) }
    /// Whether this exercise involves sides at all. Only then is there a
    /// control to show: a bench press screen is exactly what it was.
    private var showsSide: Bool { session.suggestedSide(for: exerciseID) != nil }

    var body: some View {
        List {
            if let prescription {
                Section("Prescribed") {
                    Text(prescription.summary(unit: session.unit, side: side,
                                              kind: session.suggestedKind(for: exerciseID),
                                              rir: session.showsRIR))
                        .foregroundStyle(DclTheme.muted)
                }
            }

            if let previous = exercise?.sets.last {
                Section("Previous") {
                    Text(previous.display(unit: session.unit, rir: session.showsRIR))
                        .foregroundStyle(DclTheme.muted)
                }
            }

            Section {
                Stepper(value: $weight, in: 0...1500, step: step) {
                    // Formatted rather than `Int(weight)`: a prescription of
                    // 82.5 kg seeds this field exactly, and truncating it to
                    // "82" would show a number nobody prescribed and nobody
                    // is about to lift.
                    LabeledValue(String(localized: "Weight"), "\(Self.weightText(weight)) \(session.unit.abbreviation)")
                }
                .focusable()
                .digitalCrownRotation($weight, from: 0, through: 1500, by: step)

                Stepper(value: $reps, in: 1...50) {
                    LabeledValue(String(localized: "Reps"), "\(reps)")
                }

                // RPE 6...10 is stored either way. With "Show effort as RIR"
                // on the phone it reads RIR 4...0, so turning the Crown up
                // still means a harder set.
                Stepper(value: $rpe, in: 6...10, step: 0.5) {
                    LabeledValue(PlanFormat.effortLabel(rir: session.showsRIR),
                                 PlanFormat.effortText(rpe, rir: session.showsRIR))
                }

                if showsSide { sideControl }
            }

            Section {
                Button("Log Set") {
                    session.logSet(to: exerciseID, weight: weight, reps: reps, rpe: rpe,
                                   side: side)
                    WKInterfaceDevice.current().play(.success)
                    dismiss()
                }
            }

            if let sets = exercise?.sets, !sets.isEmpty {
                Section("Sets") {
                    ForEach(Array(sets.enumerated()), id: \.element.id) { index, set in
                        SetLine(number: index + 1, set: set, unit: session.unit, rir: session.showsRIR)
                    }
                }
            }
        }
        .navigationTitle(exercise?.name ?? String(localized: "Set"))
        .onAppear(perform: seed)
    }

    /// Two buttons rather than a `Picker`, exactly as the phone's set row
    /// does it: a segmented picker cannot express "neither", and a set the
    /// lifter did on both limbs at once has no side at all. Tapping the
    /// highlighted side clears it back to both, so nothing here is a one-way
    /// door.
    private var sideControl: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Side")
                .font(.caption2)
                .foregroundStyle(DclTheme.muted)
            HStack(spacing: 6) {
                ForEach(PlanSide.allCases, id: \.self) { option in
                    Button {
                        side = side == option ? nil : option
                    } label: {
                        Text(option.shortLabel)
                            .font(.system(size: 15, weight: .bold))
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .foregroundStyle(side == option ? DclTheme.onAccent : DclTheme.muted)
                            .background {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(side == option ? DclTheme.accent : Color.clear)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option == .left ? "Left" : "Right")
                }
            }
        }
    }

    /// What the fields start at.
    ///
    /// The prescription wins, field by field, because it is what the lifter
    /// is meant to do — and only field by field, because every one of them is
    /// optional: `[null, 5]` is five reps at a weight you pick, so the reps
    /// come from the plan and the weight from what was actually lifted. A
    /// prescribed weight seeds the field **exactly**, not rounded to the
    /// nearest five as a repeat of the last set is: one turn of the Crown to
    /// correct beats a field that disagrees with the Now screen.
    ///
    /// With no plan this is the flow that has always been here — repeat the
    /// last set of this exercise, or the 135/5/8 defaults for the first one.
    private func seed() {
        // Training out of order: the exercise opened becomes the guided one
        // before anything reads its prescription. A no-op with no plan, and
        // when this already is the guided exercise (from the Now page).
        session.focusGuidedSession(on: exerciseID)
        // 135 lb is the bar and two plates; in kilograms that is 60.
        if session.unit == .kilograms { weight = 60 }
        seedFromPreviousSet()
        // The side the plan asks for next, which is the side the session is
        // counting against — not the side of the set before, which is the
        // other limb by construction.
        side = session.suggestedSide(for: exerciseID)

        guard let prescription else { return }
        let isFirstSetOfTheExercise = exercise?.sets.last == nil
        let last = session.lastPerformed(for: exerciseID)

        if let prescribed = prescription.weightKg {
            weight = session.unit.fromKilograms(prescribed)
        } else if isFirstSetOfTheExercise, let lastWeight = last?.weightKg {
            weight = (session.unit.fromKilograms(lastWeight) / step).rounded() * step
        }

        if let prescribedReps = prescription.reps {
            reps = prescribedReps
        } else if isFirstSetOfTheExercise, let lastReps = last?.reps {
            reps = lastReps
        }

        if let prescribedRPE = prescription.rpe {
            rpe = prescribedRPE
        } else if isFirstSetOfTheExercise, let lastRPE = last?.rpe {
            rpe = lastRPE
        }
    }

    /// Most sets repeat the last one, so start there instead of at a default.
    private func seedFromPreviousSet() {
        guard let previous = exercise?.sets.last else { return }
        weight = (session.unit.fromKilograms(previous.weightKg) / step).rounded() * step
        reps = previous.reps
        if let previousRPE = previous.rpe { rpe = previousRPE }
    }

    /// Whole numbers stay whole; a real half unit keeps its decimal.
    static func weightText(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded()
            ? String(Int(rounded))
            : String(format: "%.1f", rounded)
    }
}

/// "2. 135 x 5 @8", and under it "max 142 bpm" once the set's window has
/// closed and something was measured in it. Muted, and nothing else: the
/// figure is shown, never graded.
struct SetLine: View {
    let number: Int
    let set: DraftSet
    let unit: WeightUnit
    var rir = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(number). \(set.display(unit: unit, rir: rir))")
            if let maxBpm = set.maxBpm {
                Text(HeartRateWords.set(maxBpm: maxBpm))
                    .font(.caption2)
                    .foregroundStyle(DclTheme.muted)
            }
        }
    }
}

struct LabeledValue: View {
    let label: String
    let value: String

    init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(DclTheme.muted)
            Text(value)
                .font(.title3)
        }
    }
}
