import XCTest
import CryptoKit
import SwiftData
import LiftCore
@testable import Lift

/// Records after a workout (spec rule 3, item 24). The rule is LiftCore's
/// `PersonalBests`; this app reads its log into it. `personal-bests-cases.json`
/// and its `.sha256` are the kit's bytes.
final class NewBestsTests: XCTestCase {

    private static func fixtureData() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "personal-bests-cases", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    func testTheFixtureIsTheKitsBytes() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "personal-bests-cases", withExtension: "sha256"))
        let pinned = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(SHA256.hash(data: try Self.fixtureData()).map { String(format: "%02x", $0) }.joined(), pinned)
    }

    private struct Fixture: Decodable {
        let cases: [Case]
        struct Case: Decodable { let id: String; let unit: String; let lifts: [Lift]; let expect: [Result] }
        struct Lift: Decodable { let title: String; let today: [LoggedSet]; let earlierDays: [[LoggedSet]] }
        struct LoggedSet: Decodable { let weight: Double; let reps: Int; let warmup: Bool? }
        struct Result: Decodable { let title: String; let lines: [String] }
    }

    func testEveryKitCase() throws {
        let fixture = try JSONDecoder().decode(Fixture.self, from: Self.fixtureData())
        func sets(_ list: [Fixture.LoggedSet]) -> [PersonalBests.LoggedSet] {
            list.map { PersonalBests.LoggedSet(weight: $0.weight, reps: $0.reps, isWarmup: $0.warmup ?? false) }
        }
        for item in fixture.cases {
            let lifts = item.lifts.map {
                PersonalBests.Lift(title: $0.title, today: sets($0.today), earlierDays: $0.earlierDays.map(sets))
            }
            let got = PersonalBests.results(lifts, unit: item.unit)
            XCTAssertEqual(got.map(\.title), item.expect.map(\.title), item.id)
            XCTAssertEqual(got.map(\.lines), item.expect.map(\.lines), item.id)
        }
    }

    // MARK: - The log, read

    private func makeContext() -> ModelContext {
        ModelContext(LiftStore.makeContainer(inMemory: true))
    }

    @discardableResult
    private func day(_ key: String, _ context: ModelContext,
                     _ sets: [(Double, Int, Bool, SetSide?)], name: String = "Bench Press",
                     equipment: String = "barbell") -> WorkoutDay {
        let day = WorkoutDay(date: DayKey.date(from: key)!.addingTimeInterval(12 * 3600))
        context.insert(day)
        let exercise = ExerciseEntry(exerciseRefID: "x", name: name, orderIndex: 0, equipment: equipment)
        day.exercises.append(exercise)
        for (index, set) in sets.enumerated() {
            exercise.sets.append(SetEntry(orderIndex: index, weightKg: WeightUnit.pounds.toKilograms(set.0),
                                          reps: set.1, isWarmup: set.2, side: set.3))
        }
        return day
    }

    func testAHeavierSetThanEverBeforeIsABest() throws {
        let context = makeContext()
        day("2026-12-01", context, [(205, 5, false, nil)])
        let today = day("2026-12-04", context, [(45, 10, true, nil), (215, 3, false, nil)])
        try context.save()
        let all = try context.fetch(FetchDescriptor<WorkoutDay>())
        let results = NewBests.results(on: today, earlier: all, unit: .pounds)
        XCTAssertEqual(results.map(\.title), ["Bench Press (Barbell)"])
        XCTAssertTrue(results[0].lines.contains { $0.hasPrefix("Heaviest") }, "\(results[0].lines)")
    }

    func testAWarmupHeavierThanEverIsNotABest() throws {
        let context = makeContext()
        day("2026-12-01", context, [(205, 5, false, nil)])
        let today = day("2026-12-04", context, [(300, 1, true, nil), (205, 5, false, nil)])
        try context.save()
        XCTAssertEqual(NewBests.results(on: today, earlier: try context.fetch(FetchDescriptor<WorkoutDay>()),
                                        unit: .pounds), [])
    }

    func testALaterDayIsNotEarlier() throws {
        let context = makeContext()
        let today = day("2026-12-01", context, [(205, 5, false, nil)])
        day("2026-12-04", context, [(185, 5, false, nil)])
        try context.save()
        XCTAssertEqual(NewBests.results(on: today, earlier: try context.fetch(FetchDescriptor<WorkoutDay>()),
                                        unit: .pounds), [], "A first session, as far as that day knows")
    }

    func testEachSideIsItsOwnLift() throws {
        let context = makeContext()
        day("2026-12-01", context, [(40, 8, false, .left), (50, 8, false, .right)], name: "Row", equipment: "dumbbell")
        let today = day("2026-12-04", context, [(45, 8, false, .left), (45, 8, false, .right)],
                        name: "Row", equipment: "dumbbell")
        try context.save()
        let results = NewBests.results(on: today, earlier: try context.fetch(FetchDescriptor<WorkoutDay>()), unit: .pounds)
        XCTAssertEqual(results.map(\.title), ["Row (Dumbbell) · Left"],
                       "45 beats the left's 40, never the right's 50")
    }

    func testTimedAndDistanceSetsAreNotRead() throws {
        let context = makeContext()
        let earlier = day("2026-12-01", context, [(0, 0, false, nil)], name: "Plank", equipment: "")
        earlier.exercises[0].sets[0].durationSec = 60
        let today = day("2026-12-04", context, [(0, 0, false, nil)], name: "Plank", equipment: "")
        today.exercises[0].sets[0].durationSec = 90
        try context.save()
        XCTAssertTrue(NewBests.lifts(on: today, earlier: [earlier], unit: .pounds).isEmpty)
    }
}
