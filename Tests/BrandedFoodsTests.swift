import XCTest
import SwiftData
import SQLite3
import LiftCore
@testable import Lift

/// Barcode lookup in USDA's branded foods (dugcanlift-kit data/README.md,
/// "Branded foods", format 1): remembered foods first, then the bundled
/// database, then "enter it once".
@MainActor
final class BrandedFoodsTests: XCTestCase {

    // Real products in the bundled release.
    private let dietCoke = "049000000450"
    private let pringles = "038000000836"

    private func makeContext() -> ModelContext { ModelContext(LiftStore.makeContainer(inMemory: true)) }
    private func code(_ raw: String) -> Barcode { try! Barcode.read(raw).get() }
    private func bundled() throws -> BrandedFoods { try XCTUnwrap(BrandedFoods.bundled) }

    private func temporaryFile() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("branded-\(UUID().uuidString).db")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// A small database in the real file's shape, written by hand here.
    private func sample(applicationID: Int = 0x4C494654, version: Int = 1) throws -> URL {
        let url = temporaryFile()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
        CREATE TABLE brands (id INTEGER PRIMARY KEY, name TEXT NOT NULL);
        CREATE TABLE products (code INTEGER PRIMARY KEY, name TEXT NOT NULL, brand INTEGER,
            kcal INTEGER NOT NULL, protein INTEGER NOT NULL, carbs INTEGER NOT NULL, fat INTEGER NOT NULL,
            fiber INTEGER, sugar INTEGER, satfat INTEGER, sodium INTEGER, serving INTEGER,
            ml INTEGER NOT NULL DEFAULT 0);
        INSERT INTO meta VALUES ('released','2026-10-29');
        INSERT INTO brands VALUES (1,'Acme');
        INSERT INTO products VALUES (36000291452,'Corn flakes',1,3571,75,840,4,30,NULL,NULL,7290,300,0);
        INSERT INTO products VALUES (4006381333931,'Cola',NULL,420,0,106,0,NULL,106,0,40,3550,1);
        PRAGMA application_id = \(applicationID);
        PRAGMA user_version = \(version);
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        return url
    }

    // MARK: Reading the file

    func testEverySpellingFindsTheOneRowInTenthsWithUnknownLeftUnknown() throws {
        let foods = try XCTUnwrap(BrandedFoods(url: sample()))
        for raw in ["036000291452", "0036000291452", "00036000291452"] {
            XCTAssertEqual(foods.find(code(raw))?.name, "Corn flakes", raw)
        }
        let flakes = try XCTUnwrap(foods.find(code("036000291452")))
        XCTAssertEqual(flakes.brand, "Acme")
        XCTAssertEqual(flakes.per100, NutritionFacts(calories: 357.1, proteinG: 7.5, carbsG: 84, fatG: 0.4,
                                                     fiberG: 3, sugarG: nil, sodiumMg: 729, saturatedFatG: nil))
        XCTAssertEqual(flakes.serving, 30)
        XCTAssertFalse(flakes.perMilliliter)
        XCTAssertEqual(foods.released, "2026-10-29")

        let cola = try XCTUnwrap(foods.find(code("4006381333931")))
        XCTAssertTrue(cola.perMilliliter)
        XCTAssertNil(cola.brand)
        XCTAssertNil(cola.per100.fiberG, "NULL is unknown, never zero")
        XCTAssertEqual(cola.per100.saturatedFatG, 0, "a listed zero is a zero")
        XCTAssertNil(foods.find(code("73513537")))
    }

