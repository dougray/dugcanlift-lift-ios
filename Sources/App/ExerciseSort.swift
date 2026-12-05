import Foundation

/// Sort for the Add Exercise picker (LIFT superproject spec
/// `2026-12-02-train-from-alpha-progression-design.md`, item 26): `Recent`
/// (the default), `Most done`, `A to Z`, kept on this device as
/// `exerciseSort`. A port of LIFT web's `lift/exercise-sort.js`.
///
/// - A lift is `name|equipment`, trimmed and lowercased (`ExerciseKey`). The
///   picker once keyed history by `exerciseRefID`, and a lift started from a
///   routine carries `routine:<id>` there, so it never counted as recent.
/// - Recent: newest day logged first. Most done: most distinct days logged,
///   ties by recent. Both put never-done lifts after, in library order. An
///   exercise with no sets is not a lift logged.
/// - A to Z: by name, case-insensitive, then equipment.
/// - Applied to search results too, before the cap, so a lift you do is never
///   cut off below ones you never have.
enum ExerciseSort: String, CaseIterable, Identifiable {
    case recent
    case most
    case az

    static let storageKey = "exerciseSort"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .recent: String(localized: "Recent")
        case .most: String(localized: "Most done")
        case .az: String(localized: "A to Z")
        }
    }

    static func stored(_ raw: String?) -> ExerciseSort { raw.flatMap(ExerciseSort.init(rawValue:)) ?? .recent }

    struct Logged: Equatable {
        /// The newest day key the lift was logged on.
        var last: String
        /// Distinct days.
        var days: Int
    }

    /// Every lift logged, by `ExerciseKey`.
    static func history(_ days: [WorkoutDay]) -> [String: Logged] {
        var seen: [String: (last: String, days: Set<String>)] = [:]
        for day in days {
            for exercise in day.exercises where !exercise.sets.isEmpty {
                let key = ExerciseKey.make(name: exercise.name, equipment: exercise.equipment)
                var entry = seen[key] ?? (last: "", days: [])
                entry.days.insert(day.dayKey)
                if day.dayKey > entry.last { entry.last = day.dayKey }
                seen[key] = entry
            }
        }
        return seen.mapValues { Logged(last: $0.last, days: $0.days.count) }
    }

    /// `items` in this order, a new array; the library's order breaks ties.
    func sorted<Item>(_ items: [Item], history: [String: Logged],
                      name: (Item) -> String, equipment: (Item) -> String?) -> [Item] {
        let rows = items.enumerated().map { index, item in
            (item: item, index: index, name: name(item), equipment: equipment(item),
             logged: history[ExerciseKey.make(name: name(item), equipment: equipment(item))])
        }
        func lower(_ value: String?) -> String {
            (value ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        }
        let ordered: [(item: Item, index: Int, name: String, equipment: String?, logged: Logged?)]
        switch self {
        case .az:
            ordered = rows.sorted { a, b in
                let n = lower(a.name), m = lower(b.name)
                if n != m { return n < m }
                let e = lower(a.equipment), f = lower(b.equipment)
                if e != f { return e < f }
                return a.index < b.index
            }
        case .recent, .most:
            let byDays = self == .most
            ordered = rows.sorted { a, b in
                guard let x = a.logged, let y = b.logged else {
                    if a.logged != nil { return true }
                    if b.logged != nil { return false }
                    return a.index < b.index
                }
                if byDays, x.days != y.days { return x.days > y.days }
                if x.last != y.last { return x.last > y.last }
                return a.index < b.index
            }
        }
        return ordered.map(\.item)
    }
}
