import SwiftUI
import LiftCore

/// Settings → Gyms → a gym → Equipment: a switch per kind of equipment, for
/// that gym (`Gyms`). Stored as what the gym does *not* have.
struct MyEquipmentView: View {
    let gymID: String
    @AppStorage(Gyms.storageKey) private var gymsData = Data()

    private var notOwned: Set<String> { Gyms.decode(gymsData).gym(gymID)?.notOwnedSet ?? [] }

    var body: some View {
        List {
            Section {
                ForEach(MyEquipment.kinds) { kind in
                    Toggle(kind.displayName, isOn: Binding(
                        get: { !notOwned.contains(kind.id) },
                        set: { owned in
                            var updated = notOwned
                            if owned { updated.remove(kind.id) } else { updated.insert(kind.id) }
                            store(updated)
                        }))
                }
            } footer: {
                Text("Exercise search shows what you can do with what's switched on, and says how many it left out. An exercise with no equipment listed always shows.")
            }

            if !notOwned.isEmpty {
                Section {
                    Button("I have all of it") { store([]) }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Equipment")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func store(_ notOwned: Set<String>) {
        var state = Gyms.decode(gymsData)
        state.update(gymID) { $0.notOwned = notOwned.sorted() }
        if let data = Gyms.encoded(state) { gymsData = data }
    }
}
