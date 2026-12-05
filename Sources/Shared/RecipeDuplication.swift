import Foundation
import SwiftData
import LiftCore

/// Duplicate a recipe, to make a variation (LIFT superproject
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`,
/// section 31).
///
/// LiftKit's `Recipe.duplicated(name:)` copies every stored field but `id` and
/// `createdAt`, sources included so the credit stays with the variation, and
/// each ingredient as a new row. What is LIFT iPhone's own is the tags
/// side-car (`RecipeTagStore`), copied here to the copy's id. Planned meals,
/// shopping ticks and added lines stay with the original.
///
/// The copy is saved at once and its editor opens; Cancel there keeps it and
/// Delete removes it.
enum RecipeDuplication {

    static let duplicate = String(localized: "Duplicate")

    /// "Duplicate Turkey chili", the action's accessible name.
    static func accessibilityName(_ recipeName: String) -> String { String(localized: "Duplicate \(recipeName)") }

    @discardableResult
    static func duplicate(_ recipe: Recipe, among recipes: [Recipe], in context: ModelContext,
                          tags: RecipeTagStore) -> Recipe {
        let copy = recipe.duplicated(name: CopyName.next(recipe.name, existing: recipes.map(\.name)))
        if copy.modelContext == nil {
            context.insert(copy)
        }
        let original = tags.tags(for: recipe.id)
        if !original.isEmpty { tags.set(original, for: copy.id) }
        try? context.save()
        return copy
    }
}
