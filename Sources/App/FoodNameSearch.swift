import Foundation
import SwiftData
import LiftCore

/// Searching foods by name beyond `food.db`: the foods the person remembered,
/// then USDA's branded products from the bundled barcode database. Additive --
/// `food.db`'s own results are still searched and shown by `FoodSearchView`.
///
/// A result is a `LoggableFood`, the same thing a barcode hit is: name and
/// brand, per-100 g (or per-100 ml) figures, the source line, drink handling,
/// and `barcode:<code>` for its ref. Opening one is `open(food)` either way.
///
/// **Nothing here sends anything.** A name typed is read against two files on
/// the phone and goes nowhere.
@MainActor
enum FoodNameSearch {
    /// The most remembered foods listed; a person's own list is short, and
    /// this is only a ceiling.
    static let rememberedLimit = 10

    /// Foods the person remembered whose name or brand has every word typed,
    /// the last as a prefix. Shorter names first (the closer match), then by
    /// name, so the order is the same every time.
    static func remembered(matching typed: String, in context: ModelContext) -> [LoggableFood] {
        guard FoodNameQuery.ftsMatch(typed) != nil,
              let all = try? context.fetch(FetchDescriptor<RememberedFood>()) else { return [] }
        return all
            .filter { FoodNameQuery.matches(typed, in: [$0.name, $0.brand].compactMap { $0 }.joined(separator: " ")) }
            .sorted { ($0.name.count, $0.name, $0.code) < ($1.name.count, $1.name, $1.code) }
            .prefix(rememberedLimit)
            .map { LoggableFood(remembered: $0) }
    }

    /// Branded products for `typed`, off the main thread: a two-letter prefix
    /// can match tens of thousands of products and is ranked before it is cut.
    nonisolated static func branded(matching typed: String, in foods: BrandedFoods?) async -> [LoggableFood] {
        guard let foods else { return [] }
        return await Task.detached(priority: .userInitiated) {
            foods.search(typed).map {
                LoggableFood(branded: $0.product, code: $0.code, released: foods.released)
            }
        }.value
    }

    /// The one list: remembered foods first, as a barcode lookup answers them
    /// first, then the products in the order the database ranked them. A
    /// product the person remembered (the same code) appears once, as theirs.
    static func combine(remembered: [LoggableFood], branded: [LoggableFood]) -> [LoggableFood] {
        let mine = Set(remembered.compactMap(\.barcode))
        return remembered + branded.filter { food in food.barcode.map { !mine.contains($0) } ?? true }
    }
}
