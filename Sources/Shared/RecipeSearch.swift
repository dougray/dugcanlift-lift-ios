import Foundation
import LiftCore

/// The recipe list's search: the title or any ingredient line as written,
/// case-insensitive, a plain substring.
///
/// No ranking and no fuzzy match: the list is a person's own, and their own
/// words are what they will type. The same rule as LIFT web's
/// `recipeMatchesQuery` and the other Cook builds, so one query finds the same
/// recipes everywhere. Tags join it when ReciMe's tags ship.
enum RecipeSearch {

    static func matches(_ recipe: Recipe, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        if contains(recipe.name, needle) { return true }
        return (recipe.ingredients ?? []).contains { contains($0.rawText, needle) }
    }

    /// Lowercased on both sides, as the web's `toLowerCase().includes` does,
    /// rather than a locale-aware compare that would also fold accents: "pâte"
    /// must not find "pate" here when it does not on the web.
    private static func contains(_ text: String, _ needle: String) -> Bool {
        text.lowercased().contains(needle.lowercased())
    }
}
