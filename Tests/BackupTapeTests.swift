import XCTest
import SwiftData
import LiftCore
@testable import Lift

/// Tape measurements and warm-ups in the backup file (BACKUP-FORMAT.md
/// `tape`, and `isWarmup` in the common set shape).
final class BackupTapeTests: XCTestCase {

    private func makeContext() -> ModelContext {
        ModelContext(LiftStore.makeContainer(inMemory: true))
    }

    private func root(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func file(_ payload: [String: Any], ext: [String: Any] = [:]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "app": BackupStore.app, "version": 1, "data": payload, "ext": ext,
        ])
    }

    private func date(_ key: String, hour: Double = 9) throws -> Date {
        try XCTUnwrap(DayKey.date(from: key)).addingTimeInterval(hour * 3600)
    }

    // MARK: - tape

    func testTapeIsWrittenInInchesByDayAndSiteName() throws {
        let context = makeContext()
        context.insert(TapeMeasurement(site: .waist, centimeters: 81.3, recordedAt: try date("2026-12-01")))
        context.insert(TapeMeasurement(site: .leftArm, centimeters: 37.5, recordedAt: try date("2026-12-01")))
        context.insert(TapeMeasurement(site: .neck, centimeters: 38.1, recordedAt: try date("2026-11-20")))
        try context.save()

        let data = try root(BackupStore.build(context: context))
        let payload = try XCTUnwrap(data["data"] as? [String: Any])
        let tape = try XCTUnwrap(payload["tape"] as? [String: [String: Double]])
        XCTAssertEqual(tape, [
            "2026-12-01": ["waist": 32.01, "leftArm": 14.76],
            "2026-11-20": ["neck": 15],
        ])
    }

    func testNoTapeIsNoSection() throws {
        let data = try root(BackupStore.build(context: makeContext()))
        let payload = try XCTUnwrap(data["data"] as? [String: Any])
        XCTAssertNil(payload["tape"])
    }

    /// Centimeters to inches and back: within 0.03 cm, and the same to the
    /// one decimal a screen shows.
    func testCentimetersSurviveARoundTrip() throws {
        let source = makeContext()
        let readings: [(TapeSite, Double)] = [(.waist, 81.3), (.chest, 101.6), (.leftCalf, 36.9),
                                              (.rightThigh, 60.0), (.neck, 38.7)]
        for (site, cm) in readings {
            source.insert(TapeMeasurement(site: site, centimeters: cm, recordedAt: try date("2026-11-28")))
        }
        try source.save()

        let destination = makeContext()
        let result = BackupStore.restore(context: destination, from: try BackupStore.build(context: source))
        XCTAssertTrue(result.ok)
        let restored = try destination.fetch(FetchDescriptor<TapeMeasurement>())
        XCTAssertEqual(restored.count, readings.count)
        for (site, cm) in readings {
            let row = try XCTUnwrap(restored.first { $0.tapeSite == site })
            XCTAssertEqual(row.dayKey, "2026-11-28")
            XCTAssertEqual(row.centimeters, cm, accuracy: 0.03, "\(site)")
            XCTAssertEqual((row.centimeters * 10).rounded() / 10, cm, "\(site)")
        }
    }

    func testRestoreIsAdditiveAndThePhonesReadingWins() throws {
        let context = makeContext()
        context.insert(TapeMeasurement(site: .waist, centimeters: 80, recordedAt: try date("2026-12-01")))
        try context.save()

        let result = BackupStore.restore(context: context, from: try file([
            "tape": [
                "2026-12-01": ["waist": 40, "hips": 39],
                "2026-11-01": ["waist": 33.5],
            ],
        ]))
        XCTAssertTrue(result.ok)
        let rows = try context.fetch(FetchDescriptor<TapeMeasurement>())
        let byKey = Dictionary(uniqueKeysWithValues: rows.map { ("\($0.dayKey)|\($0.site)", $0.centimeters) })
        XCTAssertEqual(byKey.count, 3)
        XCTAssertEqual(byKey["2026-12-01|waist"], 80, "the phone's own reading is kept")
        XCTAssertEqual(try XCTUnwrap(byKey["2026-12-01|hips"]), 99.06, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(byKey["2026-11-01|waist"]), 85.09, accuracy: 0.0001)
    }

    func testJunkIsSkippedNeverFatal() throws {
        let context = makeContext()
        let result = BackupStore.restore(context: context, from: try file([
            "tape": [
                "2026-12-01": ["waist": 32.5, "wrist": 7, "hips": -1, "neck": "15", "chest": true, "leftArm": 0],
                "Dec 1": ["waist": 30],
                "2026-11-30": "waist",
            ],
        ]))
        XCTAssertTrue(result.ok)
        let rows = try context.fetch(FetchDescriptor<TapeMeasurement>())
        XCTAssertEqual(rows.map(\.site), ["waist"])
        XCTAssertEqual(rows.first?.dayKey, "2026-12-01")
    }

    func testATapeThatIsNotAnObjectRestoresTheRest() throws {
        let context = makeContext()
        let result = BackupStore.restore(context: context, from: try file([
            "tape": [1, 2, 3], "weights": ["2026-12-01": 180],
        ]))
        XCTAssertTrue(result.ok)
        XCTAssertTrue(try context.fetch(FetchDescriptor<TapeMeasurement>()).isEmpty)
        XCTAssertEqual(try context.fetch(FetchDescriptor<BodyMeasurement>()).count, 1)
    }

    // MARK: - isWarmup in the common shape

    private func dayWithWarmup(_ context: ModelContext) throws {
        let day = WorkoutDay(date: try date("2026-12-01"), name: "Legs")
        context.insert(day)
        let exercise = ExerciseEntry(exerciseRefID: "squat", name: "Barbell Squat", orderIndex: 0,
                                     equipment: "barbell")
        exercise.day = day
        context.insert(exercise)
        for (index, warm) in [true, false].enumerated() {
            let set = SetEntry(orderIndex: index, weightKg: warm ? 20 : 100, reps: warm ? 10 : 5, isWarmup: warm)
            set.exercise = exercise
            context.insert(set)
        }
        try context.save()
    }

    func testAWarmupIsTrueInTheCommonShapeAndAWorkingSetHasNoKey() throws {
        let context = makeContext()
        try dayWithWarmup(context)
        let data = try root(BackupStore.build(context: context))
        let payload = try XCTUnwrap(data["data"] as? [String: Any])
        let workouts = try XCTUnwrap(payload["workouts"] as? [[String: Any]])
        let exercises = try XCTUnwrap(workouts.first?["exercises"] as? [[String: Any]])
        let sets = try XCTUnwrap(exercises.first?["sets"] as? [[String: Any]])
        XCTAssertEqual(sets.count, 2)
        let warm = try XCTUnwrap(sets.first { ($0["reps"] as? Int) == 10 })
        let working = try XCTUnwrap(sets.first { ($0["reps"] as? Int) == 5 })
        let flag = try XCTUnwrap(warm["isWarmup"] as? NSNumber)
        XCTAssertEqual(CFGetTypeID(flag), CFBooleanGetTypeID(), "a JSON true, not 1")
        XCTAssertTrue(flag.boolValue)
        XCTAssertNil(working["isWarmup"], "omitted when false, never false")
    }

    func testTheCommonFlagRestoresAndExtIosIsStillRead() throws {
        let set = { (id: String, extra: [String: Any]) -> [String: Any] in
            ["id": id, "reps": 5, "weightLb": 135].merging(extra) { $1 }
        }
        let common = set("8C1F0B0E-0000-4000-8000-000000000001", ["isWarmup": true])
        let extOnly = set("8C1F0B0E-0000-4000-8000-000000000002", [:])
        let notTrue = set("8C1F0B0E-0000-4000-8000-000000000003", ["isWarmup": 1])
        let working = set("8C1F0B0E-0000-4000-8000-000000000004", [:])
        let payload: [String: Any] = ["workouts": [[
            "id": "8C1F0B0E-0000-4000-8000-0000000000D1", "date": "2026-12-01", "name": "", "note": "",
            "startedAt": 1_796_100_000_000,
            "exercises": [["id": "8C1F0B0E-0000-4000-8000-0000000000E1", "name": "Squat", "equipment": "barbell",
                           "note": "", "sets": [common, extOnly, notTrue, working]]],
        ]]]
        let ext: [String: Any] = ["ios": ["sets": [
            "8C1F0B0E-0000-4000-8000-000000000002": ["isWarmup": true, "orderIndex": 1],
        ]]]
        let context = makeContext()
        XCTAssertTrue(BackupStore.restore(context: context, from: try file(payload, ext: ext)).ok)
        let sets = try context.fetch(FetchDescriptor<SetEntry>()).sorted { $0.orderIndex < $1.orderIndex }
        XCTAssertEqual(sets.map(\.isWarmup), [true, true, false, false])
    }
}
