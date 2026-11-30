import Foundation

/// `data.shoppingItems` and `data.shoppingNotes` in a backup: how they are
/// written, read and merged. Values with no store in them, so the rules can be
/// tested on their own; `BackupStore` does the fetching and inserting.
///
/// The shape every LIFT and Coach build writes (BACKUP-FORMAT.md):
/// `shoppingItems: [{id, text, note?, addedAt}]` with `addedAt` in epoch ms and
/// the id in lower case, and `shoppingNotes: [{key, text}]`. Coach adds
/// `clientId`; LIFT has one person and never writes it. Each section is left
/// out when empty.
///
/// The merge is the library's rule, not the roster's: an item by id and a note
/// by key, the copy already on this phone winning, and an older file never
/// deleting anything. Ticks are not here and never are (`neverBackedUp`).
enum ShoppingBackup {

    // MARK: Writing

    static func itemsSection(_ items: [ShoppingRows.Added]) -> [[String: Any]]? {
        guard !items.isEmpty else { return nil }
        return items
            .sorted { $0.addedAt != $1.addedAt ? $0.addedAt < $1.addedAt : $0.id.uuidString < $1.id.uuidString }
            .map { item in
                var row: [String: Any] = [
                    "id": item.id.uuidString.lowercased(),
                    "text": item.text,
                    "addedAt": Int((item.addedAt.timeIntervalSince1970 * 1000).rounded())
                ]
                if let note = ShoppingRows.noteText(item.note ?? "") { row["note"] = note }
                return row
            }
    }

    static func notesSection(_ notes: [(key: String, text: String)]) -> [[String: Any]]? {
        let kept = notes.filter { !$0.key.isEmpty && ShoppingRows.noteText($0.text) != nil }
        guard !kept.isEmpty else { return nil }
        return kept.sorted { $0.key < $1.key }.map { ["key": $0.key, "text": $0.text] }
    }

    // MARK: Reading

    /// The file's items, junk skipped rather than failing the restore: no id or
    /// blank text is no item. An id is read without regard to case, and one
    /// that is not a UUID derives a stable one (`BackupStore.recordID`), so
    /// restoring a file twice adds nothing the second time. A missing or
    /// impossible `addedAt` is the time of the restore.
    static func items(in section: Any?, now: Date = .now) -> [ShoppingRows.Added] {
        guard let rows = section as? [Any] else { return [] }
        var seen = Set<UUID>()
        var out: [ShoppingRows.Added] = []
        for case let row as [String: Any] in rows {
            guard
                let id = BackupStore.recordID(row["id"]),
                let text = ShoppingRows.itemText(row["text"] as? String ?? ""),
                seen.insert(id).inserted
            else { continue }
            out.append(ShoppingRows.Added(id: id, text: text,
                                          note: ShoppingRows.noteText(row["note"] as? String ?? ""),
                                          addedAt: epochMs(row["addedAt"]) ?? now))
        }
        return out
    }

    /// The file's notes: a blank key or blank text is no note. The first of
    /// two for one key is kept.
    static func notes(in section: Any?) -> [(key: String, text: String)] {
        guard let rows = section as? [Any] else { return [] }
        var seen = Set<String>()
        var out: [(key: String, text: String)] = []
        for case let row as [String: Any] in rows {
            guard
                let key = row["key"] as? String, !key.isEmpty,
                let text = ShoppingRows.noteText(row["text"] as? String ?? ""),
                seen.insert(key).inserted
            else { continue }
            out.append((key: key, text: text))
        }
        return out
    }

    // MARK: Merging

    /// The file's items this phone does not hold. One it holds keeps its own
    /// text and note.
    static func itemsToAdd(_ incoming: [ShoppingRows.Added], existing: Set<UUID>) -> [ShoppingRows.Added] {
        incoming.filter { !existing.contains($0.id) }
    }

    /// The file's notes for keys this phone has no note for. A note already
    /// here wins.
    static func notesToAdd(_ incoming: [(key: String, text: String)],
                           existing: Set<String>) -> [(key: String, text: String)] {
        incoming.filter { !existing.contains($0.key) }
    }

    /// Epoch ms, an integer or a double, and nothing JavaScript could not
    /// hold as a date. A boolean is not a number here.
    private static func epochMs(_ value: Any?) -> Date? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let ms = number.doubleValue
        guard ms.isFinite, abs(ms) <= 8.64e15 else { return nil }
        return Date(timeIntervalSince1970: ms / 1000)
    }
}
