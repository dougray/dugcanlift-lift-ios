import SwiftUI
import SwiftData
import LiftCore
import LiftReference

/// Search over the bundled exercises.db. Everything here is local — no network,
/// so results are effectively instant and work offline by construction.
struct ExercisePickerView: View {
    @Environment(\.dismiss) private var dismiss

    let onSelect: (ExerciseRecord) -> Void

    /// Everything the user has ever logged, newest session first. This is the
    /// signal that static ranking cannot provide: no amount of ORDER BY tuning
    /// on the reference data can tell whether "bench" means bench press or
    /// bench dips, but their own history can.
    @Query(sort: \WorkoutDay.date, order: .reverse)
    private var days: [WorkoutDay]

    @State private var query = ""
    @State private var results: [ExerciseRecord] = []
    @State private var loadFailed = false
    /// The current gym's equipment (`Gyms`), read once when the picker opens.
    @State private var notOwned = Gyms.load().currentGym.notOwnedSet
    /// "Show all" for this search, without changing Settings.
    @State private var showsEverything = false
    @State private var leftOut = 0

    /// `Sort` (`ExerciseSort`), kept on this device.
    @AppStorage(ExerciseSort.storageKey) private var sortRaw = ExerciseSort.recent.rawValue

    private var sort: ExerciseSort { ExerciseSort.stored(sortRaw) }

    /// Every lift logged, by `name|equipment`.
    private var history: [String: ExerciseSort.Logged] { ExerciseSort.history(days) }

    var body: some View {
        let history = self.history
        NavigationStack {
            Group {
                if loadFailed {
                    ContentUnavailableView(
                        String(localized: "Exercise data unavailable"),
                        systemImage: "exclamationmark.triangle",
                        description: Text("exercises.db is missing from the app bundle.")
                    )
                } else if results.isEmpty && leftOut > 0 {
                    ContentUnavailableView {
                        Label("Nothing with your equipment", systemImage: "dumbbell")
                    } description: {
                        Text(leftOutText)
                    } actions: {
                        Button("Show all") { showsEverything = true }
                    }
                } else if results.isEmpty && !query.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    List {
                        if !notOwned.isEmpty {
                            equipmentRow
                        }
                        ForEach(results) { record in
                            Button {
                                onSelect(record)
                                dismiss()
                            } label: {
                                row(record, logged: history[ExerciseKey.make(name: record.name,
                                                                             equipment: record.equipment)] != nil)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listStyle(.plain)
                    .readableListMargins()
                }
            }
            .navigationTitle("Add Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search 873 exercises")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("Sort", selection: $sortRaw) {
                            ForEach(ExerciseSort.allCases) { Text($0.label).tag($0.rawValue) }
                        }
                    } label: {
                        Label("Sort", systemImage: "arrow.up.arrow.down")
                    }
                    .accessibilityLabel("Sort")
                    .accessibilityValue(sort.label)
                }
            }
            // Re-runs whenever query changes; the sleep debounces keystrokes,
            // and SwiftUI cancels the previous task automatically.
            .task(id: SearchKey(query: query, showsEverything: showsEverything, sort: sort)) {
                await search()
            }
        }
    }

    private func row(_ record: ExerciseRecord, logged: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(record.name)
                    .font(.body)
                if logged {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.caption2)
                        .foregroundStyle(.tint)
                        .accessibilityLabel("Recently logged")
                }
            }
            HStack(spacing: 6) {
                if let muscle = record.primaryMuscle {
                    Text(muscle.capitalized)
                }
                if let equipment = record.equipment, !equipment.isEmpty {
                    Text("·")
                    Text(equipment.capitalized)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private struct SearchKey: Equatable {
        let query: String
        let showsEverything: Bool
        let sort: ExerciseSort
    }

    private var filtering: Bool { !notOwned.isEmpty && !showsEverything }

    private var leftOutText: String {
        leftOut == 1 ? String(localized: "1 exercise needs equipment you don't have.")
            : String(localized: "\(leftOut) exercises need equipment you don't have.")
    }

    /// Says the list is narrowed, and by how much, with the way out.
    private var equipmentRow: some View {
        HStack {
            Text(filtering
                 ? (leftOut > 0 ? String(localized: "Your equipment · \(leftOut) left out")
 : String(localized: "Your equipment"))
                 : String(localized: "All equipment"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button(filtering ? "Show all" : "Only mine") { showsEverything.toggle() }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.accentText)
        }
    }

    private func search() async {
        if !query.isEmpty {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
        }

        do {
            // Sorting and filtering both happen before the cap, so it reads
            // the whole library (873 rows, local): a lift you do is never cut
            // off below ones you never have, and the first 30 matches for
            // "row" are not all cable rows thrown away by the equipment.
            let limit = query.isEmpty ? 200 : 30
            let depth = 1000
            let found = query.isEmpty
                ? try await ReferenceDatabase.shared.allExercises(limit: depth)
                : try await ReferenceDatabase.shared.searchExercises(query, limit: depth)
            guard !Task.isCancelled else { return }
            let narrowed = MyEquipment.filter(found, notOwned: filtering ? notOwned : [],
                                              equipment: \.equipment)
            results = Array(sort.sorted(narrowed.shown, history: history,
                                         name: \.name, equipment: \.equipment).prefix(limit))
            leftOut = narrowed.leftOut
            loadFailed = false
        } catch {
            results = []
            loadFailed = true
        }
    }
}
