import SwiftUI
import LiftCore

/// Settings → Training → Gyms: every gym, `Add a gym`, and each gym's
/// `Equipment`, `Plates and bars` and `Dumbbells` (`Gyms`; LIFT superproject
/// spec `2026-12-02-train-from-alpha-progression-design.md`, item 23).
struct GymsView: View {
    @AppStorage(Gyms.storageKey) private var gymsData = Data()
    @State private var naming = false
    @State private var newName = ""

    private var state: GymState { Gyms.decode(gymsData) }

    var body: some View {
        let state = state
        List {
            Section {
                ForEach(state.gyms) { gym in
                    NavigationLink {
                        GymView(gymID: gym.id)
                    } label: {
                        LabeledContent(gym.name,
                                       value: state.gyms.count > 1 && gym.id == state.current ? String(localized: "Current") : "")
                    }
                }
                Button("Add a gym") {
                    newName = ""
                    naming = true
                }
            } footer: {
                Text("Train shows which gym you are in once you have two. Plates, equipment and dumbbells follow it. Your training log doesn't record a gym.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Gyms")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Name this gym", isPresented: $naming) {
            TextField("Home", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Add") {
                var updated = Gyms.decode(gymsData)
                updated.add(named: newName)
                if let data = Gyms.encoded(updated) { gymsData = data }
            }
        }
    }
}

/// One gym: its name, and what it has.
private struct GymView: View {
    let gymID: String
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Gyms.storageKey) private var gymsData = Data()
    @State private var name = ""
    @State private var confirmingDelete = false

    private var state: GymState { Gyms.decode(gymsData) }

    var body: some View {
        let state = state
        let gym = state.gym(gymID)
        List {
            Section("Name") {
                TextField(Gyms.firstName, text: $name)
                    .onSubmit(rename)
                    .submitLabel(.done)
            }
            Section {
                NavigationLink("Equipment") { MyEquipmentView(gymID: gymID) }
                NavigationLink("Plates and bars") { PlateSettingsView(gymID: gymID) }
                NavigationLink("Dumbbells") { DumbbellsView(gymID: gymID) }
            }
            if state.gyms.count > 1 {
                Section {
                    Button("Delete gym", role: .destructive) { confirmingDelete = true }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle(gym?.name ?? Gyms.firstName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { name = gym?.name ?? "" }
        .onDisappear(perform: rename)
        .confirmationDialog(Gyms.deleteQuestion(gym?.name ?? ""), isPresented: $confirmingDelete,
                            titleVisibility: .visible) {
            Button("Delete gym", role: .destructive) {
                var updated = Gyms.decode(gymsData)
                updated.remove(gymID)
                if let data = Gyms.encoded(updated) { gymsData = data }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func rename() {
        var updated = Gyms.decode(gymsData)
        guard updated.gym(gymID) != nil else { return }
        updated.rename(gymID, to: name)
        if let data = Gyms.encoded(updated), data != gymsData { gymsData = data }
    }
}

/// A gym's dumbbells, typed as a list: "5, 10, 15", one weight per pair.
struct DumbbellsView: View {
    let gymID: String
    @AppStorage("weightUnit") private var unitRaw = WeightUnit.pounds.rawValue
    @AppStorage(Gyms.storageKey) private var gymsData = Data()
    @State private var text = ""

    private var unit: WeightUnit { WeightUnit(rawValue: unitRaw) ?? .pounds }

    var body: some View {
        List {
            Section {
                TextField("5, 10, 15", text: $text, axis: .vertical)
                    .keyboardType(.numbersAndPunctuation)
                    .onSubmit(store)
                    .accessibilityLabel(unit == .pounds ? "Dumbbells you have, pounds" : "Dumbbells you have, kilograms")

            } header: {
                Text("Dumbbells you have (\(unit.abbreviation))")
                    .textCase(nil)
            } footer: {
                Text("Separated by commas, one weight per pair. A dumbbell lift goes up to the next one you have.")
            }
            Section {
                Button(Gyms.resetLabel(unit)) {
                    text = Self.text(Gyms.defaultDumbbells(for: unit))
                    store()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Dumbbells")
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDoneButton()
        .onAppear(perform: read)
        .onChange(of: unitRaw) { read() }
        .onDisappear(perform: store)
    }

    static func text(_ weights: [Double]) -> String { weights.map(PlateMath.text).joined(separator: ", ") }

    /// Commas, semicolons or spaces between weights, and "." for a decimal,
    /// as LIFT web reads the same field: a comma always separates.
    static func weights(_ text: String) -> [Double] {
        text.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace })
            .compactMap { Double($0) }
    }

    private func read() {
        text = Self.text(Gyms.decode(gymsData).gym(gymID)?.dumbbells(for: unit) ?? [])
    }

    private func store() {
        var state = Gyms.decode(gymsData)
        guard state.gym(gymID) != nil else { return }
        state.update(gymID) { $0.setDumbbells(Self.weights(text), for: unit) }
        if let data = Gyms.encoded(state), data != gymsData { gymsData = data }
        text = Self.text(state.gym(gymID)?.dumbbells(for: unit) ?? [])
    }
}

/// "Gym: Home" at the top of Train, only when there are two or more gyms, so
/// a one-gym lifter sees nothing new. Changing it changes plate math, search's
/// equipment, the next weight's dumbbells and the warm-ups.
struct GymMenu: View {
    @AppStorage(Gyms.storageKey) private var gymsData = Data()

    var body: some View {
        let state = Gyms.decode(gymsData)
        if state.gyms.count > 1 {
            Menu {
                Picker("Gym", selection: Binding(
                    get: { state.current },
                    set: { id in
                        var updated = Gyms.decode(gymsData)
                        updated.choose(id)
                        if let data = Gyms.encoded(updated) { gymsData = data }
                    })) {
                    ForEach(state.gyms) { gym in Text(gym.name).tag(gym.id) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("Gym: \(state.currentGym.name)")
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption)
                        .accessibilityHidden(true)
                }
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(Theme.accentText)
                .frame(minHeight: 44, alignment: .leading)
            }
            .accessibilityLabel("Gym: \(state.currentGym.name)")
            .accessibilityHint("Changes the gym you are training in")
        }
    }
}
