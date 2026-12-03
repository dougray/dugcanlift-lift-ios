import XCTest
import CryptoKit
import SwiftData
import LiftCore
@testable import Lift

/// Warm-ups (LIFT superproject spec `2026-12-02-train-from-alpha-progression-design.md`,
/// rule 1). The ramp is LiftCore's; what this app owns is how a gym rounds,
/// so every kit case is run through this app's own `PlateMath`, dumbbells and
/// steps. `warmup-cases.json` and its `.sha256` are the kit's bytes, copied
/// together; never regenerate them.
final class WarmupSuggestionTests: XCTestCase {

    private struct Fixture: Decodable {
        let cases: [Case]
        struct Case: Decodable {
            let id: String
            let unit: String
            let working: Double
            let gym: Gym
            let expect: Expect
        }
        struct Gym: Decodable {
            let plates: [Plate]?
            let bar: Double?
            let dumbbells: [Double]?
            let step: Double?
        }
        struct Plate: Decodable { let weight: Double; let pairs: Int }
        struct Expect: Decodable {
            let steps: [Step]
            let line: String?
        }
        struct Step: Decodable { let weight: Double; let reps: Int }
    }

    private static func fixtureData() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "warmup-cases", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    func testTheFixtureIsTheKitsBytes() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "warmup-cases", withExtension: "sha256"))
        let pinned = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let actual = SHA256.hash(data: try Self.fixtureData()).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(actual, pinned)
    }

    /// The rack the case names, as this app stores one: every plate the app
    /// knows switched off, then the case's own on, and the case's bar.
    private func setup(_ gym: Fixture.Gym, unit: WeightUnit) -> PlateSetup {
        var setup = PlateSetup.standard(for: unit)
        for plate in setup.plates { setup.set(pairs: 0, of: plate.weight) }
        for plate in gym.plates ?? [] { setup.set(pairs: plate.pairs, of: plate.weight) }
        setup.setBar(.barbell, weight: gym.bar ?? 0)
        return setup
    }

    func testEveryKitCaseThroughThisAppsRounding() throws {
        let fixture = try JSONDecoder().decode(Fixture.self, from: Self.fixtureData())
        XCTAssertFalse(fixture.cases.isEmpty)
        for item in fixture.cases {
            let unit: WeightUnit = item.unit == "kg" ? .kilograms : .pounds
            let barWeight: Double?
            let roundDown: (Double) -> Double
            if item.gym.plates != nil {
                let rack = setup(item.gym, unit: unit)
                barWeight = rack.barWeight(.barbell)
                roundDown = WarmupSuggestion.byPlates(bar: .barbell, setup: rack)
            } else if let owned = item.gym.dumbbells {
                barWeight = nil
                roundDown = WarmupSuggestion.byDumbbells(owned)
            } else {
                barWeight = nil
                roundDown = WarmupSuggestion.byStep(try XCTUnwrap(item.gym.step, item.id))
            }
            let steps = WarmupRamp.sets(working: item.working, barWeight: barWeight, roundDown: roundDown)
            XCTAssertEqual(steps.map(\.weight), item.expect.steps.map(\.weight), item.id)
            XCTAssertEqual(steps.map(\.reps), item.expect.steps.map(\.reps), item.id)
            XCTAssertEqual(WarmupRamp.line(steps, working: item.working, unit: unit.abbreviation),
                           item.expect.line, item.id)
        }
    }

    // MARK: - The exercise card

    private func makeContext() -> ModelContext {
        ModelContext(LiftStore.makeContainer(inMemory: true))
    }

    private func gym() -> Gym {
        var state = GymState(current: "a", gyms: [])
        return state.add(named: "Home", id: "a")
    }

    private func bench(_ context: ModelContext, sets: [(Double, Int, Bool)]) -> ExerciseEntry {
        let exercise = ExerciseEntry(exerciseRefID: "bench", name: "Bench Press", orderIndex: 0, equipment: "barbell")
        context.insert(exercise)
        for (index, set) in sets.enumerated() {
            exercise.sets.append(SetEntry(orderIndex: index, weightKg: WeightUnit.pounds.toKilograms(set.0),
                                          reps: set.1, isWarmup: set.2))
        }
        return exercise
    }

    func testTheLineReadsTheHeaviestWorkingSet() throws {
        let context = makeContext()
        let exercise = bench(context, sets: [(185, 5, false), (225, 5, false), (205, 5, false)])
        let suggestion = try XCTUnwrap(WarmupSuggestion.suggestion(
            for: exercise, gym: gym(), unit: .pounds, setTypes: RoutineSetTypes(), perSide: false))
        XCTAssertEqual(suggestion.working, 225)
        XCTAssertEqual(suggestion.line, "Warmups for 225 lb: 45 x 10 · 90 x 5 · 135 x 3 · 180 x 2")
    }

    func testNoLineOnceAWarmupIsThereOrPerSideOrWithoutWeight() {
        let context = makeContext()
        let warmed = bench(context, sets: [(45, 10, true), (225, 5, false)])
        XCTAssertNil(WarmupSuggestion.suggestion(for: warmed, gym: gym(), unit: .pounds,
                                                 setTypes: RoutineSetTypes(), perSide: false))
        let sided = bench(context, sets: [(225, 5, false)])
        XCTAssertNil(WarmupSuggestion.suggestion(for: sided, gym: gym(), unit: .pounds,
                                                 setTypes: RoutineSetTypes(), perSide: true))
        let empty = bench(context, sets: [(0, 10, false)])
        XCTAssertNil(WarmupSuggestion.suggestion(for: empty, gym: gym(), unit: .pounds,
                                                 setTypes: RoutineSetTypes(), perSide: false))
        let light = bench(context, sets: [(45, 10, false)])
        XCTAssertNil(WarmupSuggestion.suggestion(for: light, gym: gym(), unit: .pounds,
                                                 setTypes: RoutineSetTypes(), perSide: false),
                     "A working weight at the bar has nothing to ramp")
    }

    func testDumbbellsRoundToTheGymsOwn() throws {
        let context = makeContext()
        let exercise = ExerciseEntry(exerciseRefID: "db-press", name: "Dumbbell Press", orderIndex: 0, equipment: "dumbbell")
        context.insert(exercise)
        exercise.sets.append(SetEntry(orderIndex: 0, weightKg: WeightUnit.pounds.toKilograms(50), reps: 8))
        var state = GymState(current: "a", gyms: [])
        state.add(named: "Home", id: "a")
        state.update("a") { $0.setDumbbells([5, 10, 20, 30, 35, 50], for: .pounds) }
        let suggestion = try XCTUnwrap(WarmupSuggestion.suggestion(
            for: exercise, gym: state.currentGym, unit: .pounds, setTypes: RoutineSetTypes(), perSide: false))
        XCTAssertEqual(suggestion.line, "Warmups for 50 lb: 20 x 5 · 30 x 3 · 35 x 2")
    }

    func testAddPutsTheRampBeforeTheFirstWorkingSetUnticked() throws {
        let context = makeContext()
        let exercise = bench(context, sets: [(225, 5, false), (225, 5, false)])
        exercise.orderedSets[0].completedAt = .now
        let steps = [WarmupRamp.Step(weight: 45, reps: 10), WarmupRamp.Step(weight: 135, reps: 3)]
        WarmupSuggestion.add(steps, to: exercise, unit: .pounds)
        let ordered = exercise.orderedSets
        XCTAssertEqual(ordered.map(\.isWarmup), [true, true, false, false])
        XCTAssertEqual(ordered.map(\.orderIndex), [0, 1, 2, 3])
        XCTAssertEqual(ordered.prefix(2).map { WeightUnit.pounds.fromKilograms($0.weightKg) }, [45, 135])
        XCTAssertEqual(ordered.prefix(2).map { $0.completedAt == nil }, [true, true])
        XCTAssertNotNil(ordered[2].completedAt, "The working set keeps its tick")
    }
}
