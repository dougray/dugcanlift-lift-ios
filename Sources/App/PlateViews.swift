import SwiftUI
import LiftCore

/// "Per side: 45 · 25" under a set's weight while it is being edited, for a
/// lift on a bar. Reads the plates for the unit on screen, and follows a change
/// made in Settings without being told.
struct PlateLine: View {
    let weightKg: Double
    let bar: BarKind
    let unit: WeightUnit

    /// The current gym's rack (`Gyms`).
    @AppStorage(Gyms.storageKey) private var gymsData = Data()

    private var setup: PlateSetup { Gyms.decode(gymsData).currentGym.plates(for: unit) }

    var body: some View {
        if let line = PlateMath.load(total: unit.fromKilograms(weightKg), bar: bar, setup: setup)
            .line(unit: unit) {
            Text(line)
                .font(Theme.detail)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(line.replacingOccurrences(of: " · ", with: ", "))
        }
    }
}

/// Settings › Gyms › a gym › Plates and bars: what each bar weighs and which
/// plates are on that gym's rack, for the weight unit LIFT is showing.
struct PlateSettingsView: View {
    let gymID: String
    @AppStorage("weightUnit") private var unitRaw = WeightUnit.pounds.rawValue
    @AppStorage(Gyms.storageKey) private var gymsData = Data()
    @State private var setup = PlateSetup.standard(for: .pounds)

    private var unit: WeightUnit { WeightUnit(rawValue: unitRaw) ?? .kilograms }

    var body: some View {
        List {
            Section {
                ForEach(BarKind.allCases) { bar in
                    LabeledContent(bar.displayName) {
                        HStack(spacing: 6) {
                            TextField("0", value: barBinding(bar), format: .number)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 80)
                                .accessibilityLabel("\(bar.displayName) weight, \(unit.abbreviation)")
                            Text(unit.abbreviation)
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                }
            } header: {
                Text("Bars")
            } footer: {
                Text("What the bar weighs on its own. Smith machine bars vary; check yours.")
            }

            Section {
                ForEach(setup.plates, id: \.weight) { plate in
                    Stepper(value: pairsBinding(plate.weight), in: 0...PlateSetup.mostPairs) {
                        LabeledContent("\(PlateMath.text(plate.weight)) \(unit.abbreviation)",
                                       value: plate.pairs == 0 ? String(localized: "None")
                                           : String(localized: "\(plate.pairs) pairs"))
                    }
                }
            } header: {
                Text("Plates")
            } footer: {
                Text("Pairs, because a plate goes on each end. When your plates can't make a set's weight exactly, LIFT shows the closest load under it.")
            }

            Section {
                Button("Reset to a standard gym") {
                    setup = .standard(for: unit)
                    store()
                }
            }
        }
        .navigationTitle("Plates and bars")
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDoneButton()
        .onAppear(perform: read)
        .onChange(of: unitRaw) { read() }
    }

    private func read() {
        setup = Gyms.decode(gymsData).gym(gymID)?.plates(for: unit) ?? .standard(for: unit)
    }

    /// Into this gym's rack for the unit on screen, and nowhere else.
    private func store() {
        var state = Gyms.decode(gymsData)
        state.update(gymID) { $0.setPlates(setup, for: unit) }
        if let data = Gyms.encoded(state) { gymsData = data }
    }

    private func barBinding(_ bar: BarKind) -> Binding<Double> {
        Binding(
            get: { setup.barWeight(bar) },
            set: { setup.setBar(bar, weight: $0); store() }
        )
    }

    private func pairsBinding(_ weight: Double) -> Binding<Int> {
        Binding(
            get: { setup.pairs(of: weight) },
            set: { setup.set(pairs: $0, of: weight); store() }
        )
    }
}
