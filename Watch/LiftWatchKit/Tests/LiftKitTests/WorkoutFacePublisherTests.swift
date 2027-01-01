import XCTest
import LiftSync
import LiftFace
@testable import LiftKit

/// What the watch app does to the face when the session or its two display
/// settings change. The session model is in the app target, which no test
/// target hosts, so the publishing itself lives here and the model only forwards
/// each property to it.
@MainActor
final class WorkoutFacePublisherTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    private func suite(_ name: String = #function) -> UserDefaults {
        let id = "WorkoutFacePublisherTests.\(name)"
        let defaults = UserDefaults(suiteName: id)!
        defaults.removePersistentDomain(forName: id)
        addTeardownBlock { defaults.removePersistentDomain(forName: id) }
        return defaults
    }

    private struct Rig {
        let defaults: UserDefaults
        let feed: FaceFeed
        let publisher: WorkoutFacePublisher
        var published: WorkoutFaceSnapshot? { FaceInputStore(defaults: defaults).workout }
    }

    private func rig(unit: WeightUnit = .pounds, rir: Bool = false, _ name: String = #function) -> Rig {
        let defaults = suite(name)
        let feed = FaceFeed(ledger: DayLedgerStore(defaults: defaults),
                            inputs: FaceInputStore(defaults: defaults), now: { self.now })
        return Rig(defaults: defaults, feed: feed,
                   publisher: WorkoutFacePublisher(feed: feed, unit: unit, rir: rir, now: { self.now }))
    }

    /// One freestyle set, 185 lb (83.9146 kg) for 8 at RPE 8.
    private var draft: WorkoutDraft {
        var draft = WorkoutDraft(name: "Free", now: now)
        let press = draft.addExercise(refID: "y", name: "Press", now: now)
        let id = draft.appendSet(to: press, weightKg: 83.9146, reps: 8, rpe: 8, now: now)!
        draft.completeSet(id, at: now.addingTimeInterval(1))
        return draft
    }

    func testTheFirstSessionChangePublishesTheFace() async {
        let r = rig()
        r.publisher.draft = draft
        await r.publisher.settled()
        XCTAssertEqual(r.published?.title, "Freestyle · set 2")
        XCTAssertEqual(r.published?.prescription, "185 x 8 @8")
    }

    func testChangingTheUnitRepublishesThePrescriptionInThatUnit() async {
        let r = rig()
        r.publisher.draft = draft
        await r.publisher.settled()
        var changes = 0
        r.feed.onChange = { changes += 1 }

        r.publisher.unit = .kilograms
        await r.publisher.settled()

        XCTAssertEqual(r.published?.prescription, "83.9 x 8 @8", "the kilograms the phone chose, not the pounds it had")
        XCTAssertEqual(changes, 1, "and the complications are told once")
    }

    func testChangingEffortToRIRRepublishesTheSetsEffort() async {
        let r = rig()
        r.publisher.draft = draft
        await r.publisher.settled()
        var changes = 0
        r.feed.onChange = { changes += 1 }

        r.publisher.rir = true
        await r.publisher.settled()

        XCTAssertEqual(r.published?.prescription, "185 x 8 RIR 2", "RPE 8 is two reps in reserve")
        XCTAssertEqual(changes, 1)

        r.publisher.rir = false
        await r.publisher.settled()
        XCTAssertEqual(r.published?.prescription, "185 x 8 @8")
        XCTAssertEqual(changes, 2)
    }

    func testASettingSetToWhatItAlreadyIsTellsNoOne() async {
        let r = rig()
        r.publisher.draft = draft
        await r.publisher.settled()
        var changes = 0
        r.feed.onChange = { changes += 1 }

        r.publisher.unit = .pounds
        r.publisher.rir = false
        await r.publisher.settled()

        XCTAssertEqual(changes, 0, "the feed drops a publish that changes nothing")
    }

    func testSeveralChangesInOneTurnArePublishedOnceAndTogether() async {
        let r = rig()
        var changes = 0
        r.feed.onChange = { changes += 1 }

        r.publisher.draft = draft
        r.publisher.unit = .kilograms
        r.publisher.rir = true
        await r.publisher.settled()

        XCTAssertEqual(changes, 1)
        XCTAssertEqual(r.published?.prescription, "83.9 x 8 RIR 2", "the newest of each, read when it publishes")
    }

    func testARestIsPublishedAsItsEndTimeAndClearedWhenItIsStopped() async {
        let r = rig()
        r.publisher.draft = draft
        var rest = RestTimer(interval: 90)
        rest.start(at: now)
        r.publisher.rest = rest
        await r.publisher.settled()
        XCTAssertEqual(r.published?.restEndsAt, now.addingTimeInterval(90))

        rest.stop()
        r.publisher.rest = rest
        await r.publisher.settled()
        XCTAssertNil(r.published?.restEndsAt)
    }

    func testAFinishedSessionClearsTheFace() async {
        let r = rig()
        var running = draft
        r.publisher.draft = running
        await r.publisher.settled()
        XCTAssertNotNil(r.published)

        _ = running.finish(at: now.addingTimeInterval(60))
        r.publisher.draft = running
        await r.publisher.settled()
        XCTAssertNil(r.published)
    }
}
