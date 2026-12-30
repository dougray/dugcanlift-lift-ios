import Foundation

/// `DayLedger` in `UserDefaults`, the repo's one persistence pattern, in the
/// App Group's suite so the app and its complications read the same ledger.
/// Decoding is per entry: one this build cannot read is skipped, never taken
/// as proof the rest is gone.
public final class DayLedgerStore {
    static let key = "com.dugcanlift.lift.dayLedger"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = FaceSuite.defaults()) {
        self.defaults = defaults
    }

    public var ledger: DayLedger {
        guard let data = defaults.data(forKey: Self.key),
              let array = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            return DayLedger()
        }
        let decoder = JSONDecoder()
        let entries = array.compactMap { element -> DayLedger.Entry? in
            guard let raw = try? JSONSerialization.data(withJSONObject: element) else { return nil }
            return try? decoder.decode(DayLedger.Entry.self, from: raw)
        }
        return DayLedger(entries: entries)
    }

    public func append(_ entry: DayLedger.Entry, now: Date, calendar: Calendar = .current) {
        var current = ledger
        current.append(entry, now: now, calendar: calendar)
        write(current)
    }

    @discardableResult
    public func acknowledge(syncID: UUID, at: Date) -> Bool {
        var current = ledger
        guard current.acknowledge(syncID: syncID, at: at) else { return false }
        write(current)
        return true
    }

    private func write(_ ledger: DayLedger) {
        if let data = try? JSONEncoder().encode(ledger.entries) {
            defaults.set(data, forKey: Self.key)
        }
    }
}
