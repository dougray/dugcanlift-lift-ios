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
    /// Where it is shelved. Derived each time the list is built, never
    /// stored: a derived line's is the kit's `ShoppingListLine.aisle`, an
    /// added line's the kit's matcher on the item its text parses to
    /// (`ShoppingAisle.aisle(forAddedText:)`), Other when it parses to none.
    var aisle: ShoppingAisle = .other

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

        let fromPlan = derived.map { line in
            Sortable(row: ShoppingRow(source: .derived(key: line.key), name: line.displayName,
                                      amounts: line.amounts, unparsed: line.unparsed,
                                      note: noteText(notes[line.key] ?? ""),
                                      checked: ticks.contains(line.key), tickKey: line.key,
                                      aisle: line.aisle),
                     name: sortName(line.displayName), rank: 0, addedAt: .distantPast, tiebreak: line.key)
        }
        let fromPerson = added.map { item in
            let key = tickKey(forAdded: item.id)
            return Sortable(row: ShoppingRow(source: .added(item.id), name: item.text, amounts: [:],
                                             unparsed: [], note: noteText(item.note ?? ""),
                                             checked: ticks.contains(key), tickKey: key,
                                             aisle: ShoppingAisle.aisle(forAddedText: item.text)),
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

    /// The rows under their aisles, in the kit's aisle order, empty aisles
    /// left out. Within an aisle the rows keep the order they came in, which
    /// is the list's own (`rows`), so grouping moves no line past another of
    /// its aisle and changes no tick, amount or note.
    static func grouped(_ rows: [ShoppingRow]) -> [(aisle: ShoppingAisle, rows: [ShoppingRow])] {
        ShoppingAisle.grouped(rows, by: \.aisle).map { (aisle: $0.aisle, rows: $0.items) }
    }

    /// What Share and Print send: the kit's `ShoppingListText`, with the lines
    /// in the order the screen shows them. With "Group by aisle" on, one
    /// section per non-empty aisle under its heading (`grouped: true`); off,
    /// one flat section (`grouped: false`).
    static func text(_ rows: [ShoppingRow], grouped: Bool = false) -> String {
        func line(_ row: ShoppingRow) -> ShoppingListText.Line {
            ShoppingListText.Line(name: row.name, amounts: row.amounts, unparsed: row.unparsed,
                                  checked: row.checked, note: row.note)
        }
        guard grouped else {
            return ShoppingListText.text([ShoppingListText.Section(aisle: nil, lines: rows.map(line))],
                                         grouped: false)
        }
        return ShoppingListText.text(Self.grouped(rows).map {
            ShoppingListText.Section(aisle: $0.aisle.title, lines: $0.rows.map(line))
        }, grouped: true)
    }

    /// What "Add ingredients to the list" adds for a recipe at a number of
    /// servings: one line per line of the kit's own aggregate, worded by the
    /// kit, so it says exactly what the plan's list would for a meal at those
    /// servings.
    static func ingredientTexts(for recipe: Recipe, servings: Double) -> [String] {
        ShoppingList.build(recipe: recipe, servings: servings).map(ShoppingList.addedItemText)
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
    static let addPlaceholder = String(localized: "Add an item")
    static let add = String(localized: "Add")
    static let note = String(localized: "Note")
    static let notePlaceholder = String(localized: "Add a note")
    static let addIngredients = String(localized: "Add ingredients to the list")
    static let remove = String(localized: "Remove")
    static let clearTicksFootnote = String(localized: "Ticked items you added are removed.")
    static let scan = String(localized: "Scan")
    static let scanMiss = String(localized: "Not in the offline food list. Type it instead.")
    static let groupByAisle = String(localized: "Group by aisle")
    /// Where "Group by aisle" is kept: per device, on by default, never in a
    /// backup.
    static let groupByAisleKey = "shoppingGroupByAisle"

    static func added(_ count: Int) -> String {
        count == 1 ? String(localized: "Added 1 item to the list") : String(localized: "Added \(count) items to the list")
    }
}
