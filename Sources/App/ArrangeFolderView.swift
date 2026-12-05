import SwiftUI
import SwiftData
import LiftCore

/// "Arrange" on a folder header in Routines (LIFT superproject spec
/// `2026-12-02-train-from-alpha-progression-design.md`, item 28): the
/// folder's routines as sections of exercises.
///
/// - **Drag** an exercise onto another to put it there, in its own routine or
///   another; onto a routine's "Move here" row to put it last. The same moves
///   are a menu per exercise -- `Move up`, `Move down`, `Move to Pull` -- for
///   keyboard and VoiceOver users.
/// - A moved exercise leaves its superset; both routines are regrouped, and
///   its sides and set kinds go with it (`RoutineEditing.move`).
/// - `Copy a routine in` lists every routine in other folders; tapping one
///   copies it here, sides and set types included.
/// - A routine a coach booked is shown, marked `From your coach`, and cannot
///   be dragged into or out of; it can be copied.
/// - `Done` saves; there is no separate save.
struct ArrangeFolderView: View {
    /// The folder as stored ("" is the default folder).
    let folder: String
    /// How the header names it ("Routines" for "").
    let title: String

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Routine.createdAt, order: .reverse) private var all: [Routine]
    @Query private var sessions: [ScheduledSession]
    @AppStorage(RoutineSetTypes.storageKey) private var setTypesData = Data()
    @AppStorage(PlanSides.storageKey) private var planSidesData = Data()
    @State private var copied: String?

    private var routines: [Routine] {
        let members = all.filter { $0.folder == folder }
        guard !folder.isEmpty else { return members }
        let order = RoutineRotation.ordered(members.map(RoutineRotation.member)).map(\.id)
        return members.sorted { (order.firstIndex(of: $0.id) ?? 0) < (order.firstIndex(of: $1.id) ?? 0) }
    }

    var body: some View {
        let routines = routines
        let booked = Set(sessions.map(\.routineID))
        let others = all.filter { $0.folder != folder }
        NavigationStack {
            List {
                ForEach(routines) { routine in
                    let locked = booked.contains(routine.id)
                    Section {
                        let exercises = routine.orderedExercises
                        ForEach(Array(exercises.enumerated()), id: \.element.id) { index, exercise in
                            row(exercise, at: index, of: exercises, in: routine, routines: routines,
                                booked: booked, locked: locked)
                        }
                        if !locked {
                            Text(exercises.isEmpty ? String(localized: "Drag an exercise here") : String(localized: "Move here"))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                                .dropDestination(for: String.self) { ids, _ in
                                    drop(ids, into: routine, at: exercises.count, booked: booked)
                                }
                                .accessibilityHidden(true)
                        }
                    } header: {
                        HStack {
                            Text(routine.name)
                            if locked {
                                Text("From your coach")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.accentText)
                                    .textCase(nil)
                            }
                        }
                    }
                }

                if !others.isEmpty {
                    Section {
                        ForEach(others) { routine in
                            Button {
                                copyIn(routine)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(routine.name).foregroundStyle(Theme.textPrimary)
                                    Text(routine.folder.isEmpty ? "Routines" : routine.folder)
                                        .font(.caption)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                            .accessibilityLabel("Copy \(routine.name) from \(routine.folder.isEmpty ? "Routines" : routine.folder)")
                        }
                    } header: {
                        Text("Copy a routine in")
                    } footer: {
                        if let copied {
                            Text("Copied in as \(copied).")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .readableListMargins()
            .background(Theme.background)
            .navigationTitle("Arrange \(title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        try? context.save()
                        dismiss()
                    }
                }
            }
            .overlay {
                if routines.isEmpty {
                    ContentUnavailableView("No Routines", systemImage: "list.bullet",
                                           description: Text("Copy a routine in to start this folder."))
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ exercise: RoutineExercise, at index: Int, of exercises: [RoutineExercise],
                     in routine: Routine, routines: [Routine], booked: Set<UUID>, locked: Bool) -> some View {
        let label = HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise.name).foregroundStyle(Theme.textPrimary)
                Text("\(exercise.orderedSets.count) sets")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 8)
            if !locked {
                Menu {
                    if index > 0 {
                        Button("Move up") { move(exercise, to: routine, at: index - 1) }
                    }
                    if index + 1 < exercises.count {
                        Button("Move down") { move(exercise, to: routine, at: index + 1) }
                    }
                    ForEach(routines.filter { $0.id != routine.id && !booked.contains($0.id) }) { other in
                        Button("Move to \(other.name)") {
                            move(exercise, to: other, at: other.orderedExercises.count)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Move \(exercise.name)")
            }
        }
        if locked {
            label
        } else {
            label
                .draggable(exercise.id.uuidString)
                .dropDestination(for: String.self) { ids, _ in
                    drop(ids, into: routine, at: index, booked: booked)
                }
        }
    }

    private func drop(_ ids: [String], into routine: Routine, at index: Int, booked: Set<UUID>) -> Bool {
        guard !booked.contains(routine.id), let id = ids.first.flatMap(UUID.init(uuidString:)),
              let exercise = all.lazy.flatMap(\.orderedExercises).first(where: { $0.id == id }),
              let source = exercise.routine, !booked.contains(source.id) else { return false }
        // Dropped onto a later row of its own routine: that row moves up one
        // once the dragged exercise has left.
        let current = source.orderedExercises.firstIndex { $0.id == id } ?? 0
        let at = source.id == routine.id && current < index ? index - 1 : index
        move(exercise, to: routine, at: at)
        return true
    }

    private func move(_ exercise: RoutineExercise, to routine: Routine, at index: Int) {
        var setTypes = RoutineSetTypes.decode(setTypesData)
        RoutineEditing.move(exercise, to: routine, at: index, setTypes: &setTypes)
        if let data = setTypes.encoded() { setTypesData = data }
    }

    private func copyIn(_ routine: Routine) {
        var setTypes = RoutineSetTypes.decode(setTypesData)
        var sides = (try? JSONDecoder().decode(PlanSides.self, from: planSidesData)) ?? PlanSides()
        let copy = RoutineEditing.copy(routine, into: folder, routines: all, setTypes: &setTypes,
                                       sides: &sides, in: context)
        if let data = setTypes.encoded() { setTypesData = data }
        if let data = try? JSONEncoder().encode(sides) { planSidesData = data }
        copied = copy.name
    }
}
