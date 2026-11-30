import XCTest
import LiftCore
@testable import Lift

/// The Dough section's input rules (`DoughCalculator`) and the recipe weight
/// unit (`RecipeWeightField`). The rules are the two web builds', which every
/// Cook build follows; the maths under them is the kit's.
final class DoughViewModelTests: XCTestCase {

    private func style(_ id: String) throws -> DoughStyle {
        try XCTUnwrap(DoughStyles.style(id: id))
    }

    /// Never `.standard`: the test host is the app, so `.standard` here is the
    /// installed app's own preferences on the simulator.
    private func isolatedDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "DoughViewModelTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    // MARK: - Changing an input

    func testChangingStyleResetsToItsDefaultsAndKeepsYeastAndFermentation() throws {
        var calc = DoughCalculator()
        calc.pick(yeastType: .fresh)
        calc.pick(fermentation: .overnight)
        calc.setPieces(9)
        calc.typePieceWeight("300", unit: .grams)
        calc.typePercent("70", for: .hydration)

        let newYork = try style("newYork")
        calc.pick(style: newYork)

        XCTAssertEqual(calc.pieces, 3)
        XCTAssertEqual(calc.pieceGrams, 503)
        XCTAssertEqual(calc.diameter, 16)
        XCTAssertNil(calc.percents, "a style seeds its own percentages")
        XCTAssertEqual(calc.yeastType, .fresh)
        XCTAssertEqual(calc.fermentation, .overnight)
    }

    func testAStyleWithNoDiameterHasNone() throws {
        var calc = DoughCalculator()
        calc.pick(style: try style("pan"))
        XCTAssertNil(calc.diameter)
        XCTAssertEqual(calc.pieceGrams, 900)
        calc.pick(diameter: 12)
        XCTAssertNil(calc.diameter, "pan offers no diameter")
        XCTAssertEqual(calc.pieceGrams, 900)
    }

    func testChangingYeastKeepsEditedFiguresAndResetsTheYeast() throws {
        var calc = DoughCalculator()
        calc.typePercent("65", for: .hydration)
        calc.typePercent("2.5", for: .salt)
        calc.typePercent("1.2", for: .yeast)

        calc.pick(yeastType: .activeDry)
        let p = try XCTUnwrap(calc.percents)
        XCTAssertEqual(p.hydration, 65)
        XCTAssertEqual(p.salt, 2.5)
        // Neapolitan's 0.3, for active dry, same day -- not the 1.2 typed for
        // instant, which would be wrong for any other yeast.
        XCTAssertEqual(p.yeast, 0.3 * 1.25 * 1, accuracy: 1e-12)

        calc.pick(fermentation: .coldMulti)
        XCTAssertEqual(try XCTUnwrap(calc.percents).yeast, 0.3 * 1.25 * 0.25, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(calc.percents).hydration, 65)
    }

    func testChangingYeastWithNothingEditedStillFollowsTheStyle() {
        var calc = DoughCalculator()
        calc.pick(yeastType: .fresh)
        calc.pick(fermentation: .overnight)
        XCTAssertNil(calc.percents)
        XCTAssertEqual(calc.input.effectivePercents.yeast, 0.3 * 3 * 0.5, accuracy: 1e-12)
    }

    func testUseTheStylesPercentagesClearsEveryEdit() {
        var calc = DoughCalculator()
        calc.typePercent("70", for: .hydration)
        calc.typePercent("1", for: .sugar)
        XCTAssertTrue(calc.hasEditedPercents)
        calc.useStylePercents()
        XCTAssertFalse(calc.hasEditedPercents)
        XCTAssertEqual(calc.input.effectivePercents.hydration, 62)
    }

    /// The first edit copies the style's five, so a field not touched keeps
    /// what was on screen -- including a yeast already converted for the
    /// chosen type and time.
    func testTheFirstEditKeepsTheOtherFieldsAsShown() throws {
        var calc = DoughCalculator()
        calc.pick(yeastType: .fresh)
        calc.typePercent("60", for: .hydration)
        let p = try XCTUnwrap(calc.percents)
        XCTAssertEqual(p, DoughPercents(hydration: 60, salt: 2.8, oil: 0, sugar: 0, yeast: 0.3 * 3))
    }

