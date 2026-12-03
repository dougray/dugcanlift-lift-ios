import XCTest
import SwiftData
import LiftCore
import LiftSync
@testable import Lift

/// What the phone decides to send the watch: which plan today has, what a
/// partial prescription becomes on the wire, where "last time's actual"
/// comes from, and which revision a push goes out under.
///
/// These are the rules the guided session stands on, and none of them lives
/// in a view — a rule in a view's `@State` cannot be tested, and this one
/// decides what a lifter is told to lift.
final class WatchPlanBuilderTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "WatchPlanBuilderTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private func isolatedDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "WatchPlanBuilderTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func isolatedHeartRates(_ name: String = #function) -> WorkoutHeartRateStore {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("WatchPlanBuilderTests.\(name).\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return WorkoutHeartRateStore(url: url)
    }

    @MainActor
    private func makeContext() -> ModelContext {
        ModelContext(LiftStore.makeContainer(inMemory: true))
    }

    @MainActor
    @discardableResult
    private func insertRoutine(
        named name: String,
        in context: ModelContext,
        sets: [RoutinePrescribedSet] = [RoutinePrescribedSet(orderIndex: 0, targetWeightKg: 100, targetReps: 5)],
        exerciseName: String = "Bench Press",
        equipment: String = "barbell"
    ) -> Routine {
        let routine = Routine(name: name)
        let exercise = RoutineExercise(name: exerciseName, equipment: equipment, orderIndex: 0)
        exercise.prescribedSets = sets
        routine.exercises = [exercise]
        context.insert(routine)
        try? context.save()
        return routine
    }

    // MARK: - Which plan today has

    @MainActor
    func testNoRoutineAndNoScheduledSessionMeansNoPlan() {
        let context = makeContext()
        XCTAssertNil(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults))
    }

    @MainActor
    func testACoachScheduledSessionForTodayIsTodaysPlan() throws {
        let context = makeContext()
        let routine = insertRoutine(named: "Lower A", in: context)
        context.insert(ScheduledSession(routineID: routine.id, routineName: routine.name, scheduledFor: .now))
        try context.save()

        let pushable = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults))
        XCTAssertEqual(pushable.id, routine.id)
        XCTAssertEqual(pushable.plan.name, "Lower A")
        XCTAssertEqual(pushable.plan.source, .coachPlan)
        XCTAssertEqual(pushable.plan.scheduledFor, DayKey.today)
    }

    @MainActor
    func testACoachSessionScheduledForAnotherDayIsNotTodaysPlan() throws {
        let context = makeContext()
        let routine = insertRoutine(named: "Lower A", in: context)
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: .now))
        context.insert(ScheduledSession(routineID: routine.id, routineName: routine.name, scheduledFor: tomorrow))
        try context.save()

        XCTAssertNil(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults))
    }

    @MainActor
    func testARoutineSentByHandWinsOverACoachSession() throws {
        let context = makeContext()
        let coachRoutine = insertRoutine(named: "Coach Lower A", in: context)
        let mine = insertRoutine(named: "My Upper A", in: context)
        context.insert(ScheduledSession(routineID: coachRoutine.id, routineName: coachRoutine.name, scheduledFor: .now))
        try context.save()

        WatchPlanPin.save(routineID: mine.id, to: defaults)

        let pushable = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults))
        XCTAssertEqual(pushable.plan.name, "My Upper A")
        XCTAssertEqual(pushable.plan.source, .routine)
    }

    @MainActor
    func testYesterdaysPinDoesNotFollowIntoToday() throws {
        let context = makeContext()
        let mine = insertRoutine(named: "My Upper A", in: context)
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: .now))
        WatchPlanPin.save(routineID: mine.id, on: yesterday, to: defaults)

        // The lifter said "run this today", not "run this from now on".
        XCTAssertNil(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults))
    }

    // MARK: - Prescriptions

    @MainActor
    func testEveryPrescribedFieldIsOptionalAndBlankStaysBlank() throws {
        let context = makeContext()
        let routine = insertRoutine(
            named: "Upper A",
            in: context,
            sets: [
                // "[null, 5]" — five reps, you pick the weight.
                RoutinePrescribedSet(orderIndex: 0, targetWeightKg: nil, targetReps: 5),
                RoutinePrescribedSet(orderIndex: 1, targetWeightKg: 60, targetReps: nil, targetRPE: 7)
            ]
        )
        WatchPlanPin.save(routineID: routine.id, to: defaults)

        let plan = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan
        let sets = try XCTUnwrap(plan.exercises.first?.sets)

        XCTAssertNil(sets[0].weightKg)     // not 0
        XCTAssertEqual(sets[0].reps, 5)
        XCTAssertNil(sets[0].rpe)
        XCTAssertEqual(sets[1].weightKg, 60)
        XCTAssertNil(sets[1].reps)         // not 0
        XCTAssertEqual(sets[1].rpe, 7)
    }

    @MainActor
    func testTargetWeightTravelsInKilogramsUnconverted() throws {
        // `RoutinePrescribedSet.targetWeightKg` is kilograms and the wire
        // field is `weightKg`. A conversion anywhere on this path would be
        // silent and 2.2x wrong on someone's wrist.
        let context = makeContext()
        let routine = insertRoutine(
            named: "Upper A", in: context,
            sets: [RoutinePrescribedSet(orderIndex: 0, targetWeightKg: 83.9146, targetReps: 5)]
        )
        WatchPlanPin.save(routineID: routine.id, to: defaults)

        let plan = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan
        XCTAssertEqual(try XCTUnwrap(plan.exercises.first?.sets.first?.weightKg), 83.9146, accuracy: 0.0001)
    }

    @MainActor
    func testShowEffortAsRIRRidesOnThePlanAndTheRPEDoesNot() throws {
        // Spec item 27: the watch follows the phone. Only the words change,
        // so every prescribed rpe is still RPE, and a lifter who leaves the
        // setting off gets a plan without the key (and an unchanged hash).
        let context = makeContext()
        let routine = insertRoutine(
            named: "Upper A", in: context,
            sets: [RoutinePrescribedSet(orderIndex: 0, targetWeightKg: 100, targetReps: 5, targetRPE: 8)]
        )
        WatchPlanPin.save(routineID: routine.id, to: defaults)

        let off = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan
        XCTAssertNil(off.effort)
        EffortSetting.set(.rir, in: defaults)
        let on = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan
        XCTAssertEqual(on.effort, "rir")
        XCTAssertEqual(on.exercises.first?.sets.first?.rpe, 8)
        XCTAssertNotEqual(WatchPlanRevisions.contentHash(of: on), WatchPlanRevisions.contentHash(of: off),
                          "Turning it on re-pushes the plan, so the watch's words change")
    }

    @MainActor
    func testRestSecondsRideOnEverySetAndAreOmittedWhenThereIsNone() throws {
        let context = makeContext()
        let routine = insertRoutine(named: "Upper A", in: context)
        WatchPlanPin.save(routineID: routine.id, to: defaults)

        let withRest = try XCTUnwrap(
            WatchPlanBuilder.todaysPlan(in: context, restSeconds: 120, defaults: defaults)
        ).plan
        XCTAssertEqual(withRest.exercises.first?.sets.first?.restSeconds, 120)

        let without = try XCTUnwrap(
            WatchPlanBuilder.todaysPlan(in: context, restSeconds: nil, defaults: defaults)
        ).plan
        // Absent, so the watch falls back to its own default — which is not
        // the same as being told to rest for zero seconds.
        XCTAssertNil(without.exercises.first?.sets.first?.restSeconds)
    }

    @MainActor
    func testEquipmentIsOmittedRatherThanSentEmpty() throws {
        let context = makeContext()
        let routine = insertRoutine(named: "Upper A", in: context, exerciseName: "Chin Up", equipment: "")
        WatchPlanPin.save(routineID: routine.id, to: defaults)

        let plan = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan
        XCTAssertNil(plan.exercises.first?.equipment)
    }

    // MARK: - A coach's sides

    /// A routine with the shape the spec's combination case asks for: three
    /// rows each side, plus one more on the left.
    @MainActor
    private func eachSideRoutine(in context: ModelContext) -> (Routine, PlanSides) {
        let rows = (0..<3).map {
            RoutinePrescribedSet(orderIndex: $0, targetWeightKg: 13.6078, targetReps: 8)
        }
        let extra = RoutinePrescribedSet(orderIndex: 3, targetWeightKg: 11.3398, targetReps: 8)
        let routine = insertRoutine(named: "Lower A", in: context, sets: rows + [extra],
                                    exerciseName: "Bulgarian Split Squat", equipment: "dumbbell")
        let exercise = try! XCTUnwrap(routine.orderedExercises.first)
        var sides = PlanSides()
        sides.eachSide.insert(exercise.id)
        sides.sides[extra.id] = .left
        sides.save(to: defaults)
        return (routine, sides)
    }

    @MainActor
    func testACoachsSidesTravelToTheWatch() throws {
        let context = makeContext()
        let (routine, _) = eachSideRoutine(in: context)
        WatchPlanPin.save(routineID: routine.id, to: defaults)

        let plan = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan
        let exercise = try XCTUnwrap(plan.exercises.first)

        XCTAssertTrue(exercise.eachSide)
        XCTAssertEqual(exercise.sets.map(\.side), [nil, nil, nil, .left])
        // Seven sets to perform: three a side, plus the extra left one — the
        // same count the watch's guided session walks.
        XCTAssertEqual(plan.totalSetCount, 7)
        XCTAssertEqual(exercise.plannedSets.compactMap(\.side),
                       [.left, .right, .left, .right, .left, .right, .left])
    }

    @MainActor
    func testARoutineWithNoSidesSendsNeitherKey() throws {
        // The byte-for-byte rule from this end: a plan nobody prescribed
        // sides on is exactly the payload this built before sides existed,
        // so `WatchPlanRevisions` does not see a change and does not re-push.
        let context = makeContext()
        let routine = insertRoutine(named: "Upper A", in: context)
        WatchPlanPin.save(routineID: routine.id, to: defaults)

        let plan = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan
        let exercise = try XCTUnwrap(plan.exercises.first)
        XCTAssertFalse(exercise.eachSide)
        XCTAssertFalse(exercise.prescribesSides)
        XCTAssertNil(exercise.sets.first?.side)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = String(decoding: try encoder.encode(plan), as: UTF8.self)
        XCTAssertFalse(json.contains("eachSide"))
        XCTAssertFalse(json.contains("side"))
    }

    @MainActor
    func testTheSidesSentAreTheOnesTheCoachPrescribedForThisRoutine() throws {
        // `PlanSides` is keyed by the routine's own exercise and set ids, so
        // another routine's prescription must not leak into this plan.
        let context = makeContext()
        let (mine, _) = eachSideRoutine(in: context)
        let other = insertRoutine(named: "Upper A", in: context)
        WatchPlanPin.save(routineID: other.id, to: defaults)

        let plan = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan
        XCTAssertEqual(plan.name, "Upper A")
        XCTAssertFalse(try XCTUnwrap(plan.exercises.first).eachSide)
        XCTAssertNotEqual(mine.id, other.id)
    }

    @MainActor
    func testTheWatchesPlanIsTheOneTheWireCarriesAfterARoundTrip() throws {
        // What the phone builds, encoded and decoded through the envelope the
        // watch actually receives, is what the watch reads. Both apps compile
        // one copy of these types, and this is the check that the phone's
        // `SetSide` and the wire's `PlanSide` say the same word.
        let context = makeContext()
        let (routine, _) = eachSideRoutine(in: context)
        WatchPlanPin.save(routineID: routine.id, to: defaults)
        let plan = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan

        let envelope = SyncEnvelope(event: .planPushed, workoutID: routine.id, revision: 1,
                                    updatedAt: .now, origin: .ios, plan: plan)
        let data = try SyncEnvelope.encoder.encode(envelope)
        let decoded = try SyncEnvelope.decoder.decode(SyncEnvelope.self, from: data)
        XCTAssertEqual(decoded.plan, plan)

        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])
        let wirePlan = try XCTUnwrap(object["plan"] as? [String: Any])
        let exercise = try XCTUnwrap((wirePlan["exercises"] as? [[String: Any]])?.first)
        XCTAssertEqual(exercise["eachSide"] as? Bool, true)
        let sets = try XCTUnwrap(exercise["sets"] as? [[String: Any]])
        XCTAssertFalse(sets[0].keys.contains("side"))
        XCTAssertEqual(sets[3]["side"] as? String, "left")
    }

    @MainActor
    func testPrescribingASideChangesTheRevision() throws {
        // A plan that now says something it did not say before is a new
        // revision, or the watch would ignore it as one it has already seen.
        let context = makeContext()
        let routine = insertRoutine(named: "Lower A", in: context)
        WatchPlanPin.save(routineID: routine.id, to: defaults)
        let before = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan

        var sides = PlanSides()
        sides.eachSide.insert(try XCTUnwrap(routine.orderedExercises.first).id)
        sides.save(to: defaults)
        let after = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan

        var revisions = WatchPlanRevisions()
        XCTAssertEqual(revisions.revision(for: routine.id,
                                          contentHash: WatchPlanRevisions.contentHash(of: before)), 1)
        XCTAssertEqual(revisions.revision(for: routine.id,
                                          contentHash: WatchPlanRevisions.contentHash(of: after)), 2)
    }

    // MARK: - Set types

    /// Coach web's own set-types link, accepted through LIFT's real doors and
    /// sent to the watch: the groups and kinds the watch receives are the
    /// ones the coach wrote, and the sides ride beside them untouched.
    @MainActor
    func testCoachWebsSetTypesReachTheWatchAsTheCoachWroteThem() throws {
        let context = makeContext()
        let outcome = PlanLinkIntake.read("From Doug: " + (try SetTypesTests.fixtureLink()),
                                          expectedLifterID: "a1b2c3d4")
        guard case .plan(let incoming) = outcome else {
            return XCTFail("the fixture should open, got \(outcome)")
        }
        try PlanImporter.accept(incoming, hash: PlanImporter.hash(of: incoming),
                                in: context, defaults: defaults)
        let routine = try XCTUnwrap(try context.fetch(FetchDescriptor<Routine>()).first)
        WatchPlanPin.save(routineID: routine.id, to: defaults)

        let plan = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan
        XCTAssertEqual(plan.exercises.map(\.group), [nil, 1, 1, 2, 2, 2, nil, nil, nil])
        XCTAssertEqual(plan.exercises.map { $0.sets.map(\.kind) }, [
            [nil, nil, nil], [nil, nil, nil], [nil, nil, nil],
            [nil, nil, nil], [nil, nil, nil], [nil, nil],
            [nil, nil, .drop, .drop], [nil, .restPause], [nil, nil, .drop]])
        // Left *and* drop: the side and the kind are separate keys here, so
        // neither can be read through the other.
        XCTAssertTrue(plan.exercises[8].eachSide)
        XCTAssertEqual(plan.exercises[8].sets.map(\.side), [nil, nil, .left])

        // And on the wire, in the contract's words.
        let envelope = SyncEnvelope(event: .planPushed, workoutID: routine.id, revision: 1,
                                    updatedAt: .now, origin: .ios, plan: plan)
        let data = try SyncEnvelope.encoder.encode(envelope)
        XCTAssertEqual(try SyncEnvelope.decoder.decode(SyncEnvelope.self, from: data).plan, plan)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let exercises = try XCTUnwrap((object["plan"] as? [String: Any])?["exercises"] as? [[String: Any]])
        XCTAssertFalse(exercises[0].keys.contains("group"))
        XCTAssertEqual(exercises[3]["group"] as? Int, 2)
        let pushdown = try XCTUnwrap(exercises[6]["sets"] as? [[String: Any]])
        XCTAssertFalse(pushdown[0].keys.contains("kind"))
        XCTAssertEqual(pushdown[2]["kind"] as? String, "drop")
        let curl = try XCTUnwrap(exercises[7]["sets"] as? [[String: Any]])
        XCTAssertEqual(curl[1]["kind"] as? String, "restPause")
    }

    @MainActor
    func testARoutineWithNoSetTypesSendsNeitherKey() throws {
        // The byte-for-byte rule again: no group, no kind, so the hash -- and
        // the revision -- of every plan already on a watch stays put.
        let context = makeContext()
        let routine = insertRoutine(named: "Upper A", in: context, sets: [
            RoutinePrescribedSet(orderIndex: 0, targetWeightKg: 100, targetReps: 5),
            RoutinePrescribedSet(orderIndex: 1, targetWeightKg: 100, targetReps: 5)
        ])
        WatchPlanPin.save(routineID: routine.id, to: defaults)

        let plan = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = String(decoding: try encoder.encode(plan), as: UTF8.self)
        XCTAssertFalse(json.contains("group"))
        XCTAssertFalse(json.contains("kind"))
    }

    @MainActor
    func testALoneGroupAndAFirstSetKindAreNeverSent() throws {
        // A side-car can hold either -- a group of one left by an exercise
        // deleted from the routine, a kind on a set that became first -- and
        // neither means anything, so neither goes out.
        let context = makeContext()
        let routine = insertRoutine(named: "Arms", in: context, sets: [
            RoutinePrescribedSet(orderIndex: 0, targetReps: 12),
            RoutinePrescribedSet(orderIndex: 1, targetReps: 10)
        ], exerciseName: "Triceps Pushdown", equipment: "cable")
        let exercise = try XCTUnwrap(routine.orderedExercises.first)
        var types = RoutineSetTypes()
        types.groups[exercise.id] = 5
        types.kinds[exercise.orderedSets[0].id] = .drop
        types.kinds[exercise.orderedSets[1].id] = .restPause

        let plan = WatchPlanBuilder.plan(from: routine, source: .routine, scheduledFor: nil,
                                         restSeconds: nil, history: [], setTypes: types)
        XCTAssertNil(plan.exercises[0].group)
        XCTAssertEqual(plan.exercises[0].sets.map(\.kind), [nil, .restPause])
    }

    @MainActor
    func testGroupingAnExerciseChangesTheRevision() throws {
        let context = makeContext()
        let routine = Routine(name: "Upper B")
        routine.exercises = ["Bench", "Rows"].enumerated().map { index, name in
            let exercise = RoutineExercise(name: name, equipment: "", orderIndex: index)
            exercise.prescribedSets = [RoutinePrescribedSet(orderIndex: 0, targetReps: 10)]
            return exercise
        }
        context.insert(routine)
        try context.save()
        WatchPlanPin.save(routineID: routine.id, to: defaults)
        let before = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan

        var types = RoutineSetTypes()
        types.setGroupedWithNext(true, at: 0, in: routine.orderedExercises)
        types.save(to: defaults)
        let after = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan
        XCTAssertEqual(after.exercises.map(\.group), [1, 1])

        var revisions = WatchPlanRevisions()
        XCTAssertEqual(revisions.revision(for: routine.id,
                                          contentHash: WatchPlanRevisions.contentHash(of: before)), 1)
        XCTAssertEqual(revisions.revision(for: routine.id,
                                          contentHash: WatchPlanRevisions.contentHash(of: after)), 2)
    }

    // MARK: - Last time's actual

    @MainActor
    private func loggedDay(
        daysAgo: Int,
        exercise: String,
        equipment: String?,
        sets: [SetEntry],
        in context: ModelContext
    ) {
        let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now)!
        let day = WorkoutDay(date: date, name: "Day")
        let entry = ExerciseEntry(exerciseRefID: "x", name: exercise, orderIndex: 0, equipment: equipment)
        entry.sets = sets
        day.exercises = [entry]
        context.insert(day)
        try? context.save()
    }

    @MainActor
    func testLastPerformedComesFromTheMostRecentDayThatHasTheExercise() throws {
        let context = makeContext()
        loggedDay(daysAgo: 14, exercise: "Bench Press", equipment: "barbell",
                  sets: [SetEntry(orderIndex: 0, weightKg: 80, reps: 5, rpe: 7)], in: context)
        loggedDay(daysAgo: 7, exercise: "Bench Press", equipment: "barbell",
                  sets: [SetEntry(orderIndex: 0, weightKg: 82.5, reps: 5, rpe: 8)], in: context)
        let routine = insertRoutine(named: "Upper A", in: context)
        WatchPlanPin.save(routineID: routine.id, to: defaults)

        let plan = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan
        let last = try XCTUnwrap(plan.exercises.first?.lastPerformed)
        XCTAssertEqual(last.weightKg, 82.5)
        XCTAssertEqual(last.reps, 5)
        XCTAssertEqual(last.rpe, 8)
    }

    @MainActor
    func testLastPerformedIsMatchedOnNameAndEquipmentTogether() throws {
        // A cable pulldown and a machine pulldown are not the same lift.
        let context = makeContext()
        loggedDay(daysAgo: 3, exercise: "Lat Pulldown", equipment: "machine",
                  sets: [SetEntry(orderIndex: 0, weightKg: 70, reps: 10)], in: context)
        let routine = insertRoutine(named: "Upper A", in: context,
                                    exerciseName: "Lat Pulldown", equipment: "cable")
        WatchPlanPin.save(routineID: routine.id, to: defaults)

        let plan = try XCTUnwrap(WatchPlanBuilder.todaysPlan(in: context, defaults: defaults)).plan
        XCTAssertNil(plan.exercises.first?.lastPerformed)
    }

    @MainActor
    func testLastPerformedIgnoresCaseAndSurroundingSpace() {
        let day = WorkoutDay(date: .now.addingTimeInterval(-86_400), name: "Day")
        let entry = ExerciseEntry(exerciseRefID: "x", name: "bench press", orderIndex: 0, equipment: "Barbell")
        entry.sets = [SetEntry(orderIndex: 0, weightKg: 100, reps: 3)]
        day.exercises = [entry]

        let last = WatchPlanBuilder.lastPerformed(
            name: "  Bench Press ", equipment: "barbell", in: [day]
        )
        XCTAssertEqual(last?.weightKg, 100)
        XCTAssertEqual(last?.reps, 3)
    }

    @MainActor
    func testLastPerformedSkipsWarmupsAndNeverReportsAZero() {
        let day = WorkoutDay(date: .now.addingTimeInterval(-86_400), name: "Day")
        let entry = ExerciseEntry(exerciseRefID: "x", name: "Squat", orderIndex: 0, equipment: "barbell")
        entry.sets = [
            SetEntry(orderIndex: 0, weightKg: 60, reps: 5, isWarmup: true),
            // Reps with no weight: a real set, and its weight must travel as
            // nothing rather than as 0.
            SetEntry(orderIndex: 1, weightKg: 0, reps: 12)
        ]
        day.exercises = [entry]

        let last = WatchPlanBuilder.lastPerformed(name: "Squat", equipment: "barbell", in: [day])
        XCTAssertNil(last?.weightKg)
        XCTAssertEqual(last?.reps, 12)
    }

    @MainActor
    func testLastPerformedExcludesTodayItself() {
        // Sets already logged today are the session in progress, not "last
        // time" — showing them would make the reference line chase itself.
        let today = WorkoutDay(date: .now, name: "Day")
        let entry = ExerciseEntry(exerciseRefID: "x", name: "Squat", orderIndex: 0, equipment: "barbell")
        entry.sets = [SetEntry(orderIndex: 0, weightKg: 140, reps: 1)]
        today.exercises = [entry]

        XCTAssertNil(WatchPlanBuilder.lastPerformed(
            name: "Squat", equipment: "barbell", in: [today], excludingDayKey: DayKey.today
        ))
    }

    // MARK: - Revisions

    func testRevisionStartsAtOneAndOnlyRisesWhenTheContentChanges() {
        var revisions = WatchPlanRevisions()
        let id = UUID()
        let plan = WorkoutPlan(name: "Upper A", source: .routine, scheduledFor: "2026-09-20",
                               exercises: [PlanExercise(name: "Row", equipment: nil, note: nil,
                                                        sets: [PrescribedSet(reps: 8)],
                                                        lastPerformed: nil)])
        var changed = plan
        changed.exercises[0].sets[0].reps = 10

        let first = revisions.revision(for: id, contentHash: WatchPlanRevisions.contentHash(of: plan))
        let again = revisions.revision(for: id, contentHash: WatchPlanRevisions.contentHash(of: plan))
        let afterEdit = revisions.revision(for: id, contentHash: WatchPlanRevisions.contentHash(of: changed))

        XCTAssertEqual(first, 1)          // the schema's minimum
        XCTAssertEqual(again, 1)          // an unchanged plan is not a new one
        XCTAssertEqual(afterEdit, 2)
    }

    func testRevisionsAreKeptPerPlan() {
        var revisions = WatchPlanRevisions()
        let upper = UUID(), lower = UUID()
        _ = revisions.revision(for: upper, contentHash: "a")
        _ = revisions.revision(for: upper, contentHash: "b")
        XCTAssertEqual(revisions.revision(for: lower, contentHash: "c"), 1)
        XCTAssertEqual(revisions.revision(for: upper, contentHash: "b"), 2)
    }

    func testRevisionsSurviveARelaunch() {
        var revisions = WatchPlanRevisions()
        let id = UUID()
        _ = revisions.revision(for: id, contentHash: "a")
        _ = revisions.revision(for: id, contentHash: "b")
        revisions.save(to: defaults)

        var reloaded = WatchPlanRevisions.load(from: defaults)
        // Unchanged content after a relaunch must not look like a new plan,
        // or every launch would re-push what the watch already has.
        XCTAssertEqual(reloaded.revision(for: id, contentHash: "b"), 2)
    }

    func testContentHashIsStableAcrossEncodings() {
        let plan = WorkoutPlan(name: "Upper A", source: .routine, scheduledFor: "2026-09-20",
                               exercises: [PlanExercise(name: "Row", equipment: "barbell", note: "tempo",
                                                        sets: [PrescribedSet(weightKg: 60, reps: 8)],
                                                        lastPerformed: LastPerformed(weightKg: 60, reps: 8))])
        XCTAssertEqual(WatchPlanRevisions.contentHash(of: plan), WatchPlanRevisions.contentHash(of: plan))
    }

    // MARK: - The rest default

    func testAPhoneThatHasNeverOpenedSettingsStillSendsARest() {
        // Never-set is the normal case — the Settings stepper's @AppStorage
        // default only reaches disk once someone opens that screen — and
        // reading it as zero would push every set with no rest at all, so
        // rest would never start on its own for anyone who had not been
        // into Settings.
        XCTAssertNil(defaults.object(forKey: WatchPlanSettings.restSecondsKey))
        XCTAssertEqual(WatchPlanSettings.resolvedRestSeconds(in: defaults), 90)
    }

    func testAStoredRestIsUsedAndAStoredZeroMeansSayNothing() {
        defaults.set(150, forKey: WatchPlanSettings.restSecondsKey)
        XCTAssertEqual(WatchPlanSettings.resolvedRestSeconds(in: defaults), 150)

        defaults.set(0, forKey: WatchPlanSettings.restSecondsKey)
        XCTAssertNil(WatchPlanSettings.resolvedRestSeconds(in: defaults))
    }

    // MARK: - Heart rate landing

    @MainActor
    func testAHeartRateWithNoSessionHasNoDayToBelongTo() async {
        let context = makeContext()
        let heartRates = isolatedHeartRates()
        let receiver = WatchSyncReceiver(context: context, defaults: isolatedDefaults(),
                                         heartRates: heartRates, sender: { _ in })
        // A watch build that predates the session payload: the pair arrives
        // with no workout, so there is no day to keep it under.
        let handled = await receiver.handle(SyncEnvelope(
            event: .sessionFinished, workoutID: UUID(), revision: 3,
            updatedAt: .now, origin: .watchOS,
            heartRate: SessionHeartRate(averageBpm: 131, maxBpm: 168)
        ))

        XCTAssertFalse(handled)
        XCTAssertTrue(heartRates.rates.isEmpty)
    }

    @MainActor
    func testSessionFinishedWithoutHeartRateIsStillNotAnError() async {
        let context = makeContext()
        let receiver = WatchSyncReceiver(context: context, defaults: isolatedDefaults(),
                                         heartRates: isolatedHeartRates(), sender: { _ in })
        // Unhandled, but harmless: a watch that recorded no heart rate (or an
        // older build that does not send any) must not be treated as broken.
        let handled = await receiver.handle(SyncEnvelope(
            event: .sessionFinished, workoutID: UUID(), revision: 1,
            updatedAt: .now, origin: .watchOS
        ))
        XCTAssertFalse(handled)
    }
}
