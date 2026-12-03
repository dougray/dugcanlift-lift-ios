import XCTest
import SwiftData
import LiftCore
@testable import Lift

/// Fill my week's review (LIFT superproject
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`,
/// section 19, and "Behavior to pin in tests" 2 and 3): nothing is booked until
/// Add, and each day reads as day totals will once it is.
@MainActor
final class FillWeekReviewTests: XCTestCase {

    private func makeContext() -> ModelContext { ModelContext(LiftStore.makeContainer(inMemory: true)) }

    private let calendar = Calendar.current
    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: .now))!
    }
    private var week: [String] { (0..<7).map { DayKey.make(from: day($0)) } }
    private let goal = PlanDayTotals.Figures(calories: 1800, proteinG: 150, carbsG: 180, fatG: 60)

    private struct Library {
        let oats, bowl, chili, salad, stew: Recipe
        var all: [Recipe] { [oats, bowl, chili, salad, stew] }
        var byID: [UUID: Recipe] { Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) }) }
    }

    private func library(in context: ModelContext) -> Library {
        func make(_ name: String, _ kcal: Double, _ p: Double, _ c: Double, _ f: Double) -> Recipe {
            let recipe = Recipe(name: name, servings: 4,
                                nutritionPerServing: NutritionFacts(calories: kcal, proteinG: p, carbsG: c, fatG: f))
            recipe.totalWeightGrams = 1600
            context.insert(recipe)
            return recipe
        }
        let lib = Library(oats: make("Overnight oats", 420, 25, 60, 10),
                          bowl: make("Chicken burrito bowl", 650, 50, 70, 18),
                          chili: make("Turkey chili", 560, 45, 40, 22),
                          salad: make("Tuna salad", 380, 35, 12, 20),
                          stew: Recipe(name: "Mystery stew"))
        context.insert(lib.stew)
        try? context.save()
        return lib
    }

    private func planned(in context: ModelContext) -> [PlannedMeal] {
        (try? context.fetch(FetchDescriptor<PlannedMeal>(sortBy: [SortDescriptor(\.plannedFor)]))) ?? []
    }

    private func makeReview(_ lib: Library, slots: [String] = ["breakfast", "lunch", "dinner"],
                        in context: ModelContext) -> FillWeekReview {
        let request = FillWeekInput.request(today: week[0], days: week, slots: slots, goal: goal, chip: nil,
                                            recipes: lib.all, tags: [:], planned: planned(in: context))
        return FillWeekReview(result: FillWeek.suggest(request), recipes: lib.all)
    }

    func testFillBooksNothingUntilAdd() throws {
        let context = makeContext()
        let lib = library(in: context)
        var review = makeReview(lib, in: context)
        XCTAssertFalse(review.suggestions.isEmpty)
        XCTAssertEqual(planned(in: context).count, 0, "Suggest books nothing")

        // Edits book nothing either.
        let first = try XCTUnwrap(review.suggestions.first)
        review.setServings(3, for: first.id)
        review.remove(try XCTUnwrap(review.suggestions.last).id)
        review.replace(review.suggestions[1].id, with: lib.salad, servings: 1, amountGrams: 300)
        XCTAssertEqual(planned(in: context).count, 0, "editing the review books nothing")
        // Back and Cancel drop the review without booking: there is nothing to
        // undo, because nothing above wrote to the store.

        let count = review.suggestions.count
        XCTAssertEqual(review.addTitle, FillWeekWords.add(count))
        let booked = review.book(recipes: lib.byID, in: context)
        XCTAssertEqual(booked.count, count)
        XCTAssertEqual(planned(in: context).count, count, "Add books every suggestion left, in one save")

        let three = try XCTUnwrap(planned(in: context).first { $0.id == booked[0].id })
        XCTAssertEqual(three.servings, 3)
        let grams = try XCTUnwrap(planned(in: context).first { $0.id == booked[1].id })
        XCTAssertEqual(grams.recipeID, lib.salad.id)
        XCTAssertEqual(grams.amountGrams, 300)
        for meal in planned(in: context) {
            XCTAssertEqual(DayKey.make(from: meal.plannedFor), meal.dayKey)
            XCTAssertEqual(calendar.component(.hour, from: meal.plannedFor), 12, "noon, as add plans one")
        }
    }

    func testReviewLinesAreDayTotalsOfPlannedPlusSuggested() throws {
        let context = makeContext()
        let lib = library(in: context)
        let breakfast = PlannedMeal(recipe: lib.oats, mealType: .breakfast,
                                    plannedFor: calendar.date(byAdding: .hour, value: 12, to: day(1))!, servings: 1.5)
        context.insert(breakfast)
        try context.save()

        var review = makeReview(lib, in: context)
        XCTAssertTrue(review.dayKeys.contains(week[1]))
        XCTAssertFalse(review.suggestions(on: week[1]).contains { $0.mealType == .breakfast },
                       "only empty meals are filled")
        // Edit a suggestion, so the lines are of the review as it stands.
        let dinner = try XCTUnwrap(review.suggestions(on: week[1]).first { $0.mealType == .dinner })
        review.setServings(2, for: dinner.id)
        let lunch = try XCTUnwrap(review.suggestions(on: week[1]).first { $0.mealType == .lunch })
        review.replace(lunch.id, with: lib.salad, servings: 1, amountGrams: 250)

        let before = review.dayKeys.map {
            review.lines(dayKey: $0, planned: planned(in: context), recipes: lib.byID, goal: goal)
        }
        XCTAssertFalse(before[0].isEmpty)
        review.book(recipes: lib.byID, in: context)
        let after = review.dayKeys.map { PlanDayLines.lines(planned(in: context), dayKey: $0, goal: goal) }
        XCTAssertEqual(before, after, "what the review said is what the plan says")
    }

    func testRemovingTheLastSuggestionHidesAdd() throws {
        let context = makeContext()
        let lib = library(in: context)
        var review = makeReview(lib, slots: ["dinner"], in: context)
        let days = review.dayKeys
        for suggestion in review.suggestions { review.remove(suggestion.id) }
        XCTAssertNil(review.addTitle, "with nothing left, the add button is hidden")
        XCTAssertEqual(review.dayKeys, days, "a day stays, so its lines still say where it stands")
        XCTAssertEqual(review.book(recipes: lib.byID, in: context).count, 0)
        XCTAssertEqual(planned(in: context).count, 0)
    }

    func testTheReviewNeverPicksARecipeWithoutMacros() {
        let context = makeContext()
        let lib = library(in: context)
        let review = makeReview(lib, slots: ["breakfast", "lunch", "dinner", "snack"], in: context)
        XCTAssertFalse(review.suggestions.contains { $0.recipeID == lib.stew.id })
        XCTAssertTrue(review.summary.contains("1 recipe has no macros, so it was not used."))
    }

    /// A suggestion's figures are what the booked meal will scale: per serving,
    /// or per gram once Change gave grams. A recipe without macros is nil,
    /// never zero.
    func testSuggestionFigures() {
        let context = makeContext()
        let lib = library(in: context)
        var suggestion = FillWeekReview.Suggestion(id: UUID(), dayKey: week[0], mealType: .dinner,
                                                   recipeID: lib.chili.id, recipeName: lib.chili.name,
                                                   servings: 1.5, amountGrams: nil)
        XCTAssertEqual(FillWeekReview.figures(of: suggestion, recipe: lib.chili),
                       PlanDayTotals.Figures(calories: 840, proteinG: 67.5, carbsG: 60, fatG: 33))
        suggestion.amountGrams = 200   // 1600 g makes 4 servings: 200 g is half a serving
        XCTAssertEqual(FillWeekReview.figures(of: suggestion, recipe: lib.chili),
                       PlanDayTotals.Figures(calories: 280, proteinG: 22.5, carbsG: 20, fatG: 11))
        XCTAssertNil(FillWeekReview.figures(of: suggestion, recipe: lib.stew))
    }
}
