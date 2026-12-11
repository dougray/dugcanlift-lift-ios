import XCTest
import SwiftData
import LiftCore
@testable import Lift

/// A drink from the bundled database (per 100 ml) is logged with no weight, and
/// its amount can be corrected: by volume, in the person's g / oz choice, with
/// every figure rescaled by new ÷ old. In a backup its volume is
/// `food[].amountMl`, milliliters always (BACKUP-FORMAT.md).
final class DrinkAmountTests: XCTestCase {

    private let cola = NutritionFacts(calories: 150, proteinG: 0, carbsG: 39, fatG: 0, fiberG: nil,
                                      sugarG: 39, sodiumMg: 45, saturatedFatG: 0)

    private func drink(_ quantity: Double, _ unit: String, calories: Double = 150) -> FoodEntry {
        FoodEntry(foodRefID: "barcode:49000000450", name: "Cola", brand: "Coca-Cola",
                  quantity: quantity, servingUnit: unit, amountGrams: nil,
                  nutrition: cola.scaled(by: calories / 150), mealType: .lunch)
    }

    private func makeContext() -> ModelContext { ModelContext(LiftStore.makeContainer(inMemory: true)) }

    private func defaults(_ name: String = #function) -> UserDefaults {
        let suite = UserDefaults(suiteName: name)!
        suite.removePersistentDomain(forName: name)
        addTeardownBlock { suite.removePersistentDomain(forName: name) }
        return suite
    }

    // MARK: What is a drink

    func testAVolumeUnitAndNoWeightIsADrink() {
        XCTAssertEqual(DrinkAmount.milliliters(of: drink(12, "fl oz")) ?? 0, 354.88235475, accuracy: 1e-6)
        XCTAssertEqual(DrinkAmount.milliliters(of: drink(500, "ml")), 500)
        XCTAssertEqual(DrinkAmount.milliliters(of: drink(2, " FL OZ ")) ?? 0, 59.147059125, accuracy: 1e-6)
        XCTAssertNil(DrinkAmount.milliliters(of: drink(12, "serving")))
        XCTAssertNil(DrinkAmount.milliliters(of: drink(12, "g")))
        XCTAssertNil(DrinkAmount.milliliters(of: drink(0, "ml")), "never zero")
        XCTAssertNil(DrinkAmount.milliliters(of: drink(-1, "ml")))
        XCTAssertNil(DrinkAmount.milliliters(of: drink(.nan, "ml")))
        let weighed = FoodEntry(foodRefID: "x", name: "Soup", quantity: 300, servingUnit: "ml", amountGrams: 300,
                                nutrition: cola, mealType: .lunch)
        XCTAssertNil(DrinkAmount.milliliters(of: weighed), "an entry with a weight is not a drink")
    }

    // MARK: Editing the amount

    func testEditingADrinkIsByVolumeInThePersonsUnit() {
        // Logged in fl oz, the g setting edits it in milliliters.
        var edit = FoodEntryEdit(entry: drink(12, "fl oz"), preferredUnit: .grams)
        XCTAssertEqual(edit.mode, .volume(AmountUnit.of(.grams, perMilliliter: true)))
        XCTAssertEqual(edit.amountUnitLabel, "ml")
        XCTAssertEqual(edit.amountText, "354.9")
        XCTAssertTrue(edit.canChangeAmount)
        XCTAssertEqual(edit.spokenAmountLabel, "Amount, milliliters")

        // Logged in ml, the oz setting edits it in fluid ounces.
        edit = FoodEntryEdit(entry: drink(355, "ml"), preferredUnit: .ounces)
        XCTAssertEqual(edit.amountUnitLabel, "fl oz")
        XCTAssertEqual(edit.amountText, "12")
        XCTAssertEqual(edit.spokenAmountLabel, "Amount, fluid ounces")
    }

    func testAnUntouchedDrinkSavesExactlyAsItWas() throws {
        let entry = drink(12, "fl oz")
        let edit = FoodEntryEdit(entry: entry, preferredUnit: .grams)
        let result = try XCTUnwrap(edit.result)
        XCTAssertEqual(result.quantity, 12, "354.9 ml on screen must not rewrite a 12 fl oz entry")
        XCTAssertEqual(result.servingUnit, "fl oz")
        XCTAssertNil(result.amountGrams)
        XCTAssertEqual(result.nutrition, entry.nutrition)
    }

