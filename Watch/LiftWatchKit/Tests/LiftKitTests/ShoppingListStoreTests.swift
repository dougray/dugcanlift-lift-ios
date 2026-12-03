import XCTest
import LiftSync
@testable import LiftKit

final class ShoppingListStoreTests: XCTestCase {

    private func fileURL(_ name: String = #function) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShoppingListStoreTests-\(name)-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func list(at seconds: TimeInterval, ticked: Bool = false) -> ShoppingListSnapshot {
        ShoppingListSnapshot(generatedAt: Date(timeIntervalSince1970: seconds), sections: [
            .init(aisle: "produce", heading: "Produce", lines: [
                .init(key: "lemons", name: "lemons", amounts: "2", ticked: ticked)
            ])
        ])
    }

    func testNoSnapshotIsNoList() {
        XCTAssertEqual(ShoppingListStore(fileURL: fileURL()).state, .noList)
    }

    func testAnEmptySnapshotIsEmpty() {
        let store = ShoppingListStore(fileURL: fileURL())
        store.receive(ShoppingListSnapshot(generatedAt: .now, sections: []))
        XCTAssertEqual(store.state, .empty)
    }

    func testAnOlderSnapshotIsIgnored() {
        let store = ShoppingListStore(fileURL: fileURL())
        store.receive(list(at: 2_000, ticked: true))
        store.receive(list(at: 1_000, ticked: false))
        XCTAssertEqual(store.state, .list(list(at: 2_000, ticked: true)))
    }

    func testToggleFlipsLocallyAndMakesATick() throws {
        let store = ShoppingListStore(fileURL: fileURL())
        store.receive(list(at: 1_000))
        let at = Date(timeIntervalSince1970: 1_500)
        let tick = try XCTUnwrap(store.toggle("lemons", now: at))
        XCTAssertEqual(tick, ShoppingTick(key: "lemons", ticked: true, at: at))
        XCTAssertEqual(store.snapshot?.sections.first?.lines.first?.ticked, true)
        XCTAssertNil(store.toggle("not on the list", now: at))
    }

    func testTheSnapshotSurvivesARelaunch() {
        let url = fileURL()
        ShoppingListStore(fileURL: url).receive(list(at: 1_000))
        XCTAssertEqual(ShoppingListStore(fileURL: url).state, .list(list(at: 1_000)))
    }
}