    /// Review focus 2: a field cleared to blank, typed as junk or negative,
    /// reads as 0. Water, salt and yeast stay in the table at 0%; oil and
    /// sugar hide; the table still totals T, and nothing reads "nan".
    func testBlankPercentReadsAsZero() throws {
        XCTAssertEqual(DoughCalculator.percent(from: ""), 0)
        XCTAssertEqual(DoughCalculator.percent(from: "   "), 0)
        XCTAssertEqual(DoughCalculator.percent(from: "abc"), 0)
        XCTAssertEqual(DoughCalculator.percent(from: "-3"), 0)
        XCTAssertEqual(DoughCalculator.percent(from: "nan"), 0)
        XCTAssertEqual(DoughCalculator.percent(from: "inf"), 0)
        XCTAssertEqual(DoughCalculator.percent(from: "2,5"), 2.5, "a decimal comma is a decimal point")

        var calc = DoughCalculator()
        calc.pick(style: try style("newYork"))
        for field in DoughPercentField.allCases { calc.typePercent("", for: field) }

        let input = calc.input
        let rows = DoughFormula.rows(input)
        XCTAssertEqual(rows.map(\.name), ["Flour", "Water", "Salt", "Instant dry yeast"])
        XCTAssertEqual(rows.reduce(0) { $0 + $1.grams }, input.totalGrams, accuracy: 1e-9)
        XCTAssertEqual(rows[0].grams, input.totalGrams)
        let text = DoughFormula.text(input, unit: .grams)
        XCTAssertFalse(text.lowercased().contains("nan"), text)
        XCTAssertFalse(text.contains("-"), text)
        XCTAssertEqual(DoughCalculator.fieldText(input.effectivePercents.hydration), "0")
    }

    /// Review focus 1: hydration edited to 0 and to 100, at 1 piece and 24.
    func testExtremeInputsGiveNoNaNAndNoNegative() {
        for pieces in [0, 1, 24, 99] {
            for hydration in ["0", "100"] {
                var calc = DoughCalculator()
                calc.setPieces(pieces)
                calc.typePercent(hydration, for: .hydration)
                let input = calc.input
                XCTAssertTrue(DoughCalculator.pieceRange.contains(input.pieces))
                for row in DoughFormula.rows(input) {
                    XCTAssertTrue(row.grams.isFinite && row.grams >= 0, "\(pieces) x \(hydration)%: \(row)")
                }
            }
        }
    }

    func testPiecesStayBetweenOneAndTwentyFour() {
        var calc = DoughCalculator()
        calc.setPieces(0)
        XCTAssertEqual(calc.pieces, 1)
        calc.setPieces(25)
        XCTAssertEqual(calc.pieces, 24)
        calc.setPieces(7)
        XCTAssertEqual(calc.pieces, 7)
    }

    func testADiameterSetsItsSuggestedWeight() throws {
        var calc = DoughCalculator()
        calc.pick(diameter: 16)
        XCTAssertEqual(calc.diameter, 16)
        XCTAssertEqual(calc.pieceGrams, DoughStyles.suggestedPieceGrams(try style("neapolitan"), diameter: 16))
    }

    func testTypingAPieceWeightClearsTheDiameter() {
        var calc = DoughCalculator()
        XCTAssertEqual(calc.diameter, 12)
        calc.typePieceWeight("280", unit: .grams)
        XCTAssertNil(calc.diameter)
        XCTAssertEqual(calc.pieceGrams, 280)
    }

    func testATypedWeightThatIsNotAWeightLeavesTheLastGoodOne() {
        var calc = DoughCalculator()
        for junk in ["", "0", "-5", "abc", "nan"] {
            calc.typePieceWeight(junk, unit: .grams)
            XCTAssertEqual(calc.pieceGrams, 249, junk)
            XCTAssertEqual(calc.diameter, 12, junk)
        }
    }

    func testAWeightTypedInOuncesIsHeldInGrams() {
        var calc = DoughCalculator()
        calc.typePieceWeight("15", unit: .ounces)
        XCTAssertEqual(calc.pieceGrams, 15 * 28.349523125, accuracy: 1e-9)
        calc.typePieceWeight("14,5", unit: .ounces)
        XCTAssertEqual(calc.pieceGrams, 14.5 * 28.349523125, accuracy: 1e-9)
    }

