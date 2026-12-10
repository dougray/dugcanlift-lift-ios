import XCTest
import SwiftData
import LiftCore
@testable import Lift

/// What `food[].servings` means in a backup file (coach/BACKUP-FORMAT.md): the
/// figures beside it are for one serving, and a reader multiplies.
///
/// This app logs totals, so it writes one serving of them and keeps the typed
/// amount under `ext.ios`. Builds before that wrote the typed amount as
/// `servings` (140 for 140 g), which Android and the browser multiplied by. An
/// `ext.ios.food` record with no `quantity` is one of those files.
final class BackupServingsTests: XCTestCase {

    private let id = "5E4F1A2B-0000-4000-8000-000000000001"

    private func makeContext() -> ModelContext {
        ModelContext(LiftStore.makeContainer(inMemory: true))
    }

    private func defaults(_ name: String = #function) -> UserDefaults {
        let suite = UserDefaults(suiteName: name)!
        suite.removePersistentDomain(forName: name)
        addTeardownBlock { suite.removePersistentDomain(forName: name) }
        return suite
    }

    private func file(servings: Any, calories: Int = 230, ios: [String: Any]? = nil) throws -> Data {
        var root: [String: Any] = ["v": 1, "app": "lift", "data": ["food": [[
            "id": id, "name": "Greek yogurt", "servings": servings, "calories": calories,
            "proteinG": 20, "carbsG": 9, "fatG": 12, "fiberG": 1, "sugarG": 6, "sodiumMg": 80,
            "saturatedFatG": 3, "date": "2026-12-08", "loggedAt": 1_796_752_800_000, "meal": "BREAKFAST"
        ]]]]
        if let ios { root["ext"] = ["ios": ["food": [id: ios]]] }
        return try JSONSerialization.data(withJSONObject: root)
    }

    private func restored(_ data: Data) throws -> FoodEntry {
        let context = makeContext()
        XCTAssertTrue(BackupStore.restore(context: context, from: data, defaults: defaults()).ok)
        return try XCTUnwrap(try context.fetch(FetchDescriptor<FoodEntry>()).first)
    }

    func testAWeighedEntryIsWrittenAsOneServingOfItsTotals() throws {
        let context = makeContext()
        let entry = FoodEntry(foodRefID: "usda:1", name: "Greek yogurt", quantity: 140, servingUnit: "g",
                              amountGrams: 140,
                              nutrition: NutritionFacts(calories: 230, proteinG: 20, carbsG: 9, fatG: 12),
                              mealType: .breakfast)
        context.insert(entry)
        try context.save()

        let data = try BackupStore.build(context: context, defaults: defaults())
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let food = try XCTUnwrap(((root["data"] as? [String: Any])?["food"] as? [[String: Any]])?.first)
        XCTAssertEqual(food["servings"] as? Double, 1, "another build multiplies the totals by this")
        XCTAssertEqual(food["calories"] as? Int, 230)
        let ios = ((root["ext"] as? [String: Any])?["ios"] as? [String: Any])?["food"] as? [String: Any]
        XCTAssertEqual((ios?[entry.id.uuidString] as? [String: Any])?["quantity"] as? Double, 140)

        let back = try restored(data)
        XCTAssertEqual(back.quantity, 140)
        XCTAssertEqual(back.servingUnit, "g")
        XCTAssertEqual(back.nutrition.calories, 230)
    }

    func testAnotherBuildsEntryIsMultipliedByItsServings() throws {
        let entry = try restored(try file(servings: 2, calories: 110))
        XCTAssertEqual(entry.quantity, 2)
        XCTAssertEqual(entry.nutrition.calories, 220)
        XCTAssertEqual(entry.nutrition.proteinG, 40)
        XCTAssertEqual(entry.nutrition.carbsG, 18)
        XCTAssertEqual(entry.nutrition.fatG, 24)
        XCTAssertEqual(entry.nutrition.fiberG, 2)
        XCTAssertEqual(entry.nutrition.sugarG, 12)
        XCTAssertEqual(entry.nutrition.sodiumMg, 160)
        XCTAssertEqual(entry.nutrition.saturatedFatG, 6)
    }

    func testAnOlderIPhoneFileIsNotMultiplied() throws {
        let entry = try restored(try file(servings: 140, ios: ["servingUnit": "g", "foodRefID": "usda:1"]))
        XCTAssertEqual(entry.quantity, 140)
        XCTAssertEqual(entry.nutrition.calories, 230)
        XCTAssertEqual(entry.nutrition.sodiumMg, 80)
    }

    /// An iPhone entry doubled on Android or in the browser, then brought back.
    func testAnIPhoneEntryDoubledElsewhereComesBackDoubled() throws {
        let entry = try restored(try file(servings: 2, ios: ["servingUnit": "g", "foodRefID": "", "quantity": 140]))
        XCTAssertEqual(entry.quantity, 280)
        XCTAssertEqual(entry.nutrition.calories, 460)
    }

    /// The food a build from before this rule wrote, trimmed to `data.food` and
    /// its `ext.ios` record. LIFT Android and web pin the same bytes.
    func testTheFileAShippedBuildWroteRestoresItsOwnTotals() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-backup-servings", withExtension: "json"))
        let context = makeContext()
        XCTAssertTrue(BackupStore.restore(context: context, from: try Data(contentsOf: url), defaults: defaults()).ok)
        let food = try context.fetch(FetchDescriptor<FoodEntry>())
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: food.map { ($0.name, $0.nutrition.calories) }),
                       ["Greek yogurt": 230, "Chicken wrap": 640, "Banana": 105, "Cola": 150])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: food.map { ($0.name, $0.quantity) }),
                       ["Greek yogurt": 140, "Chicken wrap": 2, "Banana": 1, "Cola": 12])
    }

    func testServingsThatAreNotAPositiveNumberReadAsOne() throws {
        for junk in [0, -2, "lots"] as [Any] {
            let entry = try restored(try file(servings: junk))
            XCTAssertEqual(entry.quantity, 1, "\(junk)")
            XCTAssertEqual(entry.nutrition.calories, 230, "\(junk)")
        }
    }
}
