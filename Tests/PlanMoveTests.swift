import XCTest
import SwiftData
import UniformTypeIdentifiers
import LiftCore
@testable import Lift

/// Moving a planned meal (LIFT superproject
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`,
/// section 20, and "Behavior to pin in tests" 6 and 7).
@MainActor
final class PlanMoveTests: XCTestCase {

    private func makeContext() -> ModelContext { ModelContext(LiftStore.makeContainer(inMemory: true)) }

    private let calendar = Calendar.current
    private var today: Date { calendar.startOfDay(for: .now) }
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }
    private func noon(_ date: Date) -> Date { calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date)! }

    private func plan(_ name: String = "Turkey chili", on date: Date, _ type: MealType, servings: Double = 1.5,
                      grams: Double? = nil, in context: ModelContext) -> PlannedMeal {
        let recipe = Recipe(name: name, servings: 4,
                            nutritionPerServing: NutritionFacts(calories: 500, proteinG: 40, carbsG: 50, fatG: 15))
        recipe.totalWeightGrams = 1200
        context.insert(recipe)
        let meal = PlannedMeal(recipe: recipe, mealType: type, plannedFor: noon(date), servings: servings,
                               amountGrams: grams)
        context.insert(meal)
        try? context.save()
        return meal
    }

    func testMoveChangesOnlyDayAndMeal() throws {
        let context = makeContext()
        let meal = plan(on: day(0), .lunch, grams: 350, in: context)
        let before = (id: meal.id, recipe: meal.recipeID, servings: meal.servings, grams: meal.amountGrams,
                      name: meal.recipeName, snapshot: meal.snapshotNutrition,
                      perGram: meal.snapshotNutritionPerGram, logged: meal.loggedFoodEntryID)

        XCTAssertTrue(PlanMove.move(meal, to: day(2), mealType: .dinner))
        try context.save()

        XCTAssertEqual(meal.mealType, .dinner)
        XCTAssertEqual(meal.dayKey, DayKey.make(from: day(2)))
        XCTAssertEqual(meal.plannedFor, noon(day(2)), "noon of the new day, as add plans one")
        XCTAssertEqual(DayKey.make(from: meal.plannedFor), meal.dayKey, "dayKey and plannedFor move together")
        XCTAssertEqual(meal.id, before.id)
        XCTAssertEqual(meal.recipeID, before.recipe)
        XCTAssertEqual(meal.servings, before.servings)
        XCTAssertEqual(meal.amountGrams, before.grams)
        XCTAssertEqual(meal.recipeName, before.name)
        XCTAssertEqual(meal.snapshotNutrition, before.snapshot)
        XCTAssertEqual(meal.snapshotNutritionPerGram, before.perGram)
        XCTAssertEqual(meal.loggedFoodEntryID, before.logged)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlannedMeal>()), 1, "moved, not copied")
    }

    func testMoveToItsOwnSlotIsANoOp() {
        let context = makeContext()
        let meal = plan(on: day(1), .dinner, in: context)
        let plannedFor = meal.plannedFor
        XCTAssertTrue(PlanMove.isOwnSlot(meal, day: day(1), mealType: .dinner))
        XCTAssertFalse(PlanMove.move(meal, to: day(1), mealType: .dinner))
        XCTAssertEqual(meal.plannedFor, plannedFor)
        XCTAssertEqual(meal.mealType, .dinner)
    }

    func testALoggedMealCannotMove() throws {
        let context = makeContext()
        let meal = plan(on: day(0), .breakfast, in: context)
        meal.loggedFoodEntryID = UUID()
        XCTAssertFalse(PlanMove.canMove(meal), "no Move control and no drag on a logged meal")
        XCTAssertFalse(PlanMove.move(meal, to: day(3), mealType: .lunch))
        XCTAssertEqual(meal.dayKey, DayKey.make(from: day(0)))
        XCTAssertEqual(meal.mealType, .breakfast)
    }

    func testDroppingOnAnOccupiedSlotAddsBeside() throws {
        let context = makeContext()
        let there = plan("Overnight oats", on: day(1), .dinner, in: context)
        let moved = plan(on: day(0), .lunch, in: context)
        XCTAssertTrue(PlanMove.move(moved, to: day(1), mealType: .dinner))
        try context.save()
        let dinner = try context.fetch(FetchDescriptor<PlannedMeal>())
            .filter { $0.dayKey == DayKey.make(from: day(1)) && $0.mealType == .dinner }
        XCTAssertEqual(Set(dinner.map(\.id)), [there.id, moved.id], "nothing swapped or replaced")
    }

    /// The Move sheet alone moves a meal: no drag anywhere. It starts on the
    /// meal's own day and meal, offers Move only once one changes, and its
    /// choice goes through the same `PlanMove` a drop does.
    func testMoveWithoutDragging() throws {
        let context = makeContext()
        let meal = plan(on: day(0), .lunch, in: context)
        var choice = PlanMoveChoice(dayKey: meal.dayKey, mealType: meal.mealType)
        XCTAssertFalse(choice.canMove, "Move is off until the day or meal changes")
        choice.mealType = .dinner
        XCTAssertTrue(choice.canMove)
        choice.mealType = .lunch
        XCTAssertFalse(choice.canMove)
        choice.dayKey = DayKey.make(from: day(4))
        XCTAssertTrue(choice.canMove)

        let week = (0..<7).map(day)
        let target = try XCTUnwrap(week.first { DayKey.make(from: $0) == choice.dayKey })
        XCTAssertTrue(PlanMove.move(meal, to: target, mealType: choice.mealType))
        XCTAssertEqual(meal.dayKey, DayKey.make(from: day(4)))
        XCTAssertEqual(PlanMoveChoice.title("Turkey chili"), "Move Turkey chili")
    }

    func testTheAnnouncement() {
        XCTAssertEqual(PlanMove.announcement("Turkey chili", dayLabel: "Tuesday", mealType: .dinner),
                       "Moved Turkey chili to Tuesday, dinner.")
    }

    /// The drag carries the meal's id and nothing else.
    func testTheDragCarriesOnlyTheId() throws {
        let id = UUID()
        let data = try JSONEncoder().encode(PlannedMealDrag(id: id))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Array(object.keys), ["id"])
        XCTAssertEqual(UTType.liftPlannedMeal.identifier, "com.dugcanlift.lift.planned-meal")
    }
}
