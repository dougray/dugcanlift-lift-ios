import XCTest
import CryptoKit
import SwiftData
import LiftCore
@testable import Lift

/// `Tests/Fixtures/dough-cases.json` is dugcanlift-kit's `data/dough-cases.json`,
/// copied byte for byte with its `.sha256`. Every Dough build is checked
/// against it; the kit checks the formula, and this checks what LIFT iPhone
/// does with it: the calculator's starting state and Save as recipe.
///
/// Never regenerate either file from Swift, and never re-write the checksum by
/// hand: copy both from the kit together.
@MainActor
final class DoughFixtureTests: XCTestCase {

    struct Fixture: Decodable {
        let cases: [Case]

        struct Case: Decodable {
            let id: String
            let style: String
            let pieces: Int
            let pieceGrams: Double
            let unit: String
            let yeastType: String
            let fermentation: String
            let percents: Percents?
            let expect: Expect
        }
        struct Percents: Decodable {
            let hydration, salt, oil, sugar, yeast: Double
        }
        struct Expect: Decodable {
            let rows: [Row]
            let recipe: Recipe
        }
        struct Row: Decodable {
            let name, amount, percent: String
        }
        struct Recipe: Decodable {
            let title: String
            let servings: Int
            let totalWeightGrams: Double
            let lines: [String]
            let steps: [String]
        }
    }

    static func fixtureData() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: DoughFixtureTests.self).url(forResource: "dough-cases", withExtension: "json"),
                                "Tests/Fixtures/dough-cases.json is the kit's fixture, copied verbatim")
        return try Data(contentsOf: url)
    }

    static func fixture() throws -> Fixture {
        try JSONDecoder().decode(Fixture.self, from: fixtureData())
    }

    static func input(_ c: Fixture.Case) throws -> DoughInput {
        DoughInput(
            style: try XCTUnwrap(DoughStyles.style(id: c.style), c.id),
            pieces: c.pieces,
            pieceGrams: c.pieceGrams,
            yeastType: try XCTUnwrap(DoughYeastType(rawValue: c.yeastType), c.id),
            fermentation: try XCTUnwrap(DoughFermentation(rawValue: c.fermentation), c.id),
            percents: c.percents.map {
                DoughPercents(hydration: $0.hydration, salt: $0.salt, oil: $0.oil, sugar: $0.sugar, yeast: $0.yeast)
            })
    }

    private func makeContext() -> ModelContext {
        ModelContext(LiftStore.makeContainer(inMemory: true))
    }

    // MARK: - The copy

    /// Hashes what the test bundle holds, so a fixture dropped from the target
    /// fails here rather than passing on a file nobody reads.
    func testFixtureChecksum() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "dough-cases", withExtension: "sha256"),
                                "dough-cases.sha256 is not in this build -- copy it from the kit beside the JSON")
        let pinned = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertNotNil(pinned.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression),
                        "dough-cases.sha256 should be one bare sha256 and nothing else")
        let actual = SHA256.hash(data: try Self.fixtureData()).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(actual, pinned, """
            Tests/Fixtures/dough-cases.json does not match dough-cases.sha256.
            Copy dugcanlift-kit/data/dough-cases.json AND data/dough-cases.sha256 over together.
            """)
    }

    // MARK: - Save as recipe

    /// Every case, saved through `DoughSave` into a real (in-memory) store:
    /// the title, servings, weight, lines and steps are the fixture's, and
    /// each line, read back by `IngredientParser` as the editor reads it,
    /// gives the grams the table shows.
    func testSaveAsRecipeCreatesTheFixtureRecipe() throws {
        let context = makeContext()
        let cases = try Self.fixture().cases
        XCTAssertGreaterThanOrEqual(cases.count, 14)

        for c in cases {
            let input = try Self.input(c)
            let unit = try XCTUnwrap(DoughUnit(rawValue: c.unit), c.id)
            let saved = try DoughSave.recipe(from: input, unit: unit, context: context)
            let expect = c.expect.recipe

            XCTAssertEqual(saved.name, expect.title, c.id)
            XCTAssertEqual(saved.servings, Double(expect.servings), c.id)
            XCTAssertEqual(try XCTUnwrap(saved.totalWeightGrams, c.id), expect.totalWeightGrams,
                           accuracy: 1e-9, c.id)
            XCTAssertEqual(saved.steps, expect.steps, c.id)
            XCTAssertNil(saved.nutritionPerServing, "\(c.id): no flour is assumed, so no macros")

            let ingredients = (saved.ingredients ?? []).sorted { $0.sortOrder < $1.sortOrder }
            XCTAssertEqual(ingredients.map(\.rawText), expect.lines, c.id)
            for (ingredient, line) in zip(ingredients, expect.lines) {
                let number = try XCTUnwrap(Double(line.split(separator: " ")[0]), "\(c.id): \(line)")
                XCTAssertEqual(ingredient.unit, "g", "\(c.id): \(line)")
                XCTAssertEqual(ingredient.qty, number, "\(c.id): \(line)")
                XCTAssertEqual(ingredient.grams, number, "\(c.id): \(line)")
            }

            // In grams, the saved weights are the table's own figures, digit
            // grouping aside: what the person read is what the recipe holds.
            if unit == .grams {
                let shown = c.expect.rows.compactMap { row -> Double? in
                    Double(row.amount.replacingOccurrences(of: ",", with: "")
                        .replacingOccurrences(of: " g", with: ""))
                }.filter { $0 > 0 }
                XCTAssertEqual(ingredients.compactMap(\.grams), shown, c.id)
            }
        }

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Recipe>()), cases.count)
    }

    /// `IngredientParser` takes no locale: it reads ASCII digits and "." only.
    /// What could break a German phone is the writing side -- a decimal comma
    /// or a grouping comma, which the parser refuses rather than misreads. A
    /// de_DE formatter would write exactly that, so the lines never come from
    /// one, and a saved recipe reads back the same on any phone.
    func testSavedLinesRoundTripInGerman() throws {
        let german = NumberFormatter()
        german.locale = Locale(identifier: "de_DE")
        german.numberStyle = .decimal
        german.maximumFractionDigits = 1
        XCTAssertEqual(german.string(from: 1545.4), "1.545,4", "the hazard: what de_DE would write")
        XCTAssertNil(IngredientParser.parse("1.545,4 g bread flour", sortOrder: 0).grams)

        let context = makeContext()
        for c in try Self.fixture().cases {
            let saved = try DoughSave.recipe(from: try Self.input(c), unit: .grams, context: context)
            for ingredient in saved.ingredients ?? [] {
                XCTAssertNotNil(ingredient.rawText.range(of: #"^[0-9]+(\.[0-9]+)? g "#, options: .regularExpression),
                                "\(c.id): \(ingredient.rawText) should be ASCII digits, a . decimal, then g")
                XCTAssertFalse(ingredient.rawText.contains(","), "\(c.id): \(ingredient.rawText)")
                // Re-read as the editor's Save re-reads an untouched line.
                let reread = IngredientParser.parse(ingredient.rawText, sortOrder: 0)
                XCTAssertEqual(reread.grams, ingredient.grams, "\(c.id): \(ingredient.rawText)")
            }
        }
    }

    /// The calculator starts at the fixture's Neapolitan-defaults case.
    func testTheCalculatorStartsAtNeapolitansDefaults() throws {
        let defaults = try XCTUnwrap(Self.fixture().cases.first { $0.id == "neapolitan-defaults" })
        XCTAssertEqual(DoughCalculator().input, try Self.input(defaults))
        XCTAssertEqual(DoughCalculator().diameter, 12)
    }
}
