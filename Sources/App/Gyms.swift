import Foundation
import LiftCore

/// More than one gym (LIFT superproject spec
/// `2026-12-02-train-from-alpha-progression-design.md`, item 23).
///
/// A gym is a name, its equipment (My equipment's list, still stored as what
/// it does *not* have), its plates and bars (`PlateSetup`, one rack per unit
/// as before) and its **dumbbells**: the weights owned, a sorted list per
/// unit, 5 to 100 lb by 5 and 2.5 to 40 kg by 2.5 unless changed.
///
/// - Stored as one JSON value, `gyms`: `{current, gyms: [...]}`, in
///   `UserDefaults`. A preference about this device, like the keys it
///   replaces, and not in the backup.
/// - **The first read builds "My gym"** from the keys this build kept before
///   gyms -- `equipmentNotOwned`, `plateSetup.pounds`, `plateSetup.kilograms`
///   -- and the default dumbbells, so nothing changes for anyone. The old keys
///   are left where they are and no longer read. `LiftApp` makes that first
///   read at launch; until it has, `decode` answers with the same gym
///   without writing anything, so a view body never writes defaults.
/// - Plate math, search's equipment filter, the next weight's step, the
///   warm-ups and the split picker read the current gym. Train shows
///   "Gym: Home" only when there are two or more.
/// - A day does not record its gym: history is the lifter's, wherever it was.
struct Gym: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    /// What this gym does not have, as `exercises.db` spells it, sorted.
    var notOwned: [String]
    var pounds: PlateSetup
    var kilograms: PlateSetup
    var dumbbellsPounds: [Double]
    var dumbbellsKilograms: [Double]

    func plates(for unit: WeightUnit) -> PlateSetup { unit == .pounds ? pounds : kilograms }

    mutating func setPlates(_ setup: PlateSetup, for unit: WeightUnit) {
        if unit == .pounds { pounds = setup } else { kilograms = setup }
    }

    func dumbbells(for unit: WeightUnit) -> [Double] { unit == .pounds ? dumbbellsPounds : dumbbellsKilograms }

    mutating func setDumbbells(_ weights: [Double], for unit: WeightUnit) {
        let list = Gyms.dumbbellList(weights)
        if unit == .pounds { dumbbellsPounds = list } else { dumbbellsKilograms = list }
    }

    var notOwnedSet: Set<String> { Set(notOwned) }
}

struct GymState: Codable, Equatable {
    var current: String
    var gyms: [Gym]

    var currentGym: Gym { gyms.first { $0.id == current } ?? gyms[0] }

    func gym(_ id: String) -> Gym? { gyms.first { $0.id == id } }

    mutating func update(_ id: String, _ change: (inout Gym) -> Void) {
        guard let index = gyms.firstIndex(where: { $0.id == id }) else { return }
        change(&gyms[index])
    }

    mutating func choose(_ id: String) {
        if gyms.contains(where: { $0.id == id }) { current = id }
    }

    mutating func rename(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(id) { $0.name = trimmed }
    }

    /// A new gym with everything a commercial gym has, made current. Blank is
    /// "Gym 2", "Gym 3".
    @discardableResult
    mutating func add(named name: String, id: String = UUID().uuidString) -> Gym {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let gym = Gym(id: id, name: trimmed.isEmpty ? String(localized: "Gym \(gyms.count + 1)") : trimmed, notOwned: [],
                      pounds: .standard(for: .pounds), kilograms: .standard(for: .kilograms),
                      dumbbellsPounds: Gyms.defaultDumbbells(for: .pounds),
                      dumbbellsKilograms: Gyms.defaultDumbbells(for: .kilograms))
        gyms.append(gym)
        current = gym.id
        return gym
    }

    /// Never the last gym. The current one going makes the first left current.
    mutating func remove(_ id: String) {
        guard gyms.count > 1 else { return }
        gyms.removeAll { $0.id == id }
        if !gyms.contains(where: { $0.id == current }) { current = gyms[0].id }
    }
}

enum Gyms {
    static let storageKey = "gyms"
    static let firstName = String(localized: "My gym")

