import XCTest
import SwiftData
import LiftCore
import LiftSync
@testable import Lift

/// The shopping list on the Apple Watch, phone side (LIFT superproject,
/// `docs/superpowers/plans/2026-11-12-recime-4-watch-shopping-list.md`, Task 2,
/// with the execution plan's W1-W4): what is sent, when, and what a tick
/// from the watch does.
@MainActor
final class ShoppingWatchSyncTests: XCTestCase {

    private func makeContext() -> ModelContext { ModelContext(LiftStore.makeContainer(inMemory: true)) }

    private func isolatedDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "ShoppingWatchSyncTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func isolatedHeartRates(_ name: String = #function) -> WorkoutHeartRateStore {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShoppingWatchSyncTests.\(name).\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return WorkoutHeartRateStore(url: url)
    }

    @discardableResult
    private func plan(_ lines: [String], on day: Date = .now, in context: ModelContext) -> PlannedMeal {
        let recipe = Recipe(name: "Dinner", servings: 1)
        context.insert(recipe)
        for (index, line) in lines.enumerated() {
            let ingredient = IngredientParser.parse(line, sortOrder: index)
            ingredient.recipe = recipe
            context.insert(ingredient)
        }
        let meal = PlannedMeal(recipe: recipe, mealType: .dinner, plannedFor: day, servings: 1)
        context.insert(meal)
        try? context.save()
        return meal
    }

    private func tick(_ key: String, _ ticked: Bool, at seconds: TimeInterval) -> ShoppingTick {
        ShoppingTick(key: key, ticked: ticked, at: Date(timeIntervalSince1970: seconds))
    }

    // MARK: What is sent

    func testSnapshotIsGroupedInAisleOrder() {
        let context = makeContext()
        plan(["1 tsp cumin", "400 ml coconut milk", "2 lemons"], in: context)
        let snapshot = ShoppingWatchSync.snapshot(in: context)
        XCTAssertEqual(snapshot.sections.map(\.aisle), ["produce", "canned", "spices"])
        XCTAssertEqual(snapshot.sections.map(\.heading), ["Produce", "Canned & jarred", "Spices"])
        XCTAssertEqual(snapshot.sections[1].lines.first?.amounts, "400 ml")
    }

    func testTheWholeListTravelsWithTickKeysAndNotes() throws {
        let context = makeContext()
        plan(["2 lemons"], in: context)
        let towels = try XCTUnwrap(ShoppingListEdits.add("paper towels", in: context))
        let lemons = try XCTUnwrap(ShoppingListEdits.rows(in: context).first { $0.name == "lemons" })
        ShoppingListEdits.setNote("unwaxed", on: lemons, in: context)
        ShoppingListEdits.toggle("lemons", in: context)

        let lines = ShoppingWatchSync.snapshot(in: context).sections.flatMap(\.lines)
        XCTAssertEqual(lines, [
            .init(key: "lemons", name: "lemons", amounts: "2", note: "unwaxed", ticked: true),
            .init(key: ShoppingRows.tickKey(forAdded: towels.id), name: "paper towels", amounts: "",
                  note: nil, ticked: false)
        ])
    }

    func testAmountsAreThePhonesOwnWords() {
        let row = ShoppingRow(source: .derived(key: "parsley"), name: "parsley", amounts: ["g": 10],
                              unparsed: ["a handful of parsley", "parsley"], note: nil, checked: false,
                              tickKey: "parsley")
        XCTAssertEqual(ShoppingWatchSync.amountsText(row), "10 g + a handful of parsley")
        let bare = ShoppingRow(source: .derived(key: "salt to taste"), name: "Salt to taste", amounts: [:],
                               unparsed: ["Salt to taste"], note: nil, checked: false, tickKey: "salt to taste")
        XCTAssertEqual(ShoppingWatchSync.amountsText(bare), "", "unparsed text that repeats the name says nothing")
    }

    func testEmptyPlanIsAnEmptySnapshot() {
        XCTAssertTrue(ShoppingWatchSync.snapshot(in: makeContext()).isEmpty)
    }

    // MARK: When it is sent

    func testPushesWhenTheListChanges() {
        let context = makeContext()
        let defaults = isolatedDefaults()
        var sent: [SyncEnvelope] = []
        let receiver = WatchSyncReceiver(context: context, defaults: defaults,
                                         heartRates: isolatedHeartRates(), sender: { sent.append($0) })
        XCTAssertTrue(receiver.pushShoppingList(), "the first list always goes")
        XCTAssertFalse(receiver.pushShoppingList(), "nothing changed, nothing sent")
        plan(["2 lemons"], in: context)
        XCTAssertTrue(receiver.pushShoppingList())
        try? context.save()
        XCTAssertFalse(receiver.pushShoppingList(), "a save that changes nothing sends nothing")
        ShoppingListEdits.add("paper towels", in: context)
        XCTAssertTrue(receiver.pushShoppingList(), "an added line is a change")

        XCTAssertEqual(sent.map(\.event), [.shoppingListPushed, .shoppingListPushed, .shoppingListPushed])
        XCTAssertEqual(sent.last?.shoppingList?.sections.flatMap(\.lines).map(\.name), ["lemons", "paper towels"])
    }

    func testADayRolloverPushes() throws {
        let context = makeContext()
        let defaults = isolatedDefaults()
        var sent: [SyncEnvelope] = []
        let receiver = WatchSyncReceiver(context: context, defaults: defaults,
                                         heartRates: isolatedHeartRates(), sender: { sent.append($0) })
        let today = Calendar.current.startOfDay(for: .now)
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: today))
        plan(["2 lemons"], on: today, in: context)
        XCTAssertTrue(receiver.pushShoppingList(today: DayKey.make(from: today)))
        XCTAssertTrue(receiver.pushShoppingList(today: DayKey.make(from: tomorrow)),
                      "today's meal leaves the list at midnight, so the list changed")
        XCTAssertTrue(sent.last?.shoppingList?.isEmpty ?? false)
    }

    func testClearTicksPushesWithoutTheAddedLines() throws {
        let context = makeContext()
        let defaults = isolatedDefaults()
        var sent: [SyncEnvelope] = []
        let receiver = WatchSyncReceiver(context: context, defaults: defaults,
                                         heartRates: isolatedHeartRates(), sender: { sent.append($0) })
        plan(["2 lemons"], in: context)
        let towels = try XCTUnwrap(ShoppingListEdits.add("paper towels", in: context))
        ShoppingListEdits.toggle("lemons", in: context)
        ShoppingListEdits.toggle(ShoppingRows.tickKey(forAdded: towels.id), in: context)
        receiver.pushShoppingList()

        ShoppingListEdits.clearTicks(in: context)
        XCTAssertTrue(receiver.pushShoppingList())
        XCTAssertEqual(sent.last?.shoppingList?.sections.flatMap(\.lines),
                       [.init(key: "lemons", name: "lemons", amounts: "2", ticked: false)],
                       "the ticked added line is gone and the plan's line comes back unticked")
    }

    // MARK: A tick from the watch

    func testAFreshTickIsAppliedAsAPhoneTick() throws {
        let context = makeContext()
        let times = ShoppingTickTimes(defaults: isolatedDefaults())
        plan(["2 lemons"], in: context)
        XCTAssertTrue(ShoppingWatchSync.apply(tick("lemons", true, at: 1_000), in: context, times: times))
        XCTAssertTrue(ShoppingWatchSync.apply(tick("lemons", true, at: 1_001), in: context, times: times))
        XCTAssertEqual(try context.fetch(FetchDescriptor<ShoppingListCheck>()).map(\.itemKey), ["lemons"],
                       "twice is still one tick")
        XCTAssertTrue(ShoppingWatchSync.apply(tick("lemons", false, at: 1_002), in: context, times: times))
        XCTAssertTrue(try context.fetch(FetchDescriptor<ShoppingListCheck>()).isEmpty)
    }

    func testAStaleWatchTickIsIgnored() throws {
        let context = makeContext()
        let times = ShoppingTickTimes(defaults: isolatedDefaults())
        plan(["2 lemons"], in: context)
        // Unticked on the phone at 2000, after the watch ticked it at 1500
        // out of range.
        times.record(["lemons"], at: Date(timeIntervalSince1970: 2_000))
        XCTAssertFalse(ShoppingWatchSync.apply(tick("lemons", true, at: 1_500), in: context, times: times))
        XCTAssertTrue(try context.fetch(FetchDescriptor<ShoppingListCheck>()).isEmpty)
    }

    func testAnAddedLinesTickRoundTripsAndNeverTicksTheDerivedOne() throws {
        let context = makeContext()
        let times = ShoppingTickTimes(defaults: isolatedDefaults())
        plan(["600 g chicken thigh"], in: context)
        let added = try XCTUnwrap(ShoppingListEdits.add("Chicken thigh, 600 g", in: context))
        let key = ShoppingRows.tickKey(forAdded: added.id)
        XCTAssertTrue(ShoppingWatchSync.apply(tick(key, true, at: 1_000), in: context, times: times))
        XCTAssertEqual(ShoppingListEdits.rows(in: context).map(\.checked), [false, true])
    }

    func testATickForAKeyNoLongerOnTheListIsDropped() throws {
        let context = makeContext()
        let times = ShoppingTickTimes(defaults: isolatedDefaults())
        XCTAssertFalse(ShoppingWatchSync.apply(tick("lemons", true, at: 1_000), in: context, times: times))
        XCTAssertTrue(try context.fetch(FetchDescriptor<ShoppingListCheck>()).isEmpty)
    }

    func testTheReceiverAppliesATickAndPushesBack() async throws {
        let context = makeContext()
        let defaults = isolatedDefaults()
        var sent: [SyncEnvelope] = []
        let receiver = WatchSyncReceiver(context: context, defaults: defaults,
                                         heartRates: isolatedHeartRates(), sender: { sent.append($0) })
        plan(["2 lemons"], in: context)
        let handled = await receiver.handle(SyncEnvelope(
            event: .shoppingTick, workoutID: UUID(), revision: 1, updatedAt: .now, origin: .watchOS,
            shoppingTick: ShoppingTick(key: "lemons", ticked: true, at: .now)))
        XCTAssertTrue(handled)
        XCTAssertEqual(sent.last?.event, .shoppingListPushed)
        XCTAssertEqual(sent.last?.shoppingList?.sections.first?.lines.first?.ticked, true)
    }
}
