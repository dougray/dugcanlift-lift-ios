import XCTest
import LiftCore
@testable import Lift

/// More than one gym (spec item 23). Every test reads and writes its own
/// `UserDefaults` suite, never `.standard`, which is the installed app's.
final class GymsTests: XCTestCase {

    private func isolatedDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "GymsTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testTheFirstReadBuildsMyGymFromTheOldKeysExactly() throws {
        let defaults = isolatedDefaults()
        MyEquipment.save(["cable", "machine"], to: defaults)
        var pounds = PlateSetup.standard(for: .pounds)
        pounds.set(pairs: 2, of: 45)
        pounds.set(pairs: 1, of: 1.25)
        pounds.setBar(.barbell, weight: 35)
        pounds.save(for: .pounds, to: defaults)
        var kilograms = PlateSetup.standard(for: .kilograms)
        kilograms.set(pairs: 0, of: 25)
        kilograms.save(for: .kilograms, to: defaults)

        let state = Gyms.load(from: defaults)
        XCTAssertEqual(state.gyms.count, 1)
        let gym = state.currentGym
        XCTAssertEqual(gym.name, "My gym")
        XCTAssertEqual(gym.notOwnedSet, ["cable", "machine"])
        XCTAssertEqual(gym.pounds, pounds)
        XCTAssertEqual(gym.kilograms, kilograms)
        XCTAssertEqual(gym.dumbbellsPounds, Array(stride(from: 5.0, through: 100, by: 5)))
        XCTAssertEqual(gym.dumbbellsKilograms, Array(stride(from: 2.5, through: 40, by: 2.5)))

        // The old keys stay where they were, and the gym is now stored.
        XCTAssertEqual(MyEquipment.load(from: defaults), ["cable", "machine"])
        XCTAssertEqual(PlateSetup.load(for: .pounds, from: defaults), pounds)
        XCTAssertNotNil(defaults.data(forKey: Gyms.storageKey))
        XCTAssertEqual(Gyms.load(from: defaults), state, "A second read is the stored one")
    }

    func testANewInstallGetsTheStandardRackAndEverything() {
        let state = Gyms.load(from: isolatedDefaults())
        XCTAssertEqual(state.currentGym.notOwned, [])
        XCTAssertEqual(state.currentGym.pounds, .standard(for: .pounds))
        XCTAssertEqual(state.currentGym.kilograms, .standard(for: .kilograms))
    }

    func testDecodeNeverWrites() {
        let defaults = isolatedDefaults()
        MyEquipment.save(["barbell"], to: defaults)
        let state = Gyms.decode(Data(), fallback: defaults)
        XCTAssertEqual(state.currentGym.notOwnedSet, ["barbell"])
        XCTAssertNil(defaults.data(forKey: Gyms.storageKey))
    }

    func testAddRenameChooseAndRemove() {
        var state = GymState(current: "a", gyms: [])
        state.add(named: "Home", id: "a")
        state.add(named: "  ", id: "b")
        XCTAssertEqual(state.gyms.map(\.name), ["Home", "Gym 2"])
        XCTAssertEqual(state.current, "b", "A new gym is the one you are in")
        state.rename("b", to: " Work ")
        state.rename("b", to: "")
        XCTAssertEqual(state.gym("b")?.name, "Work", "A blank name changes nothing")
        state.choose("a")
        XCTAssertEqual(state.currentGym.name, "Home")
        state.choose("nope")
        XCTAssertEqual(state.current, "a")
        state.remove("a")
        XCTAssertEqual(state.gyms.map(\.id), ["b"])
        XCTAssertEqual(state.current, "b")
        state.remove("b")
        XCTAssertEqual(state.gyms.count, 1, "Never the last gym")
    }

    func testEachGymKeepsItsOwnThings() {
        var state = GymState(current: "a", gyms: [])
        state.add(named: "Home", id: "a")
        state.add(named: "Work", id: "b")
        state.update("a") {
            $0.notOwned = ["machine"]
            $0.setDumbbells([5, 10, 25], for: .pounds)
        }
        XCTAssertEqual(state.gym("a")?.dumbbells(for: .pounds), [5, 10, 25])
        XCTAssertEqual(state.gym("b")?.dumbbells(for: .pounds), Gyms.defaultDumbbells(for: .pounds))
        XCTAssertEqual(state.gym("b")?.notOwned, [])
    }

    func testStoredStateRoundTripsAndJunkFallsBack() throws {
        var state = GymState(current: "a", gyms: [])
        state.add(named: "Home", id: "a")
        let data = try XCTUnwrap(Gyms.encoded(state))
        XCTAssertEqual(Gyms.stored(data), state)
        XCTAssertNil(Gyms.stored(Data("{}".utf8)))
        XCTAssertNil(Gyms.stored(Data(#"{"current":"a","gyms":[]}"#.utf8)))
    }

    func testDumbbellListIsSortedPositiveAndOnce() {
        XCTAssertEqual(Gyms.dumbbellList([25, 5, -5, 0, .nan, 5, 12.5]), [5, 12.5, 25])
        XCTAssertEqual(DumbbellsView.weights("5, 10;15 20  ,x"), [5, 10, 15, 20])
        XCTAssertEqual(DumbbellsView.text([5, 12.5, 25]), "5, 12.5, 25")
    }

    // MARK: - The next weight, with dumbbells

    func testDumbbellsGoUpToTheNextOneOwnedAndBackOffToOneOwned() {
        let owned = [20.0, 25, 30, 40, 50]
        XCTAssertEqual(Gyms.nextUp(owned, above: 30), 40, "No 35s: the next one up is 40")
        XCTAssertNil(Gyms.nextUp(owned, above: 50))
        XCTAssertEqual(Gyms.backOff(owned, from: 40), 30, "90% of 40 is 36; the heaviest at or under is 30")
        XCTAssertNil(Gyms.backOff(owned, from: 20))
        XCTAssertEqual(Gyms.heaviest(owned, atOrUnder: 37), 30)
        XCTAssertEqual(Gyms.heaviest(owned, atOrUnder: 10), 0)
    }

    func testOnlyDumbbellEquipmentIsADumbbell() {
        XCTAssertTrue(Gyms.isDumbbell("Dumbbell"))
        XCTAssertFalse(Gyms.isDumbbell("barbell"))
        XCTAssertFalse(Gyms.isDumbbell(nil))
    }
}
