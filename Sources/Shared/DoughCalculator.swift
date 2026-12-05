import Foundation
import LiftCore

/// One of the five figures under "Edit percentages", in the order the field
/// grid shows them. Labels are LIFT web's and Coach web's.
enum DoughPercentField: String, CaseIterable, Identifiable, Sendable {
    case hydration, salt, yeast, oil, sugar

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hydration: String(localized: "Water") + " %"
        case .salt: String(localized: "Salt") + " %"
        case .yeast: String(localized: "Yeast") + " %"
        case .oil: String(localized: "Olive oil") + " %"
        case .sugar: String(localized: "Sugar") + " %"

        }
    }

    var keyPath: WritableKeyPath<DoughPercents, Double> {
        switch self {
        case .hydration: \.hydration
        case .salt: \.salt
        case .yeast: \.yeast
        case .oil: \.oil
        case .sugar: \.sugar
        }
    }
}

/// What the Dough section holds while someone uses it, and the rules for
/// changing it. The maths and every word are the kit's (`DoughFormula`); this
/// is only which input changes which.
///
/// A value type with no view in it, for the reason `RecipeMacroEntry` is one:
/// the rules below decide numbers a person weighs out, and a rule in a view's
/// `@State` cannot be tested. They are the two web builds' rules, which every
/// build follows (the plan's Phase A, "Rules for changing an input").
///
/// In memory only, starting at Neapolitan's defaults: it is a calculator, and
/// nothing is kept until Save as recipe makes an ordinary recipe. Weights are
/// grams; the person's unit changes only what is shown and typed.
struct DoughCalculator: Equatable, Sendable {

    /// Pieces are 1 to 24 on every build.
    static let pieceRange = 1...24

    private(set) var style: DoughStyle
    private(set) var pieces: Int
    private(set) var pieceGrams: Double
    /// The pizza diameter whose suggestion the piece weight is, or nil once a
    /// weight is typed by hand (or for a style with no diameter).
    private(set) var diameter: Int?
    private(set) var yeastType: DoughYeastType = .instant
    private(set) var fermentation: DoughFermentation = .sameDay
    /// All five once any one is edited; nil follows the style.
    private(set) var percents: DoughPercents?

    init(style: DoughStyle = DoughStyles.all[0]) {
        self.style = style
        pieces = style.defaultPieces
        pieceGrams = style.defaultPieceGrams
        diameter = style.defaultDiameter
    }

    /// What the kit's formula reads.
    var input: DoughInput {
        DoughInput(style: style, pieces: pieces, pieceGrams: pieceGrams,
                   yeastType: yeastType, fermentation: fermentation, percents: percents)
    }

    var hasEditedPercents: Bool { percents != nil }

    // MARK: - Changing an input

    /// A style seeds everything: pieces, piece weight, diameter and the
    /// percentages. The yeast type and fermentation are the person's own
    /// choices about time, not the style's, so they stay.
    mutating func pick(style newStyle: DoughStyle) {
        style = newStyle
        pieces = newStyle.defaultPieces
        pieceGrams = newStyle.defaultPieceGrams
        diameter = newStyle.defaultDiameter
        percents = nil
    }

    /// Keeps any edited water, salt, oil and sugar, and puts the yeast back to
    /// the style's figure for the new choice: an edited yeast figure was for
    /// the old yeast or the old timing, and carried across it would be wrong.
    mutating func pick(yeastType newType: DoughYeastType) {
        yeastType = newType
        resetEditedYeast()
    }

    mutating func pick(fermentation newFermentation: DoughFermentation) {
        fermentation = newFermentation
        resetEditedYeast()
    }

    private mutating func resetEditedYeast() {
        guard percents != nil else { return }
        // The kit's own conversion: the style's yeast for this type and time.
        percents?.yeast = DoughInput(style: style, pieces: pieces, pieceGrams: pieceGrams,
                                     yeastType: yeastType, fermentation: fermentation)
            .effectivePercents.yeast
    }

    /// A diameter sets the piece weight to its suggestion. Pizza styles only;
    /// anything else is ignored.
    mutating func pick(diameter newDiameter: Int) {
        guard let suggested = DoughStyles.suggestedPieceGrams(style, diameter: newDiameter) else { return }
        diameter = newDiameter
        pieceGrams = suggested
    }

    mutating func setPieces(_ count: Int) {
        pieces = min(max(count, Self.pieceRange.lowerBound), Self.pieceRange.upperBound)
    }

    /// A weight typed in the person's unit. Anything but a number above zero
    /// leaves the last good weight in the table, as the web builds do, and a
    /// weight typed by hand is no longer the diameter's suggestion.
    mutating func typePieceWeight(_ text: String, unit: DoughUnit) {
        guard let value = RecipeWeightField.number(from: text) else { return }
        pieceGrams = unit == .ounces ? DoughFormula.gramsFromOunces(value) : value
        diameter = nil
    }

    /// One percentage as typed. Blank, junk or negative reads as 0: a cleared
    /// oil field means no oil, and nothing typed can put NaN or a negative
    /// weight in the table. The first edit copies the style's five, so the
    /// fields not touched keep following what was on screen.
    mutating func typePercent(_ text: String, for field: DoughPercentField) {
        var edited = percents ?? input.effectivePercents
        edited[keyPath: field.keyPath] = Self.percent(from: text)
        percents = edited
    }

    /// "Use the style's percentages": every edit goes.
    mutating func useStylePercents() {
        percents = nil
    }

    // MARK: - Fields

    /// A percentage field's text as typed. A comma is a decimal point here:
    /// the decimal pad types one in many locales, and no percentage is ever
    /// written with a thousands separator.
    static func percent(from text: String) -> Double {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(cleaned), value.isFinite, value > 0 else { return 0 }
        return value
    }

    /// A percentage written back into its field: up to five decimals, so a
    /// converted yeast (0.3 x 1.25 x 0.25 = 0.09375) shows whole, with a `.`
    /// decimal and no trailing zeros. LIFT web's `doughRoundText(v, 5)`.
    static func fieldText(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        var exact = Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX"))
            ?? Decimal(value)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &exact, 5, .plain)
        if rounded.isZero { return "0" }
        return NSDecimalNumber(decimal: rounded).stringValue
    }
}
