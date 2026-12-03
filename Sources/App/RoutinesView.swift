import SwiftUI
import SwiftData
import LiftCore

/// List, create, and start routines. Grouped by folder the way Android's
/// Routines screen is; "" is the default/ungrouped folder.
struct RoutinesView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Routine.createdAt, order: .reverse) private var routines: [Routine]
    @Query(RoutineRotation.recentDays) private var recentDays: [WorkoutDay]
    @State private var isCreatingRoutine = false
    /// The routine whose exercises are open (`RoutineDetailView`).
    @State private var opened: Routine?
    /// The routine Duplicate is asking a name for, and the copy to open once
    /// that sheet has gone.
    @State private var duplicating: Routine?
    @State private var openAfterDuplicate: Routine?
    @AppStorage(RoutineSetTypes.storageKey) private var setTypesData = Data()
    /// Read so that a change of interface style invalidates this body, which
    /// is what re-applies the navigation bar's colours. See the note on
    /// `.toolbarColorScheme` below.
    @Environment(\.colorScheme) private var colorScheme

    /// Starter routines off a bundled file, for someone who hasn't written any.
    private let starters = StarterSplits.bundled()

    private var unclaimedStarters: [StarterSplit] {
        starters.filter { !StarterSplits.isAlreadySaved($0, in: routines) }
    }

    private var groupedByFolder: [(folder: String, routines: [Routine])] {
        Dictionary(grouping: routines, by: \.folder)
            .sorted { $0.key < $1.key }
            .map { folder, routines in
                // A named folder is a rotation, so it reads in rotation order
                // (`RoutineRotation.ordered`); the default folder stays newest
                // first.
                guard !folder.isEmpty else { return (folder: "Routines", routines: routines) }
                let order = RoutineRotation.ordered(routines.map(RoutineRotation.member)).map(\.id)
                return (folder: folder,
                        routines: routines.sorted { order.firstIndex(of: $0.id)! < order.firstIndex(of: $1.id)! })
            }
    }

    /// Each folder's next routine, by id.
    private var upNext: Set<UUID> {
        let days = recentDays.map(RoutineRotation.day)
        return Set(RoutineRotation.folders(routines).compactMap {
            RoutineRotation.upNext(folder: $0.folder, members: $0.members, days: days)?.routineID
        })
    }

    private func firstRotation(_ upNext: Set<UUID>) -> String? {
        groupedByFolder.first { group in
            group.routines.contains { upNext.contains($0.id) }
        }?.folder
    }

    var body: some View {
        let upNext = upNext
        let firstRotation = firstRotation(upNext)
        let setTypes = RoutineSetTypes.decode(setTypesData)
        NavigationStack {
            List {
                ForEach(groupedByFolder, id: \.folder) { group in
                    Section {
                        ForEach(group.routines) { routine in
                            RoutineRow(routine: routine, isUpNext: upNext.contains(routine.id),
                                       groups: ExerciseGrouping.summary(
                                           setTypes.storedGroups(routine.orderedExercises)),
                                       onDuplicate: { duplicating = routine }) {
                                opened = routine
                            }
                        }
                    } header: {
                        Text(group.folder)
                    } footer: {
                        // Said once, under the first folder it applies to.
                        if group.folder == firstRotation {
                            Text("A folder is a rotation: Up next is the routine after the last one you started from it.")
                        }
                    }
                }

                if !unclaimedStarters.isEmpty {
                    Section {
                        ForEach(unclaimedStarters) { split in
                            StarterSplitRow(split: split) {
                                StarterSplits.insert(split, into: context)
                            }
                        }
                    } header: {
                        Text("Ready-made")
                    } footer: {
                        Text(routines.isEmpty
                             ? "Splits to start from, until you have written your own."
                             : "Splits you have not added yet.")
                    }
                }
            }
            // The app's own background rather than the system's black, and an
            // inline title: a large title here sat hard against the screen edge
            // under the app's top tabs, which no other tab does.
            .scrollContentBackground(.hidden)
            // A readable column on a wide screen, rather than rows whose
            // Start button sits a whole iPad away from their name.
            .readableListMargins()
            .background(Theme.background)
            .navigationTitle("Routines")
            .navigationBarTitleDisplayMode(.inline)
            // The bar is told the style rather than left to work it out, and
            // that was measured: switch the phone from dark to light with this
            // screen showing and the title stayed white on parchment and the
            // "+" stayed a dark-mode glass circle, while everything else on the
            // screen turned light. `Theme`'s colours are dynamic `UIColor`s, so
            // the list re-draws with no SwiftUI invalidation at all -- and a
            // body that never re-runs never re-applies the bar, which holds the
            // colours it resolved when it was built. Reading `colorScheme`
            // above is what makes the change invalidate this body; naming it
            // here is what the bar then picks up. Every other navigation bar in
            // the app is on a sheet, which is built fresh each time it is
            // presented and (measured, with Settings open across the change)
            // re-resolves on its own; Train hides its bar outright. This is the
            // only tab root that shows one, which is why it is the only screen
            // that needed this.
            .toolbarColorScheme(colorScheme, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("New", systemImage: "plus") { isCreatingRoutine = true }
                }
            }
            // A button in the row opens it rather than a `NavigationLink`
            // row: a link would make the whole row one tap target, over the
            // row's own Start, Send and Delete.
            .navigationDestination(item: $opened) { routine in
                RoutineDetailView(routine: routine)
            }
            .sheet(isPresented: $isCreatingRoutine) {
                NewRoutineView()
                    .liftAppearance()
            }
            .sheet(item: $duplicating, onDismiss: {
                if let copy = openAfterDuplicate {
                    openAfterDuplicate = nil
                    opened = copy
                }
            }) { routine in
                DuplicateRoutineSheet(routine: routine,
                                      suggestedName: RoutineDuplication.suggestedName(for: routine,
                                                                                      among: routines)) { name in
                    openAfterDuplicate = RoutineDuplication.duplicate(routine, name: name, in: context,
                                                                      defaults: .standard)
                }
                .liftAppearance()
            }
            .overlay {
                // Only when there is genuinely nothing to look at. With
                // starters on screen the list is not empty, and an overlay
                // saying otherwise would cover them.
                if routines.isEmpty && unclaimedStarters.isEmpty {
                    ContentUnavailableView(
                        "No Routines Yet",
                        systemImage: "list.bullet.rectangle",
                        description: Text("Save a workout as a routine, or accept one from your coach.")
                    )
                }
            }
        }
    }
}

