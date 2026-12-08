import Foundation
import LiftCore
import LiftReference

/// Anything food search can log at an amount: a library record, a food the
/// person remembered against a barcode, or a product from the bundled barcode
/// database. One amount step serves all three.
struct LoggableFood: Identifiable, Equatable {
    static let rememberedLine = String(localized: "A food you entered.")

    /// The `foodRefID` an entry logged from this food carries.
    let id: String
    let name: String
    let brand: String?
    /// Per 100 g, or per 100 ml when `perMilliliter`.
    let per100g: NutritionFacts
    /// Set only for a remembered food: what Edit and Forget act on.
    let rememberedCode: String?
    /// `Barcode.normalised`, for a food a code found.
    let barcode: String?
    /// One serving, in grams (milliliters for a drink); nil when unstated.
    let serving: Double?
    /// A drink listed by volume. It is never given a weight.
    let perMilliliter: Bool
    /// Under the name of a food a code found: whose numbers these are.
    let sourceLine: String?

    init(record: FoodRecord) {
        id = record.id
        name = record.name
        brand = record.brand
        per100g = record.nutrition(grams: 100)
        rememberedCode = nil
        barcode = nil
        serving = nil
        perMilliliter = false
        sourceLine = nil
    }

    init(remembered food: RememberedFood) {
        id = "barcode:" + food.code
        name = food.name
        brand = food.brand
        per100g = food.per100g
        rememberedCode = food.code
        barcode = food.code
        serving = food.servingGrams
        perMilliliter = false
        sourceLine = Self.rememberedLine
    }

    init(branded product: BrandedProduct, barcode code: Barcode, released: String) {
        id = "barcode:" + code.normalised
        name = product.name
        brand = product.brand
        per100g = product.per100
        rememberedCode = nil
        barcode = code.normalised
        serving = product.serving
        perMilliliter = product.perMilliliter
        sourceLine = BrandedFoodWords.sourceLine(released: released)
    }

    /// A bundled product can be corrected into a remembered food, unless it is
    /// a drink: a remembered food is per 100 g, and its figures are per 100 ml.
    var canCorrect: Bool { barcode != nil && rememberedCode == nil && !perMilliliter }

    func amountUnit(_ preferred: ServingUnit) -> AmountUnit {
        .of(preferred, perMilliliter: perMilliliter)
    }

    /// What the amount field starts with: one serving when it is stated.
    func startingAmountText(_ preferred: ServingUnit) -> String {
        guard let serving, serving > 0 else { return "" }
        let shown = (amountUnit(preferred).fromBase(serving) * 10).rounded() / 10
        return shown == shown.rounded() ? String(Int(shown)) : String(shown)
    }

    /// The typed amount in grams (milliliters for a drink), or nil when it is
    /// not a positive number. Text left as it started is the serving itself,
    /// not its rounded form: 19 g shown as 0.7 oz stays 19 g.
    func amount(typed text: String, unit preferred: ServingUnit) -> Double? {
        if let serving, serving > 0, text == startingAmountText(preferred) { return serving }
        guard let typed = Double(text), typed.isFinite, typed > 0 else { return nil }
        return amountUnit(preferred).toBase(typed)
    }

    /// The figures for `amount` grams, or milliliters for a drink.
    func nutrition(amount: Double) -> NutritionFacts { per100g.scaled(by: amount / 100) }

    /// The logged entry. A drink has no weight to record, so `amountGrams`
    /// stays nil and the entry reads as typed ("12 fl oz").
    func makeEntry(typed text: String, unit preferred: ServingUnit, meal: MealType) -> FoodEntry? {
        guard let amount = amount(typed: text, unit: preferred), let quantity = Double(text) else { return nil }
        return FoodEntry(
            foodRefID: id,
            name: name,
            brand: brand,
            quantity: quantity,
            servingUnit: amountUnit(preferred).abbreviation,
            amountGrams: perMilliliter ? nil : amount,
            nutrition: nutrition(amount: amount),
            mealType: meal
        )
    }
}

/// What an amount is typed in: weight for food, volume for a drink listed per
/// 100 ml. Follows the person's g / oz choice either way (LIFT Android's rule).
struct AmountUnit: Equatable {
    let abbreviation: String
    /// Grams, or milliliters, in one of this unit.
    private let size: Double

    private static let millilitersPerFluidOunce = 29.5735295625

    static func of(_ preferred: ServingUnit, perMilliliter: Bool) -> AmountUnit {
        guard perMilliliter else {
            return AmountUnit(abbreviation: preferred.abbreviation, size: preferred.toGrams(1))
        }
        return preferred == .ounces
            ? AmountUnit(abbreviation: "fl oz", size: millilitersPerFluidOunce)
            : AmountUnit(abbreviation: "ml", size: 1)
    }

    func toBase(_ typed: Double) -> Double { typed * size }
    func fromBase(_ amount: Double) -> Double { amount / size }
}
