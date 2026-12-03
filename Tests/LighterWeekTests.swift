import XCTest
import CryptoKit
import SwiftData
import LiftCore
@testable import Lift

/// Lighter weeks (spec rule 2, item 22). The rule is LiftCore's `DeloadRule`,
/// checked against `deload-cases.json` in the kit; here the fixture is pinned
/// and run once more through the kit as this app links it, and the rest is
/// this app's own: the state on the device and the log read into the rule.
final class LighterWeekTests: XCTestCase {

    private func isolatedDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "LighterWeekTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private static func fixtureData() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "deload-cases", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    func testTheFixtureIsTheKitsBytes() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "deload-cases", withExtension: "sha256"))
        let pinned = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(SHA256.hash(data: try Self.fixtureData()).map { String(format: "%02x", $0) }.joined(), pinned)
    }

    private struct Fixture: Decodable {
        let suggestion: [SuggestionCase]
        let weight: [WeightCase]
        let line: [LineCase]
        struct SuggestionCase: Decodable {
            let id: String
            let today: String
            let lastDeloadEnd: String?
            let snoozedUntil: String?
            let lifts: [Lift]
            let expect: Expect?
        }
        struct Lift: Decodable { let name: String; let sessions: [Session] }
        struct Session: Decodable { let dayKey: String; let bestE1RM: Double }
        struct Expect: Decodable { let stalled: [String]; let lines: [String] }
        struct WeightCase: Decodable { let id: String; let top: Double; let step: Double; let expect: Double? }
        struct LineCase: Decodable {
            let weight: Double; let from: Double; let sets: Int; let reps: Int; let unit: String; let expect: String
        }
    }

    func testEveryKitCase() throws {
        let fixture = try JSONDecoder().decode(Fixture.self, from: Self.fixtureData())
        for item in fixture.suggestion {
            let lifts = item.lifts.map { lift in
                DeloadRule.Lift(name: lift.name, sessions: lift.sessions.map {
                    DeloadRule.Session(dayKey: $0.dayKey, bestE1RM: $0.bestE1RM)
                })
            }
            let got = DeloadRule.suggestion(lifts: lifts, today: item.today,
                                            lastDeloadEnd: item.lastDeloadEnd, snoozedUntil: item.snoozedUntil)
            XCTAssertEqual(got?.stalled, item.expect?.stalled, item.id)
            XCTAssertEqual(got?.lines, item.expect?.lines, item.id)
        }
        for item in fixture.weight {
            XCTAssertEqual(DeloadRule.weight(top: item.top, step: item.step), item.expect, item.id)
        }
        for item in fixture.line {
            XCTAssertEqual(DeloadRule.line(weight: item.weight, from: item.from, sets: item.sets,
                                           reps: item.reps, unit: item.unit), item.expect)
        }
    }

    // MARK: - State on this device

    func testStartIsSevenDaysAndEndNowStopsYesterday() {
        let defaults = isolatedDefaults()
        LighterWeek.start(today: "2026-12-03", in: defaults)
        XCTAssertEqual(LighterWeek.weeks(defaults), [.init(from: "2026-12-03", to: "2026-12-09")])
        XCTAssertNotNil(LighterWeek.active(LighterWeek.weeks(defaults), today: "2026-12-09"))
        XCTAssertNil(LighterWeek.active(LighterWeek.weeks(defaults), today: "2026-12-10"))

        LighterWeek.endNow(today: "2026-12-05", in: defaults)
        XCTAssertEqual(LighterWeek.weeks(defaults), [.init(from: "2026-12-03", to: "2026-12-04")])
    }

    func testAWeekEndedTheDayItStartedIsGone() {
        let defaults = isolatedDefaults()
        LighterWeek.start(today: "2026-12-03", in: defaults)
        LighterWeek.endNow(today: "2026-12-03", in: defaults)
        XCTAssertEqual(LighterWeek.weeks(defaults), [])
        XCTAssertNil(defaults.object(forKey: LighterWeek.weeksKey))
    }

    func testOnlyTheLastEightWeeksAreKeptAndJunkIsDropped() {
        let defaults = isolatedDefaults()
        let weeks = (1...10).map { LighterWeek.Week(from: "2026-0\($0 % 9 + 1)-01", to: "2026-0\($0 % 9 + 1)-07") }
        LighterWeek.write(weeks, to: defaults)
        XCTAssertEqual(LighterWeek.weeks(defaults).count, 8)
        XCTAssertEqual(LighterWeek.decodeWeeks(Data(#"[{"from":"x","to":"2026-01-01"}]"#.utf8)), [])
    }

    func testNotNowSnoozesFourteenDays() {
        let defaults = isolatedDefaults()
        LighterWeek.snooze(today: "2026-12-25", in: defaults)
        XCTAssertEqual(LighterWeek.snoozedUntil(defaults), "2027-01-08")
    }

    func testUntilTextIsTheLastDay() {
        let text = LighterWeek.untilText(.init(from: "2026-12-03", to: "2026-12-09"), locale: Locale(identifier: "en_US"))
        XCTAssertEqual(text, "Lighter week until Wed, Dec 9")
    }

    // MARK: - The log, read

    private func makeContext() -> ModelContext {
        ModelContext(LiftStore.makeContainer(inMemory: true))
    }

    private func day(_ key: String, _ context: ModelContext,
                     _ lifts: [(name: String, ref: String, sets: [(Double, Int, Bool, SetSide?)])]) {
        let day = WorkoutDay(date: DayKey.date(from: key)!.addingTimeInterval(12 * 3600))
        context.insert(day)
        for (index, lift) in lifts.enumerated() {
            let exercise = ExerciseEntry(exerciseRefID: lift.ref, name: lift.name, orderIndex: index, equipment: "barbell")
            day.exercises.append(exercise)
            for (setIndex, set) in lift.sets.enumerated() {
                exercise.sets.append(SetEntry(orderIndex: setIndex, weightKg: WeightUnit.pounds.toKilograms(set.0),
                                              reps: set.1, isWarmup: set.2, side: set.3))
            }
        }
    }

    func testEachDayIsItsBestWorkingSetNewestFirst() throws {
        let context = makeContext()
        day("2026-12-01", context, [("Bench Press", "bench", [(135, 10, true, nil), (200, 5, false, nil), (210, 3, false, nil)])])
        day("2026-12-04", context, [("Bench Press", "bench", [(400, 1, true, nil), (205, 5, false, nil),
                                                              (300, 5, false, .left)])])
        try context.save()
        let days = try context.fetch(FetchDescriptor<WorkoutDay>())
        let lifts = LighterWeek.lifts(days: days, today: "2026-12-10", unit: .pounds, setTypes: RoutineSetTypes(),
                                      coachExerciseIDs: [], skip: { _ in false })
        XCTAssertEqual(lifts.count, 1)
        XCTAssertEqual(lifts[0].name, "Bench Press (Barbell)")
        XCTAssertEqual(lifts[0].sessions.map(\.dayKey), ["2026-12-04", "2026-12-01"])
        XCTAssertEqual(lifts[0].sessions[0].bestE1RM, 205 * (1 + 5.0 / 30), accuracy: 1e-9,
                       "A warm-up and a one-sided set are not the day's best")
        XCTAssertEqual(lifts[0].sessions[1].bestE1RM, 200 * (1 + 5.0 / 30), accuracy: 1e-9,
                       "The best estimate, not the heaviest weight: 200 x 5 beats 210 x 3")
    }

    func testACoachsRoutineAndALighterWeekAreLeftOut() throws {
        let context = makeContext()
        let coachExercise = UUID()
        day("2026-12-01", context, [("Squat", "routine:\(coachExercise.uuidString)", [(300, 5, false, nil)]),
                                    ("Bench Press", "bench", [(200, 5, false, nil)])])
        day("2026-12-05", context, [("Bench Press", "bench", [(180, 5, false, nil)])])
        try context.save()
        let days = try context.fetch(FetchDescriptor<WorkoutDay>())
        let lifts = LighterWeek.lifts(days: days, today: "2026-12-10", unit: .pounds, setTypes: RoutineSetTypes(),
                                      coachExerciseIDs: [coachExercise], skip: { $0 == "2026-12-05" })
        XCTAssertEqual(lifts.map(\.name), ["Bench Press (Barbell)"])
        XCTAssertEqual(lifts[0].sessions.map(\.dayKey), ["2026-12-01"])
    }

    @MainActor
    func testTheCoachsExercisesAreThoseOfABookedRoutine() throws {
        let context = makeContext()
        let booked = Routine(name: "Coach day")
        let own = Routine(name: "Mine")
        let bookedExercise = RoutineExercise(name: "Squat", equipment: "barbell", orderIndex: 0)
        let ownExercise = RoutineExercise(name: "Bench Press", equipment: "barbell", orderIndex: 0)
        context.insert(booked)
        context.insert(own)
        booked.exercises = [bookedExercise]
        own.exercises = [ownExercise]
        context.insert(ScheduledSession(routineID: booked.id, routineName: booked.name, scheduledFor: .now,
                                        coachName: "Sam"))
        try context.save()
        XCTAssertEqual(LighterWeek.coachExerciseIDs(in: context), [bookedExercise.id])
    }

    // MARK: - The next weight during a lighter week

    func testTheLineIsAboutTenPercentLighterAndHalfTheSets() throws {
        let sessions = [ProgressionRule.Session(date: .now, sets: [.init(weight: 185, reps: 8), .init(weight: 185, reps: 8)])]
        let lighter = try XCTUnwrap(ProgressionRule.lighter(target: .init(reps: 8, sets: 3), sessions: sessions, step: 5))
        XCTAssertEqual(ProgressionRule.line(lighter, unit: .pounds),
                       "Lighter week: 165 lb, 2 sets of 8. About 10% under 185 lb.")
        let dumbbell = try XCTUnwrap(ProgressionRule.lighter(target: .init(reps: 8, sets: 3), sessions: sessions,
                                                             step: 5, dumbbells: [150, 160, 170, 180]))
        XCTAssertEqual(dumbbell.weight, 160, "A dumbbell lift backs off to one the gym has")
    }
}
