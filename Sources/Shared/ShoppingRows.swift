import Foundation
import LiftCore

/// One line as the shopping list shows it, shares it and prints it: a line the
/// plan makes, or one the person added. A value with no view in it.
struct ShoppingRow: Identifiable, Equatable {
    enum Source: Equatable {
        /// Made by the plan. The key is the kit's `ShoppingListLine.key`.
        case derived(key: String)
        /// Put there by the person; the `AddedShoppingItem`'s id.
        case added(UUID)
    }

    let source: Source
    let name: String
    let amounts: [String: Double]
    let unparsed: [String]
    let note: String?
    let checked: Bool
    /// The key its tick is stored under in `ShoppingListCheck`.
    let tickKey: String

    var id: String { tickKey }

    var addedID: UUID? {
        if case .added(let id) = source { return id }
        return nil
    }
}

/// The shopping list's rules: what is on it, in what order, what a tick is
/// keyed by, what Clear ticks deletes, and the text Share and Print send.
///
/// Every LIFT and Coach build follows the same rules (the LIFT superproject's
/// `docs/superpowers/plans/2026-11-29-dough-and-shopping-list.md`, "Shared
/// details, settled 2026-11-30"), so a list reads the same everywhere. Kept
/// out of the view, for the reason `DoughCalculator` is: a rule in a view's
/// `@State` cannot be tested.
enum ShoppingRows {

    /// An added item as the rules need it, without the store.
    struct Added: Equatable {
        let id: UUID
        let text: String
        let note: String?
        let addedAt: Date

        init(id: UUID, text: String, note: String?, addedAt: Date) {
            self.id = id
            self.text = text
            self.note = note
            self.addedAt = addedAt
        }

        init(_ item: AddedShoppingItem) {
            self.init(id: item.id, text: item.text, note: item.note, addedAt: item.addedAt)
        }
    }

    /// An added line's tick: `added:` and its id in lower case, so two
    /// "Spinach" lines tick apart and an added line never ticks a derived one.
    static func tickKey(forAdded id: UUID) -> String {
        "added:" + id.uuidString.lowercased()
    }

    /// The list. Derived and added lines share one order: by lower-cased name;
    /// on equal names the derived line comes first, then added lines by when
    /// they were added. A derived line's note is looked up by its key and
    /// shown only while the plan makes the line; nothing here deletes it.
    static func rows(derived: [ShoppingListLine], added: [Added], ticks: Set<String>,
                     notes: [String: String]) -> [ShoppingRow] {
        struct Sortable {
            let row: ShoppingRow
            let name: String
            let rank: Int
            let addedAt: Date
            let tiebreak: String
        }

        let fromPlan = derived.map(repaired).map { line in
            Sortable(row: ShoppingRow(source: .derived(key: line.key), name: line.displayName,
                                      amounts: line.amounts, unparsed: line.unparsed,
                                      note: noteText(notes[line.key] ?? ""),
                                      checked: ticks.contains(line.key), tickKey: line.key),
                     name: sortName(line.displayName), rank: 0, addedAt: .distantPast, tiebreak: line.key)
        }
        let fromPerson = added.map { item in
            let key = tickKey(forAdded: item.id)
            return Sortable(row: ShoppingRow(source: .added(item.id), name: item.text, amounts: [:],
                                             unparsed: [], note: noteText(item.note ?? ""),
                                             checked: ticks.contains(key), tickKey: key),
                            name: sortName(item.text), rank: 1, addedAt: item.addedAt, tiebreak: key)
        }

        return (fromPlan + fromPerson).sorted { a, b in
            if a.name != b.name { return a.name < b.name }
            if a.rank != b.rank { return a.rank < b.rank }
            if a.addedAt != b.addedAt { return a.addedAt < b.addedAt }
            return a.tiebreak < b.tiebreak
        }.map(\.row)
    }

    /// The ids Clear ticks deletes: the added items that are ticked. Every
    /// tick goes too, which the caller does by deleting them all; a derived
    /// line cannot be deleted, because the plan makes it, so it is only
    /// unticked.
    static func idsClearedByClearTicks(added: [Added], ticks: Set<String>) -> [UUID] {
        added.filter { ticks.contains(tickKey(forAdded: $0.id)) }.map(\.id)
    }

    /// What Share and Print send: the kit's `ShoppingListText`, ungrouped (no
    /// aisles yet), with the lines in the order the screen shows them.
    static func text(_ rows: [ShoppingRow]) -> String {
        ShoppingListText.text([ShoppingListText.Section(aisle: nil, lines: rows.map { row in
            ShoppingListText.Line(name: row.name, amounts: row.amounts, unparsed: row.unparsed,
                                  checked: row.checked, note: row.note)
        })], grouped: false)
    }

    /// What "Add ingredients to the list" adds for a recipe at a number of
    /// servings: one line per line of the kit's own aggregate, worded by the
    /// kit, so it says exactly what the plan's list would for a meal at those
    /// servings.
    static func ingredientTexts(for recipe: Recipe, servings: Double) -> [String] {
        ShoppingList.build(recipe: recipe, servings: servings).map(repaired).map(ShoppingList.addedItemText)
    }

    /// A line with its count put back. The kit keys a count ("2 lemons") by
    /// `IngredientParser.countUnit`, "\u{0000}count", and SwiftData's store
    /// cuts a string at its NUL: an ingredient read back from the store has
    /// the unit "", which `ShoppingAmountFormat` printed as "2 " and which
    /// would not meet a count from an ingredient not yet saved. An empty unit
    /// is never written any other way, so it is read as the count it was.
    static func repaired(_ line: ShoppingListLine) -> ShoppingListLine {
        guard line.amounts.keys.contains("") else { return line }
        var amounts: [String: Double] = [:]
        for (unit, value) in line.amounts {
            amounts[unit.isEmpty ? IngredientParser.countUnit : unit, default: 0] += value
        }
        return ShoppingListLine(key: line.key, displayName: line.displayName, amounts: amounts,
                                unparsed: line.unparsed)
    }

    /// A typed item or note as stored: trimmed, and nil when that leaves
    /// nothing. An empty field adds nothing, and an empty note is no note.
    static func noteText(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func itemText(_ raw: String) -> String? { noteText(raw) }

    private static func sortName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// The words the list says, shared by every Cook build: change them in all
/// six or in none.
enum ShoppingWords {
    static let addPlaceholder = "Add an item"
    static let add = "Add"
    static let note = "Note"
    static let notePlaceholder = "Add a note"
    static let addIngredients = "Add ingredients to the list"
    static let remove = "Remove"
    static let clearTicksFootnote = "Ticked items you added are removed."
    static let scan = "Scan"
    static let scanMiss = "Not in the offline food list. Type it instead."

    static func added(_ count: Int) -> String {
        count == 1 ? "Added 1 item to the list" : "Added \(count) items to the list"
    }
}
