import Foundation
import SwiftData
import LiftCore

/// Every write the shopping list makes, in one place, so the screen, the
/// recipe card's "Add ingredients to the list" and Scan cannot disagree, and a
/// test can make the same writes the screen does. The rules themselves are
/// `ShoppingRows`; this only fetches, inserts, deletes and saves.
@MainActor
enum ShoppingListEdits {

    /// Adds one typed or scanned line. An empty field adds nothing.
    @discardableResult
    static func add(_ typed: String, in context: ModelContext, now: Date = .now) -> AddedShoppingItem? {
        guard let text = ShoppingRows.itemText(typed) else { return nil }
        let item = AddedShoppingItem(text: text, addedAt: now)
        context.insert(item)
        try? context.save()
        return item
    }

    /// What Scan does with a lookup: a found product becomes one line, and a
    /// miss or an unclean read adds nothing. Returns what to say.
    @discardableResult
    static func addScanned(_ outcome: BarcodeLookup.Outcome, in context: ModelContext,
                           now: Date = .now) -> ShoppingScan.Result {
        let result = ShoppingScan.result(for: outcome)
        if case .add(let text) = result { add(text, in: context, now: now) }
        return result
    }

    /// "Add ingredients to the list": one added line per line of the kit's
    /// aggregate for the recipe at these servings. No meal is booked, so the
    /// plan, its list and every total stay as they were. Adding twice adds
    /// twice; nothing is merged.
    @discardableResult
    static func addIngredients(of recipe: Recipe, servings: Double, in context: ModelContext,
                               now: Date = .now) -> [AddedShoppingItem] {
        let items = ShoppingRows.ingredientTexts(for: recipe, servings: servings)
            .map { AddedShoppingItem(text: $0, addedAt: now) }
        items.forEach(context.insert)
        try? context.save()
        return items
    }

    /// Removes added lines and their ticks. A derived line cannot be removed:
    /// the plan makes it.
    static func remove(_ ids: [UUID], in context: ModelContext) {
        guard !ids.isEmpty else { return }
        let gone = Set(ids)
        let keys = Set(ids.map(ShoppingRows.tickKey(forAdded:)))
        for item in (try? context.fetch(FetchDescriptor<AddedShoppingItem>())) ?? [] where gone.contains(item.id) {
            context.delete(item)
        }
        for check in (try? context.fetch(FetchDescriptor<ShoppingListCheck>())) ?? [] where keys.contains(check.itemKey) {
            context.delete(check)
        }
        try? context.save()
    }

    /// Puts an added line back as it was, for Undo: same id, text, note and
    /// time, so it returns to the same place in the list.
    static func restore(_ items: [ShoppingRows.Added], in context: ModelContext) {
        for item in items {
            context.insert(AddedShoppingItem(id: item.id, text: item.text, note: item.note, addedAt: item.addedAt))
        }
        try? context.save()
    }

    static func toggle(_ tickKey: String, in context: ModelContext) {
        let checks = (try? context.fetch(FetchDescriptor<ShoppingListCheck>())) ?? []
        let matching = checks.filter { $0.itemKey == tickKey }
        if matching.isEmpty {
            context.insert(ShoppingListCheck(itemKey: tickKey))
        } else {
            matching.forEach(context.delete)
        }
        try? context.save()
    }

    /// Clear ticks: unticks every line and deletes the added lines that were
    /// ticked. Returns how many added lines went.
    @discardableResult
    static func clearTicks(in context: ModelContext) -> Int {
        let checks = (try? context.fetch(FetchDescriptor<ShoppingListCheck>())) ?? []
        let items = (try? context.fetch(FetchDescriptor<AddedShoppingItem>())) ?? []
        let doomed = Set(ShoppingRows.idsClearedByClearTicks(added: items.map(ShoppingRows.Added.init),
                                                            ticks: Set(checks.map(\.itemKey))))
        for item in items where doomed.contains(item.id) { context.delete(item) }
        checks.forEach(context.delete)
        try? context.save()
        return doomed.count
    }

    /// Writes a row's note: on the item for an added line, keyed by the
    /// line's key for a derived one. An empty note removes it.
    static func setNote(_ raw: String, on row: ShoppingRow, in context: ModelContext) {
        let text = ShoppingRows.noteText(raw)
        switch row.source {
        case .added(let id):
            let item = ((try? context.fetch(FetchDescriptor<AddedShoppingItem>())) ?? []).first { $0.id == id }
            item?.note = text
        case .derived(let key):
            let existing = ((try? context.fetch(FetchDescriptor<ShoppingNote>())) ?? []).filter { $0.itemKey == key }
            if let text {
                if let first = existing.first {
                    first.text = text
                    existing.dropFirst().forEach(context.delete)
                } else {
                    context.insert(ShoppingNote(itemKey: key, text: text))
                }
            } else {
                existing.forEach(context.delete)
            }
        }
        try? context.save()
    }

    /// The list as the screen shows it, read straight from the store: the
    /// plan's lines for meals from `today` on, the added lines, their ticks
    /// and notes. The screen builds the same thing from its queries.
    static func rows(in context: ModelContext, today: String = DayKey.today) -> [ShoppingRow] {
        let planned = ((try? context.fetch(FetchDescriptor<PlannedMeal>())) ?? []).filter { $0.dayKey >= today }
        let recipes = (try? context.fetch(FetchDescriptor<Recipe>())) ?? []
        let checks = (try? context.fetch(FetchDescriptor<ShoppingListCheck>())) ?? []
        let items = (try? context.fetch(FetchDescriptor<AddedShoppingItem>())) ?? []
        let notes = (try? context.fetch(FetchDescriptor<ShoppingNote>())) ?? []
        return rows(planned: planned, recipes: recipes, checks: checks, items: items, notes: notes)
    }

    static func rows(planned: [PlannedMeal], recipes: [Recipe], checks: [ShoppingListCheck],
                     items: [AddedShoppingItem], notes: [ShoppingNote]) -> [ShoppingRow] {
        let derived = ShoppingList.build(
            from: planned,
            recipes: Dictionary(recipes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        )
        return ShoppingRows.rows(
            derived: derived,
            added: items.map(ShoppingRows.Added.init),
            ticks: Set(checks.map(\.itemKey)),
            notes: Dictionary(notes.map { ($0.itemKey, $0.text) }, uniquingKeysWith: { first, _ in first })
        )
    }
}
