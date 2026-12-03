import Foundation
import CryptoKit
import SwiftData
import LiftCore
import LiftSync

/// The shopping list on the Apple Watch, phone side: what the watch is sent,
/// and what a tick from it does. Kept out of `WatchSyncReceiver` so it can be
/// tested without a `WCSession`.
///
/// **What travels** is the list exactly as the Shopping screen shows it --
/// derived and added lines, ticks, notes -- always grouped by aisle in the
/// kit's order, whatever the phone's own switch says, because the watch's
/// list is read one aisle at a time. A line's `key` is its tick key, so a
/// tick from the watch lands in the same `ShoppingListCheck` table a tick on
/// the phone does, and an added line's tick never ticks a derived line of
/// the same name.
///
/// **A tick from the watch** is the person's own tick, applied through the
/// same `ShoppingListEdits.toggle` the screen uses, and only when it is newer
/// than this phone's own last change to that key: a tick made on the watch
/// out of range must not undo an untick made on the phone since.
@MainActor
enum ShoppingWatchSync {

    /// Where the last pushed list's hash is kept, so a save that changes
    /// nothing on the list sends nothing.
    static let hashKey = "watchShoppingHash"

    static func snapshot(rows: [ShoppingRow], now: Date) -> ShoppingListSnapshot {
        ShoppingListSnapshot(generatedAt: now, sections: ShoppingRows.grouped(rows).map { group in
            ShoppingListSnapshot.Section(aisle: group.aisle.rawValue, heading: group.aisle.title,
                                         lines: group.rows.map { row in
                ShoppingListSnapshot.Line(key: row.tickKey, name: row.name, amounts: amountsText(row),
                                          note: row.note, ticked: row.checked)
            })
        }).capped()
    }

    static func snapshot(in context: ModelContext, today: String = DayKey.today,
                         now: Date = .now) -> ShoppingListSnapshot {
        snapshot(rows: ShoppingListEdits.rows(in: context, today: today), now: now)
    }

    /// What the phone's row says under the name: its amounts, then any
    /// unparsed text, worded by the kit's `ShoppingListText` itself (the text
    /// Share sends, for this one line), so the watch can never read a line
    /// differently from the phone. Empty when the row shows nothing.
    static func amountsText(_ row: ShoppingRow) -> String {
        let text = ShoppingListText.text([ShoppingListText.Section(aisle: nil, lines: [
            ShoppingListText.Line(name: row.name, amounts: row.amounts, unparsed: row.unparsed,
                                  checked: false, note: nil)
        ])], grouped: false)
        let line = text.components(separatedBy: "\n").dropFirst().first ?? ""
        let prefix = "[ ] \(row.name), "
        return line.hasPrefix(prefix) ? String(line.dropFirst(prefix.count)) : ""
    }

    /// The list without its time stamp, as a hash: what decides whether a
    /// save is worth a push.
    static func contentHash(_ snapshot: ShoppingListSnapshot) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(snapshot.sections)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Whether `snapshot` differs from the last one pushed, recording it as
    /// pushed when it does.
    static func needsPush(_ snapshot: ShoppingListSnapshot, defaults: UserDefaults) -> Bool {
        let hash = contentHash(snapshot)
        guard defaults.string(forKey: hashKey) != hash else { return false }
        defaults.set(hash, forKey: hashKey)
        return true
    }

    /// Applies a tick from the watch. False, and nothing changed, when the
    /// key is no longer on the list or the phone changed it later than the
    /// watch did.
    @discardableResult
    static func apply(_ tick: ShoppingTick, in context: ModelContext, times: ShoppingTickTimes,
                      today: String = DayKey.today) -> Bool {
        let rows = ShoppingListEdits.rows(in: context, today: today)
        guard let row = rows.first(where: { $0.tickKey == tick.key }) else { return false }
        if let last = times.last(tick.key), tick.at <= last { return false }
        if row.checked != tick.ticked {
            ShoppingListEdits.toggle(tick.key, in: context)
        }
        times.record([tick.key], at: tick.at)
        times.prune(keeping: Set(rows.map(\.tickKey)))
        return true
    }
}

/// When this phone last changed each line's tick, so a tick arriving late
/// from the watch cannot undo a newer one made here. `UserDefaults` under
/// `shoppingTickAt` (key -> epoch seconds), pruned to the list's keys; ticks
/// themselves stay out of backups, and so does this.
struct ShoppingTickTimes {
    static let storageKey = "shoppingTickAt"

    let defaults: UserDefaults

    /// No default: a test that took `.standard` would write into the app.
    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func last(_ key: String) -> Date? {
        (all()[key]).map(Date.init(timeIntervalSince1970:))
    }

    func record(_ keys: [String], at date: Date) {
        var map = all()
        for key in keys { map[key] = date.timeIntervalSince1970 }
        defaults.set(map, forKey: Self.storageKey)
    }

    func prune(keeping keys: Set<String>) {
        let map = all().filter { keys.contains($0.key) }
        if map.isEmpty { defaults.removeObject(forKey: Self.storageKey) } else { defaults.set(map, forKey: Self.storageKey) }
    }

    private func all() -> [String: Double] {
        defaults.dictionary(forKey: Self.storageKey) as? [String: Double] ?? [:]
    }
}