    func testANewVolumeRescalesEveryFigureByNewOverOld() throws {
        let entry = drink(355, "ml")
        var edit = FoodEntryEdit(entry: entry, preferredUnit: .grams)
        edit.amountText = "710"
        var result = try XCTUnwrap(edit.result)
        XCTAssertEqual(result.quantity, 710)
        XCTAssertEqual(result.servingUnit, "ml")
        XCTAssertNil(result.amountGrams, "a drink is never given a weight")
        XCTAssertEqual(result.nutrition.calories, 300, accuracy: 1e-9)
        XCTAssertEqual(result.nutrition.carbsG, 78, accuracy: 1e-9)
        XCTAssertEqual(result.nutrition.sugarG ?? -1, 78, accuracy: 1e-9)
        XCTAssertEqual(result.nutrition.sodiumMg ?? -1, 90, accuracy: 1e-9)
        XCTAssertEqual(result.nutrition.saturatedFatG ?? -1, 0, accuracy: 1e-9)
        XCTAssertNil(result.nutrition.fiberG, "an unknown stays unknown")

        // The same ratio in the other unit: 12 fl oz, then 6 fl oz.
        edit = FoodEntryEdit(entry: drink(12, "fl oz"), preferredUnit: .ounces)
        edit.amountText = "6"
        result = try XCTUnwrap(edit.result)
        XCTAssertEqual(result.quantity, 6)
        XCTAssertEqual(result.servingUnit, "fl oz")
        XCTAssertEqual(result.nutrition.calories, 75, accuracy: 1e-9)

        // Typed in ml what was logged in fl oz: 6 fl oz is 177.44 ml.
        edit = FoodEntryEdit(entry: drink(12, "fl oz"), preferredUnit: .grams)
        edit.amountText = "177.441177375"
        XCTAssertEqual(try XCTUnwrap(edit.result).nutrition.calories, 75, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(edit.result).servingUnit, "ml")
    }

    func testABadVolumeIsNotSavable() {
        var edit = FoodEntryEdit(entry: drink(355, "ml"), preferredUnit: .grams)
        for junk in ["", "0", "-5", "lots"] {
            edit.amountText = junk
            XCTAssertNil(edit.result, junk.debugDescription)
            XCTAssertEqual(edit.problem, "Enter an amount above zero.")
        }
        edit.amountText = "1,5"
        XCTAssertEqual(edit.amount, 1.5, "a decimal pad's comma")
    }

    func testApplyingTheEditWritesTheEntryWithNoWeight() throws {
        let entry = drink(355, "ml")
        var edit = FoodEntryEdit(entry: entry, preferredUnit: .ounces)
        edit.amountText = "24"
        XCTAssertTrue(edit.apply(to: entry))
        XCTAssertEqual(entry.quantity, 24)
        XCTAssertEqual(entry.servingUnit, "fl oz")
        XCTAssertNil(entry.amountGrams)
        XCTAssertEqual(entry.nutrition.calories, 150 * (24 * 29.5735295625) / 355, accuracy: 1e-9)
        XCTAssertEqual(FoodEntryDisplay.amountText(for: entry, preferredUnit: .ounces), "24 fl oz")
        // And a second edit starts from the new volume.
        let again = FoodEntryEdit(entry: entry, preferredUnit: .grams)
        XCTAssertEqual(again.amountText, "709.8")
    }

    func testAWeighedFoodAndAServingAreEditedAsBefore() {
        let weighed = FoodEntry(foodRefID: "usda:1", name: "Yogurt", quantity: 140, servingUnit: "g",
                                amountGrams: 140, nutrition: cola, mealType: .lunch)
        XCTAssertEqual(FoodEntryEdit(entry: weighed, preferredUnit: .grams).mode, .weight(.grams))
        let serving = FoodEntry(foodRefID: "", name: "Wrap", quantity: 2, servingUnit: "serving",
                                nutrition: cola, mealType: .lunch)
        XCTAssertEqual(FoodEntryEdit(entry: serving, preferredUnit: .grams).mode, .servings)
    }

    // MARK: A backup says the volume