    /// 5 to 100 lb by 5, or 2.5 to 40 kg by 2.5.
    static func defaultDumbbells(for unit: WeightUnit) -> [Double] {
        unit == .pounds ? stride(from: 5.0, through: 100, by: 5).map { $0 }
            : stride(from: 2.5, through: 40, by: 2.5).map { $0 }
    }

    /// "Reset to 5 to 100 lb" / "Reset to 2.5 to 40 kg".
    static func resetLabel(_ unit: WeightUnit) -> String {
        unit == .pounds ? String(localized: "Reset to 5 to 100 lb") : String(localized: "Reset to 2.5 to 40 kg")
    }

    /// Finite weights above 0, to 0.01, without repeats, lightest first.
    static func dumbbellList(_ weights: [Double]) -> [Double] {
        Array(Set(weights.filter { $0.isFinite && $0 > 0 }.map { ($0 * 100).rounded() / 100 })).sorted()
    }

    /// "My gym", from the keys this build kept before gyms.
    static func fromOldKeys(_ defaults: UserDefaults, id: String) -> Gym {
        Gym(id: id, name: firstName, notOwned: MyEquipment.load(from: defaults).sorted(),
            pounds: PlateSetup.load(for: .pounds, from: defaults),
            kilograms: PlateSetup.load(for: .kilograms, from: defaults),
            dumbbellsPounds: defaultDumbbells(for: .pounds),
            dumbbellsKilograms: defaultDumbbells(for: .kilograms))
    }

    /// The stored state, or nil when there is none or it does not read.
    static func stored(_ data: Data) -> GymState? {
        guard !data.isEmpty, var state = try? JSONDecoder().decode(GymState.self, from: data),
              !state.gyms.isEmpty else { return nil }
        state.gyms = state.gyms.map { gym in
            var gym = gym
            gym.notOwned = Array(Set(gym.notOwned)).sorted()
            gym.dumbbellsPounds = dumbbellList(gym.dumbbellsPounds)
            gym.dumbbellsKilograms = dumbbellList(gym.dumbbellsKilograms)
            if gym.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { gym.name = firstName }
            return gym
        }
        if !state.gyms.contains(where: { $0.id == state.current }) { state.current = state.gyms[0].id }
        return state
    }

    /// What a view reads: the stored state, or -- before the first read has
    /// saved one -- "My gym" from the old keys, written nowhere.
    static func decode(_ data: Data, fallback defaults: UserDefaults = .standard) -> GymState {
        stored(data) ?? GymState(current: "gym-1", gyms: [fromOldKeys(defaults, id: "gym-1")])
    }

    /// Every gym and which is current. The first read builds and keeps "My gym".
    @discardableResult
    static func load(from defaults: UserDefaults = .standard) -> GymState {
        if let state = stored(defaults.data(forKey: storageKey) ?? Data()) { return state }
        let state = GymState(current: "gym-1", gyms: [fromOldKeys(defaults, id: "gym-1")])
        save(state, to: defaults)
        return state
    }

    static func save(_ state: GymState, to defaults: UserDefaults = .standard) {
        guard let data = encoded(state) else { return }
        defaults.set(data, forKey: storageKey)
    }

    static func encoded(_ state: GymState) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(state)
    }

    static func deleteQuestion(_ name: String) -> String {
        String(localized: "Delete \(name)? Its equipment, plates and dumbbells go with it. Your training log doesn't change.")
    }

    // MARK: - Dumbbells and the next weight

    /// The next dumbbell owned above `top`, or nil for none.
    static func nextUp(_ dumbbells: [Double], above top: Double) -> Double? {
        dumbbells.filter { $0 > top + 1e-9 }.min()
    }

    /// The heaviest dumbbell owned at or under 90% of `top`, or nil.
    static func backOff(_ dumbbells: [Double], from top: Double) -> Double? {
        dumbbells.filter { $0 > 0 && $0 <= top * 0.9 + 1e-9 }.max()
    }

    /// The heaviest dumbbell owned at or under `weight`, or 0 for none.
    static func heaviest(_ dumbbells: [Double], atOrUnder weight: Double) -> Double {
        dumbbells.filter { $0 <= weight + 1e-9 }.max() ?? 0
    }

    static func isDumbbell(_ equipment: String?) -> Bool {
        MyEquipment.normalised(equipment) == "dumbbell"
    }
}
