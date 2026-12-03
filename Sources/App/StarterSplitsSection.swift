import SwiftUI
import SwiftData
import LiftCore

/// Routines' "Ready-made" sections (LIFT superproject spec
/// `2026-12-02-train-from-alpha-progression-design.md`, item 29): `Days a
/// week`, `With your equipment at Home · Change`, the strength splits that
/// fit with every routine and exercise shown before anything is saved and
/// `Add these 3 routines`, then `Mobility and runs` one at a time as before.
struct StarterSplitsSection: View {
    @Environment(\.modelContext) private var context
    let starters: [StarterSplit]
    let routines: [Routine]

    @AppStorage(StarterSplits.daysKey) private var storedDays = StarterSplits.defaultDays
    @AppStorage(Gyms.storageKey) private var gymsData = Data()
    /// "Show all splits." for this visit only; a new day count clears it.
    @State private var showsAll = false

    private static let strength = StarterSplits.bundledData().map(StarterSplitPicker.splits(from:)) ?? []

    var body: some View {
        let days = StarterSplits.days(storedDays)
        let gym = Gyms.decode(gymsData).currentGym
        let strength = Self.strength
        let fits = StarterSplitPicker.fitting(strength, days: days, notOwned: gym.notOwnedSet)
        let shown = fits.isEmpty && showsAll ? strength : fits
        let others = StarterSplits.otherFolders(starters, strength: strength)
        let unclaimedOthers = starters.filter {
            others.contains($0.folder) && !StarterSplits.isAlreadySaved($0, in: routines)
        }

        if !strength.isEmpty {
            Section {
                Picker("Days a week", selection: Binding(
                    get: { days },
                    set: { storedDays = $0; showsAll = false })) {
                    ForEach(StarterSplits.dayChoices, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Days a week")
                NavigationLink {
                    GymsView()
                } label: {
                    (Text("With your equipment at \(gym.name) \u{00B7} ")
                        .foregroundColor(Theme.textSecondary)
                     + Text("Change").foregroundColor(Theme.accentText))
                        .font(.subheadline)
                }
                .accessibilityLabel("With your equipment at \(gym.name)")
                .accessibilityHint("Change opens Gyms")
                if fits.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(StarterSplits.nothingFits)
                        if !showsAll {
                            Button(StarterSplits.showAll) { showsAll = true }
                                .buttonStyle(.borderless)
                                .foregroundStyle(Theme.accentText)
                        }
                    }
                }
            } header: {
                Text("Ready-made")
            }

            ForEach(shown, id: \.folder) { split in
                Section(split.folder) {
                    let members = starters.filter { $0.folder == split.folder }
                    ForEach(members) { starter in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(starter.name).font(.headline)
                            ForEach(Array(starter.exercises.enumerated()), id: \.offset) { _, exercise in
                                Text("\(exercise.name) \u{00B7} \(StarterSplits.targets(exercise))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    let missing = members.filter { !StarterSplits.isAlreadySaved($0, in: routines) }
                    if missing.isEmpty {
                        Text("Added to your routines.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        // It skips any already saved.
                        Button(StarterSplits.addText(missing.count)) {
                            for starter in missing { StarterSplits.insert(starter, into: context) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .accessibilityLabel("\(StarterSplits.addText(missing.count)) from \(split.folder)")
                    }
                }
            }
        }

        if !unclaimedOthers.isEmpty {
            Section {
                ForEach(unclaimedOthers) { split in
                    StarterSplitRow(split: split) {
                        StarterSplits.insert(split, into: context)
                    }
                }
            } header: {
                Text(strength.isEmpty ? "Ready-made" : StarterSplits.othersHeading)
            }
        }
    }
}

/// A ready-made routine, before it is yours.
///
/// Deliberately not a `RoutineRow`: there is no Start and no delete, because
/// neither means anything yet. Adding copies it into the store, where the real
/// row takes over -- so there is exactly one place that starts a workout and
/// one that deletes one.
struct StarterSplitRow: View {
    let split: StarterSplit
    let onAdd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(split.name).font(.headline)
            Text("\(split.folder) \u{00B7} \(split.exercises.count) exercises \u{00B7} \(split.setCount) sets")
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