    private func exported(_ entries: [FoodEntry]) throws -> (food: [[String: Any]], ios: [String: Any], data: Data) {
        let context = makeContext()
        entries.forEach(context.insert)
        try context.save()
        let data = try BackupStore.build(context: context, defaults: defaults())
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let food = try XCTUnwrap((root["data"] as? [String: Any])?["food"] as? [[String: Any]])
        let ios = (((root["ext"] as? [String: Any])?["ios"] as? [String: Any])?["food"] as? [String: Any]) ?? [:]
        return (food, ios, data)
    }

    private func restore(_ data: Data) throws -> [FoodEntry] {
        let context = makeContext()
        XCTAssertTrue(BackupStore.restore(context: context, from: data, defaults: defaults()).ok)
        return try context.fetch(FetchDescriptor<FoodEntry>())
    }

    private let id = "5E4F1A2B-0000-4000-8000-0000000000D1"

    private func file(_ extra: [String: Any], ios: [String: Any]? = nil, servings: Any = 1) throws -> Data {
        var record: [String: Any] = [
            "id": id, "name": "Cola", "servings": servings, "calories": 150, "proteinG": 0, "carbsG": 39,
            "fatG": 0, "fiberG": 0, "sugarG": 39, "sodiumMg": 45, "date": "2026-12-11",
            "loggedAt": 1_797_000_000_000, "meal": "LUNCH"
        ]
        record.merge(extra) { _, new in new }
        var root: [String: Any] = ["v": 1, "app": "lift", "data": ["food": [record]]]
        if let ios { root["ext"] = ["ios": ["food": [id: ios]]] }
        return try JSONSerialization.data(withJSONObject: root)
    }

    func testADrinkIsWrittenWithItsVolumeInMilliliters() throws {
        let fluid = drink(12, "fl oz")
        let metric = drink(500, "ml")
        let out = try exported([fluid, metric])
        let byID = Dictionary(uniqueKeysWithValues: out.food.map { ($0["id"] as! String, $0) })
        let a = try XCTUnwrap(byID[fluid.id.uuidString])
        XCTAssertEqual(a["amountMl"] as? Double ?? 0, 354.88, accuracy: 1e-9, "fl oz is display; the file says ml")
        XCTAssertEqual(a["servings"] as? Double, 1)
        XCTAssertNil(a["amountGrams"], "never beside a weight")
        XCTAssertEqual(a["calories"] as? Int, 150, "the figures are the totals for that volume")
        XCTAssertEqual(byID[metric.id.uuidString]?["amountMl"] as? Double, 500)
        // This app's typed amount still travels under ext.ios.
        let extras = try XCTUnwrap(out.ios[fluid.id.uuidString] as? [String: Any])
        XCTAssertEqual(extras["quantity"] as? Double, 12)
        XCTAssertEqual(extras["servingUnit"] as? String, "fl oz")
    }

    func testNothingElseGetsAnAmountMl() throws {
        let weighed = FoodEntry(foodRefID: "usda:1", name: "Yogurt", quantity: 140, servingUnit: "g",
                                amountGrams: 140, nutrition: cola, mealType: .lunch)
        let serving = FoodEntry(foodRefID: "", name: "Wrap", quantity: 2, servingUnit: "serving",
                                nutrition: cola, mealType: .lunch)
        let both = FoodEntry(foodRefID: "x", name: "Soup", quantity: 300, servingUnit: "ml", amountGrams: 300,
                             nutrition: cola, mealType: .lunch)
        for record in try exported([weighed, serving, both]).food {
            XCTAssertFalse(record.keys.contains("amountMl"), "omitted, never 0 or null: \(record["name"] ?? "")")
        }
    }

    func testADrinkRoundTripsAsTheAmountItWasLoggedIn() throws {
        let out = try exported([drink(12, "fl oz"), drink(500, "ml")])
        let back = try restore(out.data)
        let byUnit = Dictionary(uniqueKeysWithValues: back.map { ($0.servingUnit, $0) })
        XCTAssertEqual(byUnit["fl oz"]?.quantity, 12)
        XCTAssertEqual(byUnit["ml"]?.quantity, 500)
        for entry in back {
            XCTAssertNil(entry.amountGrams)
            XCTAssertEqual(entry.nutrition.calories, 150)
            XCTAssertEqual(entry.foodRefID, "barcode:49000000450")
            XCTAssertNotNil(DrinkAmount.milliliters(of: entry), "still a drink, still editable")
        }
    }