private struct RoutineRow: View {
    @Environment(\.modelContext) private var context
    let routine: Routine
    var isUpNext = false
    /// "Superset A · Circuit B", or empty when nothing is grouped.
    var groups = ""
    /// Opens the Duplicate sheet for this routine.
    var onDuplicate: () -> Void = {}
    let onOpen: () -> Void
    @State private var didSendToWatch = false
    @State private var confirmingDelete = false
    @State private var summary = RoutineRemoval.Summary()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                // The name opens the routine's exercises, sets and set types.
                Button(action: onOpen) {
                    HStack(spacing: 4) {
                        Text(routine.name).font(.headline)
                            .foregroundStyle(Theme.textPrimary)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.borderless)
                .accessibilityHint("Shows its exercises and sets, and their supersets and drop sets")
                if isUpNext {
                    Text("Up next")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accentText)
                }
            }
            Text("\(routine.orderedExercises.count) exercise\(routine.orderedExercises.count == 1 ? "" : "s")")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !groups.isEmpty {
                Text(groups)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 16) {

                Button("Start Today") {
                    routine.startSession(on: .now, in: context)
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderless)

                // Pins this routine as today's plan and pushes it. The push
                // is queued by the OS when the watch is out of range, so
                // this works with the watch on a charger in another room —
                // which is why the label does not promise it arrived.
                Button(didSendToWatch ? "Sent to Watch" : "Send to Watch") {
                    WatchPlanPin.save(routineID: routine.id)
                    WatchSyncReceiver.shared?.pushTodaysPlan()
                    didSendToWatch = true
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderless)
                .disabled(didSendToWatch)

                // Asks for the name first: LIFT cannot rename a routine later.
                Button(RoutineDuplication.duplicate, action: onDuplicate)
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(RoutineDuplication.duplicate) \(routine.name)")

                // A button in the row, not `.onDelete`, and that was
                // measured: the shell is a paged `TabView` (`RootView`),
                // which takes every horizontal drag for itself — a swipe on
                // Home turns to Food, and on Routines, the last page, it does
                // nothing at all. The `.onDelete` that used to be here could
                // therefore never be opened on any screen, which is why a
                // routine could not be deleted. Asking first is what makes a
                // plain button safe here, and it says what goes with it.
                Button("Delete", role: .destructive) {
                    summary = RoutineRemoval.summary(for: routine, in: context)
                    confirmingDelete = true
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderless)
                .tint(Theme.accentText)
            }
        }
        .alert("Delete \u{201C}\(routine.name)\u{201D}?", isPresented: $confirmingDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                RoutineRemoval.remove(routine, in: context)
            }
        } message: {
            Text(RoutineRemoval.warning(summary))
        }
    }
}

