import XCTest
import LiftSync
import LiftFace
@testable import LiftKit

final class FaceFeedTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    private func suite(_ name: String = #function) -> UserDefaults {
        let id = "FaceFeedTests.\(name)"
        let defaults = UserDefaults(suiteName: id)!
        defaults.removePersistentDomain(forName: id)
        addTeardownBlock { defaults.removePersistentDomain(forName: id) }
        return defaults
    }

    private func makeFeed(_ defaults: UserDefaults) -> FaceFeed {
        FaceFeed(ledger: DayLedgerStore(defaults: defaults), inputs: FaceInputStore(defaults: defaults), now: { self.now })
    }

    private let oats = WatchFood(name: "Oats", kcal: 380, protein: 13, fat: 6.5, carbs: 68, fibre: 10)

    func testALibraryFoodIsRecordedWithNoSyncID() {
        let defaults = suite()
        let feed = makeFeed(defaults)
        feed.recordFood(oats, grams: 50, loggedAt: now, syncID: nil)
        let entries = DayLedgerStore(defaults: defaults).ledger.entries
        XCTAssertEqual(entries.count, 1)
        XCTAssertNil(entries[0].syncID)
        XCTAssertEqual(entries[0].kcal, 190, accuracy: 0.001)
    }

    func testExportAcknowledgeAndClearNeverTouchTheLedger() {
        let defaults = suite()
        let feed = makeFeed(defaults)
        let foodLog = StandaloneFoodLog(defaults: defaults)
        let syncID = UUID()
        feed.recordFood(oats, grams: 50, loggedAt: now, syncID: syncID)
        feed.recordFood(oats, grams: 100, loggedAt: now, syncID: nil)
        let logged = LoggedFood(food: oats, grams: 50, meal: .breakfast, loggedAt: now, syncID: syncID)
        foodLog.append(logged)
        let before = DayLedgerStore(defaults: defaults).ledger.entries

        foodLog.acknowledge(syncID: syncID)
        foodLog.remove([logged])
        foodLog.clear()

        XCTAssertEqual(DayLedgerStore(defaults: defaults).ledger.entries, before)
    }

    func testOnChangeFiresOncePerRealChange() throws {
        let defaults = suite()
        let feed = makeFeed(defaults)
        var calls = 0
        feed.onChange = { calls += 1 }

        let totals = DayTotals(calories: 100, protein: 1, carbs: 2, fat: 3, dayKey: "2026-09-21", generatedAt: now)
        let context = try DayFeedContext.adding(goals: nil, totals: totals, to: [:])
        feed.receive(context: context)
        feed.receive(context: context)
        XCTAssertEqual(calls, 1, "the same context twice is one change")

        let snap = WorkoutFaceSnapshot(title: "Bench · set 1 of 3", prescription: "185 x 8", restEndsAt: nil, updatedAt: now)
        feed.publishWorkout(snap)
        var later = snap
        later.updatedAt = now.addingTimeInterval(5)
        feed.publishWorkout(later)
        XCTAssertEqual(calls, 2, "a new updatedAt alone is not a change")
        later.prescription = "190 x 8"
        feed.publishWorkout(later)
        XCTAssertEqual(calls, 3)
        feed.publishWorkout(nil)
        XCTAssertEqual(calls, 4)
        feed.publishWorkout(nil)
        XCTAssertEqual(calls, 4, "clearing nothing is not a change")
    }

    func testALedgerAckIsAppliedByTheFoodsSyncID() {
        let defaults = suite()
        let feed = makeFeed(defaults)
        let syncID = UUID()
        feed.recordFood(oats, grams: 50, loggedAt: now, syncID: syncID)
        let ackedAt = now.addingTimeInterval(10)
        feed.acknowledgeFood(syncID: syncID, at: ackedAt)
        let entry = DayLedgerStore(defaults: defaults).ledger.entries[0]
        XCTAssertEqual(entry.acknowledgedAt, ackedAt)
        var calls = 0
        feed.onChange = { calls += 1 }
        feed.acknowledgeFood(syncID: UUID(), at: ackedAt)   // a workout's id, matching nothing
        XCTAssertEqual(calls, 0)
    }

    func testLaunchClearsALeftoverWorkoutSnapshot() {
        let defaults = suite()
        FaceInputStore(defaults: defaults).setWorkout(
            WorkoutFaceSnapshot(title: "Bench", prescription: nil, restEndsAt: nil, updatedAt: now))
        let feed = makeFeed(defaults)
        feed.launch()
        XCTAssertNil(FaceInputStore(defaults: defaults).workout)
    }

    func testReceiveFeedsTheInputStore() throws {
        let defaults = suite()
        let feed = makeFeed(defaults)
        let goals = DayGoals(calories: 2300, protein: 160, carbs: 167, fat: 49, steps: 10_000)
        let totals = DayTotals(calories: 100, protein: 1, carbs: 2, fat: 3, dayKey: "2026-09-21", generatedAt: now)
        feed.receive(context: try DayFeedContext.adding(goals: goals, totals: totals, to: [:]))
        let inputs = feed.faceInputs(steps: .count(5))
        XCTAssertEqual(inputs.goals, goals)
        XCTAssertEqual(inputs.phone, totals)
        XCTAssertEqual(inputs.steps, .count(5))
    }

    func testARestEndWithFractionsOfASecondIsNotAChangeOnTheNextPublish() {
        let defaults = suite()
        let feed = makeFeed(defaults)
        var changes = 0
        feed.onChange = { changes += 1 }
        // The store keeps whole seconds; the session's rest end has fractions.
        let end = now.addingTimeInterval(90.37)
        feed.publishWorkout(WorkoutFaceSnapshot(title: "Bench · set 1 of 3", prescription: "185 x 8",
                                                restEndsAt: end, updatedAt: now))
        feed.publishWorkout(WorkoutFaceSnapshot(title: "Bench · set 1 of 3", prescription: "185 x 8",
                                                restEndsAt: end, updatedAt: now.addingTimeInterval(4.2)))
        XCTAssertEqual(changes, 1, "a complication reload for nothing")
        // A real move of the rest end still counts.
        feed.publishWorkout(WorkoutFaceSnapshot(title: "Bench · set 1 of 3", prescription: "185 x 8",
                                                restEndsAt: end.addingTimeInterval(30), updatedAt: now))
        XCTAssertEqual(changes, 2)
    }
}