    func testAnotherBuildsDrinkRestoresInMilliliters() throws {
        // No ext.ios record at all, as from Android or the browser.
        let entry = try XCTUnwrap(try restore(try file(["amountMl": 473])).first)
        XCTAssertEqual(entry.quantity, 473)
        XCTAssertEqual(entry.servingUnit, "ml")
        XCTAssertNil(entry.amountGrams)
        XCTAssertEqual(entry.nutrition.calories, 150)
        XCTAssertEqual(DrinkAmount.milliliters(of: entry), 473)
        // Figures are the totals for that volume: `servings` does not multiply them.
        let odd = try XCTUnwrap(try restore(try file(["amountMl": 473], servings: 2)).first)
        XCTAssertEqual(odd.nutrition.calories, 150)
        XCTAssertEqual(odd.quantity, 473)
    }

    func testAVolumeEditedElsewhereBeatsThisPhonesOlderCopy() throws {
        let ios: [String: Any] = ["servingUnit": "fl oz", "foodRefID": "barcode:49000000450", "quantity": 12]
        // Same pour to within rounding: this phone's own words are kept.
        var entry = try XCTUnwrap(try restore(try file(["amountMl": 355], ios: ios)).first)
        XCTAssertEqual(entry.quantity, 12)
        XCTAssertEqual(entry.servingUnit, "fl oz")
        // A different pour: the file's amountMl is the amount.
        entry = try XCTUnwrap(try restore(try file(["amountMl": 500], ios: ios)).first)
        XCTAssertEqual(entry.quantity, 500)
        XCTAssertEqual(entry.servingUnit, "ml")
        XCTAssertEqual(entry.foodRefID, "barcode:49000000450")
    }

    func testAnOlderFileWithNoAmountMlRestoresAsItAlwaysDid() throws {
        let ios: [String: Any] = ["servingUnit": "fl oz", "foodRefID": "barcode:49000000450", "quantity": 12]
        let entry = try XCTUnwrap(try restore(try file([:], ios: ios)).first)
        XCTAssertEqual(entry.quantity, 12)
        XCTAssertEqual(entry.servingUnit, "fl oz")
        XCTAssertEqual(entry.nutrition.calories, 150)
        XCTAssertNotNil(DrinkAmount.milliliters(of: entry), "a drink by its unit, with or without the field")
        // And an Android entry with neither field stays an ordinary serving.
        let plain = try XCTUnwrap(try restore(try file([:])).first)
        XCTAssertEqual(plain.servingUnit, "serving")
        XCTAssertNil(DrinkAmount.milliliters(of: plain))
    }

    func testAnAmountMlThatIsNotAPositiveNumberIsIgnored() throws {
        for junk in [0, -5, "lots", NSNull(), false] as [Any] {
            let entry = try XCTUnwrap(try restore(try file(["amountMl": junk])).first)
            XCTAssertEqual(entry.servingUnit, "serving", "\(junk)")
            XCTAssertEqual(entry.quantity, 1, "\(junk)")
        }
    }

    func testAWeightWinsOverAnAmountMl() throws {
        let entry = try XCTUnwrap(try restore(try file(["amountMl": 473, "amountGrams": 480],
                                                       ios: ["servingUnit": "g", "quantity": 480])).first)
        XCTAssertEqual(entry.amountGrams, 480)
        XCTAssertEqual(entry.servingUnit, "g")
        XCTAssertEqual(entry.quantity, 480)
        XCTAssertNil(DrinkAmount.milliliters(of: entry))
    }

    func testRestoredAmountKeepsAMatchingCopyAndOtherwiseTakesMilliliters() {
        XCTAssertTrue(DrinkAmount.restoredAmount(amountMl: 354.88, quantity: 12, servingUnit: "fl oz") == (12, "fl oz"))
        XCTAssertTrue(DrinkAmount.restoredAmount(amountMl: 355, quantity: 355, servingUnit: "ml") == (355, "ml"))
        XCTAssertTrue(DrinkAmount.restoredAmount(amountMl: 400, quantity: 12, servingUnit: "fl oz") == (400, "ml"))
        XCTAssertTrue(DrinkAmount.restoredAmount(amountMl: 400, quantity: 1, servingUnit: "serving") == (400, "ml"))
        XCTAssertTrue(DrinkAmount.restoredAmount(amountMl: 400, quantity: 0, servingUnit: "ml") == (400, "ml"))
    }
}
