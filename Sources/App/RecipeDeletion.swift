import Foundation
import SwiftData
import LiftCore

/// Deleting a recipe, in one place: the recipe, and the tags kept beside it
/// (`RecipeTagStore`), which no cascade reaches. Planned meals keep their own
/// snapshot, as they always have.
@MainActor
enum RecipeDeletion {
    static func delete(_ recipe: Recipe, in context: ModelContext, tags: RecipeTagStore) {
        let id = recipe.id
        context.delete(recipe)
        try? context.save()
        tags.remove(id)
    }
}