/// "Duplicate routine": the copy's name, starting at "Push A copy", and the
/// folder sentence when the original is in a named folder. Duplicate is off
/// for a blank name. The copy opens in the routine's detail, where its
/// supersets and drop sets can change; its sets are what they were.
private struct DuplicateRoutineSheet: View {
    let routine: Routine
    let onDuplicate: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String

    init(routine: Routine, suggestedName: String, onDuplicate: @escaping (String) -> Void) {
        self.routine = routine
        self.onDuplicate = onDuplicate
        _name = State(initialValue: suggestedName)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .accessibilityLabel("Name")
                } header: {
                    Text("Name")
                } footer: {
                    if let sentence = RoutineDuplication.folderSentence(routine.folder) {
                        Text(sentence)
                    }
                }
            }
            .readableListMargins()
            .navigationTitle(RoutineDuplication.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(RoutineDuplication.duplicate) {
                        onDuplicate(name)
                        dismiss()
                    }
                    .disabled(!RoutineDuplication.canDuplicate(name: name))
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Minimal manual creation: name + one exercise with a target weight/reps.
/// Full multi-exercise editing is a natural follow-up, not required for this
/// plan's goal (receiving coach-sent routines works without it).
private struct NewRoutineView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var exerciseName = ""
    @State private var targetWeight = ""
    @State private var targetReps = ""

    /// The kg/lb setting, so the target is typed in the unit the lifter uses.
    /// Stored in kilograms either way.
    @AppStorage("weightUnit") private var unitRaw = WeightUnit.pounds.rawValue
    private var unit: WeightUnit { WeightUnit(rawValue: unitRaw) ?? .pounds }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Routine name", text: $name)
                Section("First exercise") {
                    TextField("Exercise name", text: $exerciseName)
                    TextField("Target weight (\(unit.abbreviation))", text: $targetWeight)
                        .keyboardType(.decimalPad)
                    TextField("Target reps", text: $targetReps)
                        .keyboardType(.numberPad)
                }
            }
            .readableListMargins()
            .keyboardDoneButton()
            .navigationTitle("New Routine")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        let routine = Routine(name: name)
        if !exerciseName.isEmpty {
            let exercise = RoutineExercise(name: exerciseName, orderIndex: 0)
            let weight = Double(targetWeight)
            let reps = Int(targetReps)
            if weight != nil || reps != nil {
                exercise.prescribedSets = [RoutinePrescribedSet(
                    orderIndex: 0,
                    targetWeightKg: weight.map { unit.toKilograms($0) },
                    targetReps: reps
                )]
            }
            routine.exercises = [exercise]
        }
        context.insert(routine)
        try? context.save()
        dismiss()
    }
}

/// A ready-made split, before it is yours.
///
/// Deliberately not a `RoutineRow`: there is no Start and no swipe-to-delete,
/// because neither means anything yet. Adding copies it into the store, where
/// the real row takes over — so there is exactly one place that starts a
/// workout and one that deletes one.
private struct StarterSplitRow: View {
    let split: StarterSplit
    let onAdd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(split.name).font(.headline)
            Text("\(split.exercises.count) exercises · \(split.setCount) sets")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(split.preview)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Button("Add to my routines", action: onAdd)
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderless)
        }
    }
}
