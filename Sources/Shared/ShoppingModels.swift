import Foundation
import SwiftData

/// A line the person put on the shopping list themselves: typed, scanned, or
/// from "Add ingredients to the list". Schema V12.
///
/// LIFT's own model, not LiftKit's: a new field on a kit `@Model` is a schema
/// change for two shipped apps, and the list is derived from the plan in both.
/// The name is chosen so it cannot meet a `LiftCore` entity, because SwiftData
/// identifies an entity by its class's simple name
/// (`ShoppingSchemaTests.testNoTwoEntitiesShareAName`).
///
/// `text` is the whole line, and nothing parses it: "2 lb chicken" is a name,
/// not an amount. It has no nutrition and never reaches a plan, a total or a
/// share to a coach. Its tick is `ShoppingRows.tickKey(forAdded:)` in the
/// same `ShoppingListCheck` table a derived line's tick is.
@Model
final class AddedShoppingItem {
    var id: UUID = UUID()
    var text: String = ""
    /// nil, never "", when there is no note.
    var note: String?
    var addedAt: Date = Date.now

    init(id: UUID = UUID(), text: String, note: String? = nil, addedAt: Date = .now) {
        self.id = id
        self.text = text
        self.note = note
        self.addedAt = addedAt
    }
}

/// A note on a line the plan makes, keyed exactly as its tick is: the kit's
/// `ShoppingListLine.key`, stored as derived and never re-normalised here.
/// Schema V12.
///
/// It is not deleted when the plan stops making the line, only not shown, so
/// it comes back with the line. A note on an added line lives on that
/// `AddedShoppingItem` instead. An empty note is no row at all.
@Model
final class ShoppingNote {
    var itemKey: String = ""
    var text: String = ""

    init(itemKey: String, text: String) {
        self.itemKey = itemKey
        self.text = text
    }
}
