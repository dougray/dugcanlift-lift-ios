import XCTest
import SwiftData
import LiftCore
@testable import Lift

/// V13 adds `TapeMeasurement` (LIFT superproject spec
/// `2026-12-02-train-from-alpha-progression-design.md`, item 25). A store a
/// V12 build wrote must open under V13 with every row it held, and the new
/// table empty and writable.
@MainActor
final class TapeSchemaTests: XCTestCase {
    private var storeURL: URL!

    override func setUp() {
        storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("v12to13-\(UUID().uuidString).store")
    }
    override func tearDown() {
        for suffix in ["", "-shm", "-wal"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: storeURL.path + suffix))
        }
    }

    func testAStoreWrittenByV12OpensUnderV13WithEveryRow() throws {
        let start = Date(timeIntervalSince1970: 1_796_000_000)
        let foodID: UUID, recipeID: UUID, mealID: UUID, dayID: UUID, runID: UUID
        let routineID: UUID, sessionID: UUID, itemID: UUID, measurementID: UUID
        do {
            let v12 = try ModelContainer(for: Schema(versionedSchema: LiftSchemaV12.self),
                                         configurations: [ModelConfiguration(url: storeURL)])
            let context = ModelContext(v12)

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
            let item = AddedShoppingItem(text: "Birthday candles")
            context.insert(item)
            context.insert(ShoppingNote(itemKey: "spinach", text: "baby leaves"))

            let day = WorkoutDay(date: start, name: "Legs")
            context.insert(day)
            let exercise = ExerciseEntry(exerciseRefID: "squat", name: "Squat", orderIndex: 0)
            exercise.day = day
            context.insert(exercise)
            let warmup = SetEntry(orderIndex: 0, weightKg: 40, reps: 10, isWarmup: true)
            warmup.exercise = exercise
            context.insert(warmup)
            let set = SetEntry(orderIndex: 1, weightKg: 100, reps: 5, rpe: 8, side: .left)
            set.exercise = exercise
            context.insert(set)

            let routine = Routine(name: "Push", folder: "PPL")
            context.insert(routine)
            let press = RoutineExercise(name: "Bench Press", equipment: "barbell", orderIndex: 0)
            press.routine = routine
            context.insert(press)
            let target = RoutinePrescribedSet(orderIndex: 0, targetWeightKg: 80, targetReps: 8)
            target.exercise = press
            context.insert(target)
            let session = ScheduledSession(routineID: routine.id, routineName: routine.name, scheduledFor: start, coachName: "Sam")
            context.insert(session)

            let measurement = BodyMeasurement(recordedAt: start, weightKg: 80, bodyFatPercent: 18)
            context.insert(measurement)
            context.insert(RememberedFood(code: "36000291452", name: "Corn flakes",
                                          per100g: NutritionFacts(calories: 357, proteinG: 7, carbsG: 84, fatG: 0.4)))
            let run = OutdoorActivity(activityType: .run, startedAt: start)
            run.distanceMeters = 5012.5
            run.averageBpm = 141
            context.insert(run)

            try context.save()
            foodID = food.id; recipeID = recipe.id; mealID = meal.id; dayID = day.id; runID = run.id
            routineID = routine.id; sessionID = session.id; itemID = item.id; measurementID = measurement.id
        }

        let v13 = try ModelContainer(for: Schema(versionedSchema: LiftSchemaV13.self),
                                     migrationPlan: LiftMigrationPlan.self,
                                     configurations: [ModelConfiguration(url: storeURL)])
        let context = ModelContext(v13)

        XCTAssertEqual(try context.fetch(FetchDescriptor<FoodEntry>()).map(\.id), [foodID])
        let recipe = try XCTUnwrap(context.fetch(FetchDescriptor<Recipe>()).first)
        XCTAssertEqual(recipe.id, recipeID)
        XCTAssertEqual(recipe.ingredients?.count, 2)
        let meal = try XCTUnwrap(context.fetch(FetchDescriptor<PlannedMeal>()).first)
        XCTAssertEqual(meal.id, mealID)
        XCTAssertEqual(meal.servings, 3)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ShoppingListCheck>()).map(\.itemKey), ["spinach"])
        XCTAssertEqual(try context.fetch(FetchDescriptor<AddedShoppingItem>()).map(\.id), [itemID])
        XCTAssertEqual(try context.fetch(FetchDescriptor<ShoppingNote>()).map(\.text), ["baby leaves"])

        let day = try XCTUnwrap(context.fetch(FetchDescriptor<WorkoutDay>()).first)
        XCTAssertEqual(day.id, dayID)
        let sets = try XCTUnwrap(day.exercises.first?.orderedSets)
        XCTAssertEqual(sets.map(\.weightKg), [40, 100])
        XCTAssertEqual(sets.map(\.isWarmup), [true, false])
        XCTAssertEqual(sets.last?.rpe, 8)
        XCTAssertEqual(sets.last?.side, .left)

        let routine = try XCTUnwrap(context.fetch(FetchDescriptor<Routine>()).first)
        XCTAssertEqual(routine.id, routineID)
        XCTAssertEqual(routine.folder, "PPL")
        XCTAssertEqual(routine.orderedExercises.first?.orderedSets.first?.targetReps, 8)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ScheduledSession>()).map(\.id), [sessionID])

        let measurement = try XCTUnwrap(context.fetch(FetchDescriptor<BodyMeasurement>()).first)
        XCTAssertEqual(measurement.id, measurementID)
        XCTAssertEqual(measurement.weightKg, 80)
        XCTAssertEqual(measurement.bodyFatPercent, 18)
        XCTAssertEqual(try context.fetch(FetchDescriptor<RememberedFood>()).first?.name, "Corn flakes")
        let run = try XCTUnwrap(context.fetch(FetchDescriptor<OutdoorActivity>()).first)
        XCTAssertEqual(run.id, runID)
        XCTAssertEqual(run.averageBpm, 141)

        XCTAssertTrue(try context.fetch(FetchDescriptor<TapeMeasurement>()).isEmpty)

        // And the new table takes rows in the migrated store.
        context.insert(TapeMeasurement(site: .waist, centimeters: 81.3, recordedAt: start))
        try context.save()
        let tape = try context.fetch(FetchDescriptor<TapeMeasurement>())
        XCTAssertEqual(tape.map(\.site), ["waist"])
        XCTAssertEqual(tape.first?.tapeSite, .waist)
        XCTAssertEqual(tape.first?.centimeters, 81.3)
    }

    func testTheCurrentSchemaHoldsTapeMeasurement() {
        let names = LiftStore.schema.entities.map(\.name)
        XCTAssertTrue(names.contains("TapeMeasurement"))
        XCTAssertEqual(names.count, Set(names).count, "\(names.sorted())")
    }
}
