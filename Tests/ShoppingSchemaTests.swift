import XCTest
import SwiftData
import LiftCore
@testable import Lift

/// V12 adds `AddedShoppingItem` and `ShoppingNote`. A store a V11 build wrote
/// must open under V12 with every row it held, and the two new tables empty.
@MainActor
final class ShoppingSchemaTests: XCTestCase {
    private var storeURL: URL!

    override func setUp() {
        storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("v11to12-\(UUID().uuidString).store")
    }
    override func tearDown() {
        for suffix in ["", "-shm", "-wal"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: storeURL.path + suffix))
        }
    }

    func testAStoreWrittenBeforeV12OpensWithEveryRow() throws {
        let start = Date(timeIntervalSince1970: 1_789_500_000)
        let foodID: UUID, recipeID: UUID, mealID: UUID, dayID: UUID, runID: UUID
        do {
            let v11 = try ModelContainer(for: Schema(versionedSchema: LiftSchemaV11.self),
                                         configurations: [ModelConfiguration(url: storeURL)])
            let context = ModelContext(v11)

            let food = FoodEntry(foodRefID: "manual", name: "Toast", quantity: 1, servingUnit: "serving",
                                 nutrition: NutritionFacts(calories: 90, proteinG: 3, carbsG: 15, fatG: 1),
                                 mealType: .breakfast, loggedAt: start)
            context.insert(food)

            let recipe = Recipe(name: "Salad", servings: 2)
            context.insert(recipe)
            for (index, line) in ["300 g spinach", "2 lemons"].enumerated() {
                let ingredient = IngredientParser.parse(line, sortOrder: index)
                ingredient.recipe = recipe
                context.insert(ingredient)
            }
            let meal = PlannedMeal(recipe: recipe, mealType: .dinner, plannedFor: start, servings: 3)
            context.insert(meal)
            context.insert(ShoppingListCheck(itemKey: "spinach"))

            let day = WorkoutDay(date: start, name: "Legs")
            context.insert(day)
            let exercise = ExerciseEntry(exerciseRefID: "squat", name: "Squat", orderIndex: 0)
            exercise.day = day
            context.insert(exercise)
            let set = SetEntry(orderIndex: 0, weightKg: 100, reps: 5)
            set.exercise = exercise
            context.insert(set)

            context.insert(BodyMeasurement(recordedAt: start, weightKg: 80))
            context.insert(RememberedFood(code: "36000291452", name: "Corn flakes",
                                          per100g: NutritionFacts(calories: 357, proteinG: 7, carbsG: 84, fatG: 0.4)))
            let run = OutdoorActivity(activityType: .run, startedAt: start)
            run.distanceMeters = 5012.5
            run.averageBpm = 141
            context.insert(run)

            try context.save()
            foodID = food.id; recipeID = recipe.id; mealID = meal.id; dayID = day.id; runID = run.id
        }

        let v12 = try ModelContainer(for: Schema(versionedSchema: LiftSchemaV12.self),
                                     migrationPlan: LiftMigrationPlan.self,
                                     configurations: [ModelConfiguration(url: storeURL)])
        let context = ModelContext(v12)

        XCTAssertEqual(try context.fetch(FetchDescriptor<FoodEntry>()).map(\.id), [foodID])
        let recipe = try XCTUnwrap(context.fetch(FetchDescriptor<Recipe>()).first)
        XCTAssertEqual(recipe.id, recipeID)
        XCTAssertEqual(recipe.ingredients?.count, 2)
        let meal = try XCTUnwrap(context.fetch(FetchDescriptor<PlannedMeal>()).first)
        XCTAssertEqual(meal.id, mealID)
        XCTAssertEqual(meal.servings, 3)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ShoppingListCheck>()).map(\.itemKey), ["spinach"])
        let day = try XCTUnwrap(context.fetch(FetchDescriptor<WorkoutDay>()).first)
        XCTAssertEqual(day.id, dayID)
        XCTAssertEqual(day.exercises.first?.sets.first?.weightKg, 100)
        XCTAssertEqual(try context.fetch(FetchDescriptor<BodyMeasurement>()).first?.weightKg, 80)
        XCTAssertEqual(try context.fetch(FetchDescriptor<RememberedFood>()).first?.name, "Corn flakes")
        let run = try XCTUnwrap(context.fetch(FetchDescriptor<OutdoorActivity>()).first)
        XCTAssertEqual(run.id, runID)
        XCTAssertEqual(run.averageBpm, 141)

        XCTAssertTrue(try context.fetch(FetchDescriptor<AddedShoppingItem>()).isEmpty)
        XCTAssertTrue(try context.fetch(FetchDescriptor<ShoppingNote>()).isEmpty)

        // And the new tables take rows in the migrated store.
        context.insert(AddedShoppingItem(text: "Birthday candles"))
        context.insert(ShoppingNote(itemKey: "spinach", text: "baby leaves"))
        try context.save()
        XCTAssertEqual(try context.fetch(FetchDescriptor<AddedShoppingItem>()).map(\.text), ["Birthday candles"])
        XCTAssertEqual(try context.fetch(FetchDescriptor<ShoppingNote>()).map(\.text), ["baby leaves"])
    }

    /// SwiftData names an entity by its class's simple name, so two `@Model`s
    /// of one name (LIFT's and a future LiftCore one) would build a schema
    /// that holds only one of them and fails at save. Every entity in the
    /// current schema has a name of its own.
    func testNoTwoEntitiesShareAName() {
        let names = LiftStore.schema.entities.map(\.name)
        XCTAssertEqual(names.count, Set(names).count, "\(names.sorted())")
        XCTAssertEqual(names.count, LiftSchemaV12.models.count)
        XCTAssertTrue(names.contains("AddedShoppingItem"))
        XCTAssertTrue(names.contains("ShoppingNote"))
    }
}