    func testAFileThatIsNotThisDatabaseIsRefused() throws {
        XCTAssertNil(BrandedFoods(url: try sample(applicationID: 7)))
        XCTAssertNil(BrandedFoods(url: try sample(version: 2)))
        let junk = temporaryFile()
        try Data("not a database".utf8).write(to: junk)
        XCTAssertNil(BrandedFoods(url: junk))
        let missing = temporaryFile()
        XCTAssertNil(BrandedFoods(url: missing))
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path), "read-only: nothing is created")
    }

    func testAMissingOrDamagedDatabaseFallsThroughToEnterItOnce() throws {
        let context = makeContext()
        let unknown = BarcodeLookup.Outcome.unknown(code("036000291452"))
        XCTAssertEqual(BarcodeLookup.look(up: "036000291452", symbology: nil, in: context, branded: nil), unknown)

        // The header and schema of a real file, with everything after cut off.
        let whole = try Data(contentsOf: try XCTUnwrap(Bundle.main.url(forResource: "branded-foods", withExtension: "db")),
                             options: .mappedIfSafe)
        let cut = temporaryFile()
        try whole.prefix(64 * 1024).write(to: cut)
        let damaged = BrandedFoods(url: cut)
        XCTAssertEqual(BarcodeLookup.look(up: pringles, symbology: nil, in: context, branded: damaged),
                       .unknown(code(pringles)))
    }

    // MARK: The bundled file

    func testEverySpellingOfARealProductIsOneRow() throws {
        let foods = try bundled()
        let spellings = [pringles, "0038000000836", "00038000000836", "0 38000-00083 6"]
        let found = spellings.map { foods.find(code($0)) }
        let first = try XCTUnwrap(found[0])
        XCTAssertEqual(first.name, "Pringles Crisps Snack Stacks Original .67oz")
        XCTAssertEqual(first.brand, "Pringles")
        XCTAssertEqual(first.per100.calories, 526)
        XCTAssertEqual(first.per100.proteinG, 5.3)
        XCTAssertEqual(first.serving, 19)
        XCTAssertTrue(found.allSatisfy { $0 == first })
    }

    func testADrinkReadsPer100Milliliters() throws {
        let cola = try XCTUnwrap(bundled().find(code(dietCoke)))
        XCTAssertTrue(cola.perMilliliter)
        XCTAssertEqual(cola.per100.calories, 0)
        XCTAssertNil(cola.per100.fiberG)
        XCTAssertEqual(cola.serving, 591)
    }

    // MARK: The order of answers

    func testARememberedFoodBeatsTheBundle() {
        let context = makeContext()
        guard case .branded = BarcodeLookup.look(up: pringles, symbology: nil, in: context) else {
            return XCTFail("not found in the bundle")
        }
        RememberedFoods.remember(code: "38000000836", name: "My crisps",
                                 per100g: NutritionFacts(calories: 500, proteinG: 5, carbsG: 50, fatG: 30),
                                 in: context)
        guard case .remembered(let food) = BarcodeLookup.look(up: pringles, symbology: nil, in: context) else {
            return XCTFail("the person's own answer must win")
        }
        XCTAssertEqual(food.name, "My crisps")
        XCTAssertEqual(food.sourceLine, "A food you entered.")
    }

    func testABadCheckDigitNeverReachesTheBundle() {
        XCTAssertEqual(BarcodeLookup.look(up: "049000000451", symbology: nil, in: makeContext()), .didNotScanCleanly)
    }

    func testACodeNothingKnowsIsStillUnknown() {
        XCTAssertEqual(BarcodeLookup.look(up: "036000291452", symbology: nil, in: makeContext()),
                       .unknown(code("036000291452")))
    }

    // MARK: What the person sees

    func testTheSourceLineNamesTheReleasesMonthInTheReadersLocale() throws {
        XCTAssertEqual(BrandedFoodWords.sourceLine(released: "2026-10-29", locale: Locale(identifier: "en_US")),
                       "USDA branded foods, October 2026")
        XCTAssertEqual(BrandedFoodWords.monthAndYear("2026-10-29", locale: Locale(identifier: "es_US")),
                       "octubre de 2026")
        XCTAssertEqual(BrandedFoodWords.monthAndYear("soon", locale: Locale(identifier: "en_US")), "soon")
        let spanish = try XCTUnwrap(Bundle.main.path(forResource: "es", ofType: "lproj").flatMap(Bundle.init(path:)))
        XCTAssertEqual(spanish.localizedString(forKey: "USDA branded foods, %@", value: nil, table: nil),
                       "Alimentos de marca del USDA, %@")
        XCTAssertEqual(spanish.localizedString(forKey: "Barcodes", value: nil, table: nil), "Códigos de barras")
    }

    private func food(_ raw: String) throws -> LoggableFood {
        guard case .branded(let food) = BarcodeLookup.look(up: raw, symbology: nil, in: makeContext()) else {
            throw XCTSkip("\(raw) is not in the bundle")
        }
        return food
    }

    func testABundledFoodIsAskedForByWeightAndStartsAtItsServing() throws {
        let crisps = try food(pringles)
        XCTAssertEqual(crisps.id, "barcode:38000000836")
        XCTAssertNil(crisps.rememberedCode)
        XCTAssertEqual(crisps.sourceLine, "USDA branded foods, October 2026")
        XCTAssertTrue(crisps.canCorrect)
        XCTAssertEqual(crisps.amountUnit(.grams).abbreviation, "g")
        XCTAssertEqual(crisps.startingAmountText(.grams), "19")
        XCTAssertEqual(crisps.startingAmountText(.ounces), "0.7")
        // Left as it started, it is the serving exactly, not the rounded text.
        XCTAssertEqual(crisps.amount(typed: "0.7", unit: .ounces), 19)
        XCTAssertEqual(try XCTUnwrap(crisps.amount(typed: "1", unit: .ounces)), 28.3495, accuracy: 1e-9)
        XCTAssertNil(crisps.amount(typed: "", unit: .grams))
        XCTAssertNil(crisps.amount(typed: "0", unit: .grams))

        let entry = try XCTUnwrap(crisps.makeEntry(typed: "38", unit: .grams, meal: .snack))
        XCTAssertEqual(entry.foodRefID, "barcode:38000000836")
        XCTAssertEqual(entry.brand, "Pringles")
        XCTAssertEqual(entry.amountGrams, 38)
        XCTAssertEqual(entry.quantity, 38)
        XCTAssertEqual(entry.servingUnit, "g")
        XCTAssertEqual(entry.nutrition.calories, 199.88, accuracy: 1e-6)
    }

    func testADrinkIsAskedForByVolumeAndNeverStoresAWeight() throws {
        let cola = try food(dietCoke)
        XCTAssertTrue(cola.perMilliliter)
        XCTAssertFalse(cola.canCorrect, "a remembered food is per 100 g")
        XCTAssertEqual(cola.amountUnit(.grams).abbreviation, "ml")
        XCTAssertEqual(cola.amountUnit(.ounces).abbreviation, "fl oz")
        XCTAssertEqual(cola.startingAmountText(.grams), "591")
        XCTAssertEqual(try XCTUnwrap(cola.amount(typed: "12", unit: .ounces)), 354.882354750, accuracy: 1e-6)

        let entry = try XCTUnwrap(cola.makeEntry(typed: "12", unit: .ounces, meal: .lunch))
        XCTAssertNil(entry.amountGrams)
        XCTAssertNil(entry.servingGrams)
        XCTAssertEqual(entry.quantity, 12)
        XCTAssertEqual(entry.servingUnit, "fl oz")
        XCTAssertNil(entry.nutrition.fiberG)
        XCTAssertEqual(FoodEntryDisplay.amountText(for: entry, preferredUnit: .grams), "12 fl oz")

        // The launch-time gram backfill has nothing to make a weight from.
        let context = makeContext()
        context.insert(entry)
        FoodEntryGramMigration.run(context: context)
        XCTAssertNil(entry.amountGrams)
        // And editing it is by volume, in the g / oz setting's unit (see
        // DrinkAmountTests), still with no weight.
        var edit = FoodEntryEdit(entry: entry, preferredUnit: .ounces)
        XCTAssertEqual(edit.amountUnitLabel, "fl oz")
        edit.amountText = "6"
        XCTAssertNil(edit.result?.amountGrams)
        XCTAssertEqual(edit.result?.quantity, 6)
        XCTAssertEqual(FoodEntryEdit(entry: entry, preferredUnit: .grams).amountUnitLabel, "ml")
    }

    // MARK: Correcting a product

    func testCorrectingAProductRemembersItWithItsBrandAndServing() throws {
        let crisps = try food(pringles)
        var edit = FoodEntryEdit(rememberingNamed: crisps.name, per100g: crisps.per100g, preferredUnit: .grams)
        XCTAssertTrue(edit.editsRememberedFoodOnly)
        XCTAssertNil(edit.makeEntry(), "changing what is remembered logs nothing")
        XCTAssertEqual(edit.name, crisps.name)
        XCTAssertEqual(edit.text(for: .calories), "526")
        XCTAssertEqual(edit.text(for: .protein), "5.3")
        edit.setText("540", for: .calories)

        let context = makeContext()
        RememberedFoods.remember(code: "38000000836", name: edit.name, brand: crisps.brand,
                                 per100g: try XCTUnwrap(edit.per100g), servingGrams: crisps.serving, in: context)
        let kept = try XCTUnwrap(RememberedFoods.find(code: "38000000836", in: context))
        XCTAssertEqual(kept.brand, "Pringles")
        XCTAssertEqual(kept.servingGrams, 19)
        XCTAssertEqual(kept.per100g.calories, 540)
        // A later correction that says nothing about either keeps both.
        RememberedFoods.remember(code: "38000000836", name: "Crisps", per100g: kept.per100g, in: context)
        XCTAssertEqual(kept.brand, "Pringles")
        XCTAssertEqual(kept.servingGrams, 19)
        XCTAssertEqual(LoggableFood(remembered: kept).startingAmountText(.grams), "19")
    }

    // MARK: The other places a code is looked up

    func testShoppingScanNamesABundledProduct() {
        let context = makeContext()
        let outcome = BarcodeLookup.look(up: pringles, symbology: nil, in: context)
        XCTAssertEqual(ShoppingScan.result(for: outcome),
                       .add("Pringles Crisps Snack Stacks Original .67oz, Pringles"))
    }

    func testABundledRefResolvesByWeightAndADrinkDoesNot() throws {
        let foods = try bundled()
        let crisps = try XCTUnwrap(FoodRefResolver.brandedNutrition(for: "barcode:38000000836", grams: 50, foods: foods))
        XCTAssertEqual(crisps.nutrition.calories, 263, accuracy: 1e-9)
        XCTAssertNil(FoodRefResolver.brandedNutrition(for: "barcode:49000000450", grams: 50, foods: foods))
        XCTAssertNil(FoodRefResolver.brandedNutrition(for: "usda:174608", grams: 50, foods: foods))
        XCTAssertNil(FoodRefResolver.brandedNutrition(for: "barcode:38000000836", grams: 50, foods: nil))
    }

    func testTheWatchIsNotOfferedADrinkItCouldOnlyWeigh() throws {
        let drink = try XCTUnwrap(food(dietCoke).makeEntry(typed: "355", unit: .grams, meal: .lunch))
        let crisps = try XCTUnwrap(food(pringles).makeEntry(typed: "19", unit: .grams, meal: .snack))
        let snapshot = WatchSyncReceiver.makeSnapshot(from: [drink, crisps])
        XCTAssertEqual(snapshot.items.map(\.foodRefID), ["barcode:38000000836"])
    }
}
