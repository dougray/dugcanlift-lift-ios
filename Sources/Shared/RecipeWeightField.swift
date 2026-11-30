import Foundation
import LiftCore

extension DoughUnit {
    /// The `recipeWeightUnit` preference: how a recipe's weight and a dough's
    /// piece weight are shown and typed, "g" or "oz". Its own preference rather
    /// than `servingUnit`, which is how food is logged, because LIFT web and
    /// Coach keep the two apart. Grams are canonical either way.
    static let preferenceKey = "recipeWeightUnit"

    /// The stored preference, grams when unset or unreadable.
    init(preference raw: String?) {
        self = raw.flatMap(DoughUnit.init(rawValue:)) ?? .grams
    }
}

/// A weight field shown in grams or ounces over a value held in grams.
///
/// **Switching the unit converts through grams; it never relabels the
/// number.** Coach learned this the hard way: relabelling turned 1200 g into
/// 1200 oz, a dish 28 times heavier. And because the grams are held rather
/// than re-read from the rounded text, grams to ounces to grams gives back
/// exactly what was there, and a weight nobody touched saves unchanged.
///
/// A value type with no view in it, so the rule can be tested. The view binds
/// its text field through `typed(_:)`, which only a person's typing calls.
struct RecipeWeightField: Equatable, Sendable {

    /// What is saved: nil when the field is blank or not a weight.
    private(set) var grams: Double?
    private(set) var text: String
    private(set) var unit: DoughUnit

    init(grams: Double?, unit: DoughUnit) {
        let usable = grams.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.grams = usable
        self.unit = unit
        text = usable.map { Self.text(grams: $0, unit: unit) } ?? ""
    }

    /// The person typed: the text is theirs, and the grams follow it.
    mutating func typed(_ newText: String) {
        guard newText != text else { return }
        text = newText
        grams = Self.number(from: newText).map { unit == .ounces ? DoughFormula.gramsFromOunces($0) : $0 }
    }

    /// The same weight, written in another unit.
    mutating func switchUnit(to newUnit: DoughUnit) {
        guard newUnit != unit else { return }
        unit = newUnit
        if let grams { text = Self.text(grams: grams, unit: newUnit) }
    }

    /// Two decimals at most, half-up, `.` decimal, no grouping: the kit's
    /// `ShoppingAmountFormat.amount`, which LIFT web's `doughRoundText(v, 2)`
    /// also prints. Ounces convert at 28.349523125 g, the kit's figure.
    static func text(grams: Double, unit: DoughUnit) -> String {
        ShoppingAmountFormat.amount(unit == .ounces ? DoughFormula.ouncesFromGrams(grams) : grams)
    }

    /// A typed weight: a number above zero, or nil. A comma is read as the
    /// decimal point, because the decimal pad types one in many locales and a
    /// typed weight is never written with a thousands separator.
    static func number(from text: String) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(cleaned), value.isFinite, value > 0 else { return nil }
        return value
    }
}
