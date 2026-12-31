import Foundation
import LiftSync

/// What the watch has logged, day by day, kept apart from `StandaloneFoodLog`.
///
/// The food log is not a journal: an entry leaves it when it is exported or the
/// phone acknowledges it, so day totals cannot be read from it. The ledger is
/// written at the moment a food is logged and is never touched by export,
/// acknowledge or clear. **Acknowledging marks an entry; it never removes one.**
/// The only deletion is ageing out, past seven local days.
public struct DayLedger: Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public let id: UUID
        public let dayKey: String
        public let loggedAt: Date
        /// As eaten: the food's per-100 g macros scaled by the grams.
        public let kcal: Double
        public let protein: Double
        public let carbs: Double
        public let fat: Double
        /// The `FOOD_LOGGED` id the phone will acknowledge; nil for a bundled-library
        /// food, which never goes to the phone.
        public let syncID: UUID?
        /// The acknowledgement's own time (its `updatedAt`).
        public var acknowledgedAt: Date?

        public init(food: WatchFood, grams: Double, loggedAt: Date, syncID: UUID?,
                    calendar: Calendar = .current, id: UUID = UUID()) {
            let scale = grams / 100
            self.id = id
            self.dayKey = WireDay.key(for: loggedAt, calendar: calendar)
            self.loggedAt = loggedAt
            self.kcal = food.kcal * scale
            self.protein = food.protein * scale
            self.carbs = food.carbs * scale
            self.fat = food.fat * scale
            self.syncID = syncID
            self.acknowledgedAt = nil
        }
    }

    public static let keptDays = 7

    public private(set) var entries: [Entry]

    public init(entries: [Entry] = []) {
        self.entries = entries
    }

    public func entries(on dayKey: String) -> [Entry] {
        entries.filter { $0.dayKey == dayKey }
    }

    /// Adds an entry, then ages out whatever is older than the seven kept days.
    /// Anything dated later than today is kept: a watch whose clock was wrong
    /// must never erase what it recorded.
    public mutating func append(_ entry: Entry, now: Date, calendar: Calendar = .current) {
        entries.append(entry)
        let kept = Self.keptDayKeys(endingAt: now, calendar: calendar)
        guard let oldest = kept.first, let today = kept.last else { return }
        entries.removeAll { $0.dayKey < oldest && $0.dayKey != today }
    }

    /// Marks the entry the phone has stored. The first acknowledgement time wins.
    @discardableResult
    public mutating func acknowledge(syncID: UUID, at: Date) -> Bool {
        guard let index = entries.firstIndex(where: { $0.syncID == syncID }) else { return false }
        if entries[index].acknowledgedAt == nil { entries[index].acknowledgedAt = at }
        return true
    }

    /// Today and the six days before it, oldest first, stepped through the
    /// calendar so a 25-hour day counts once.
    public static func keptDayKeys(endingAt: Date, calendar: Calendar = .current) -> [String] {
        let start = calendar.startOfDay(for: endingAt)
        return (0..<keptDays).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: start)
                .map { WireDay.key(for: $0, calendar: calendar) }
        }
    }
}