    /// Yeast sits in the divisor: a new yeast moves flour and water a few
    /// grams, and the dough still weighs pieces x piece weight.
    func testTotalStaysFixedWhenYeastChanges() {
        var calc = DoughCalculator()
        calc.setPieces(6)
        calc.typePieceWeight("425", unit: .grams)
        let before = DoughFormula.rows(calc.input)
        calc.pick(yeastType: .fresh)
        calc.pick(fermentation: .overnight)
        let after = DoughFormula.rows(calc.input)
        XCTAssertEqual(before.reduce(0) { $0 + $1.grams }, 2550, accuracy: 1e-9)
        XCTAssertEqual(after.reduce(0) { $0 + $1.grams }, 2550, accuracy: 1e-9)
        XCTAssertLessThan(after[0].grams, before[0].grams)
    }

    func testAConvertedYeastShowsWholeInItsField() {
        XCTAssertEqual(DoughCalculator.fieldText(0.3 * 1.25 * 0.25), "0.09375")
        XCTAssertEqual(DoughCalculator.fieldText(62), "62")
        XCTAssertEqual(DoughCalculator.fieldText(2.8), "2.8")
    }

    // MARK: - The recipe weight unit

    /// Review focus and spec test 18: switching converts through grams, never
    /// relabels, and grams to ounces to grams is exact.
    func testRecipeWeightUnitConvertsThroughGrams() {
        var field = RecipeWeightField(grams: 425, unit: .grams)
        XCTAssertEqual(field.text, "425")

        field.switchUnit(to: .ounces)
        XCTAssertEqual(field.text, "14.99", "converted, not relabelled to 425 oz")
        XCTAssertEqual(field.grams, 425)

        field.switchUnit(to: .grams)
        XCTAssertEqual(field.text, "425")
        XCTAssertEqual(field.grams, 425, "exact: the grams were held, not re-read from 14.99")

        // Typed in ounces: the grams follow the typing.
        field.switchUnit(to: .ounces)
        field.typed("10")
        XCTAssertEqual(try XCTUnwrap(field.grams), 283.49523125, accuracy: 1e-9)
        field.switchUnit(to: .grams)
        XCTAssertEqual(field.text, "283.5")
    }

    func testAnUntouchedWeightSavesUnchanged() {
        var field = RecipeWeightField(grams: 2550, unit: .ounces)
        XCTAssertEqual(field.text, "89.95")
        field.typed("89.95")
        XCTAssertEqual(field.grams, 2550, "the same text is not an edit")
    }

    func testABlankOrZeroWeightIsNotWeighed() {
        var field = RecipeWeightField(grams: 0, unit: .grams)
        XCTAssertNil(field.grams)
        XCTAssertEqual(field.text, "")
        field.typed("500")
        XCTAssertEqual(field.grams, 500)
        field.typed("")
        XCTAssertNil(field.grams)
        field.typed("0")
        XCTAssertNil(field.grams)
        XCTAssertNil(RecipeWeightField(grams: .nan, unit: .grams).grams)
    }

    func testTheWeightUnitPreferenceIsGramsUnlessItSaysOunces() {
        let defaults = isolatedDefaults()
        XCTAssertEqual(DoughUnit.preferenceKey, "recipeWeightUnit")
        XCTAssertEqual(DoughUnit(preference: defaults.string(forKey: DoughUnit.preferenceKey)), .grams)
        defaults.set("oz", forKey: DoughUnit.preferenceKey)
        XCTAssertEqual(DoughUnit(preference: defaults.string(forKey: DoughUnit.preferenceKey)), .ounces)
        defaults.set("g", forKey: DoughUnit.preferenceKey)
        XCTAssertEqual(DoughUnit(preference: defaults.string(forKey: DoughUnit.preferenceKey)), .grams)
        defaults.set("stone", forKey: DoughUnit.preferenceKey)
        XCTAssertEqual(DoughUnit(preference: defaults.string(forKey: DoughUnit.preferenceKey)), .grams)
    }
}
