import XCTest
@testable import LiftSync

/// The shopping list's two events and its snapshot (LIFT superproject,
/// `docs/superpowers/plans/2026-11-12-recime-4-watch-shopping-list.md`, Task 1).
final class ShoppingListSnapshotTests: XCTestCase {

    private let snapshot = ShoppingListSnapshot(
        generatedAt: Date(timeIntervalSince1970: 1_764_500_000),
        sections: [
            .init(aisle: "produce", heading: "Produce", lines: [
                .init(key: "lemons", name: "lemons", amounts: "2", note: "unwaxed", ticked: false)
            ]),
            .init(aisle: "other", heading: "Other", lines: [
                .init(key: "added:0b9d3d5e-1111-4a2b-8c3d-000000000001", name: "paper towels",
                      amounts: "", ticked: true)
            ])
        ])

    func testEnvelopeRoundTripsBothEvents() throws {
        let push = SyncEnvelope(event: .shoppingListPushed, workoutID: UUID(), revision: 1,
                                updatedAt: Date(timeIntervalSince1970: 1_764_500_000), origin: .ios,
                                shoppingList: snapshot)
        XCTAssertEqual(try SyncEnvelope(messageBody: push.messageBody()), push)

        let tick = SyncEnvelope(event: .shoppingTick, workoutID: UUID(), revision: 1,
                                updatedAt: Date(timeIntervalSince1970: 1_764_500_100), origin: .watchOS,
                                shoppingTick: ShoppingTick(key: "lemons", ticked: true,
                                                           at: Date(timeIntervalSince1970: 1_764_500_100)))
        XCTAssertEqual(try SyncEnvelope(messageBody: tick.messageBody()), tick)
        XCTAssertEqual(SyncEnvelope.Event.shoppingListPushed.rawValue, "SHOPPING_LIST_PUSHED")
        XCTAssertEqual(SyncEnvelope.Event.shoppingTick.rawValue, "SHOPPING_TICK")
    }

    func testOtherEventsCarryNoShoppingKeys() throws {
        let plan = SyncEnvelope(event: .planRequest, workoutID: UUID(), revision: 1,
                                updatedAt: .now, origin: .watchOS)
        let body = try plan.messageBody()
        XCTAssertNil(body["shoppingList"])
        XCTAssertNil(body["shoppingTick"])
    }

    func testANoteIsAbsentNotNullWhenThereIsNone() throws {
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: snapshot.data()) as? [String: Any])
        let sections = try XCTUnwrap(body["sections"] as? [[String: Any]])
        let towels = try XCTUnwrap((sections[1]["lines"] as? [[String: Any]])?.first)
        XCTAssertFalse(towels.keys.contains("note"))
        XCTAssertEqual((sections[0]["lines"] as? [[String: Any]])?.first?["note"] as? String, "unwaxed")
    }

    /// A build from before the shopping list decodes `event` into its own
    /// closed enum, so the envelope throws and the transport drops it.
    func testAnOlderDecoderDropsTheNewEvents() throws {
        enum OldEvent: String, Codable {
            case sessionFinished = "SESSION_FINISHED", workoutEdited = "WORKOUT_EDITED"
            case workoutSyncAck = "WORKOUT_SYNC_ACK", outdoorActivityFinished = "OUTDOOR_ACTIVITY_FINISHED"
            case foodLogged = "FOOD_LOGGED", planPushed = "PLAN_PUSHED", planRequest = "PLAN_REQUEST"
        }
        struct OldEnvelope: Decodable { let event: OldEvent }
        for event in [SyncEnvelope.Event.shoppingListPushed, .shoppingTick] {
            let data = try SyncEnvelope.encoder.encode(
                SyncEnvelope(event: event, workoutID: UUID(), revision: 1, updatedAt: .now, origin: .ios))
            XCTAssertThrowsError(try SyncEnvelope.decoder.decode(OldEnvelope.self, from: data))
        }
    }

    func testAHugeListIsCapped() {
        let long = String(repeating: "é", count: 150)   // 300 UTF-8 bytes
        let lines = (0..<250).map {
            ShoppingListSnapshot.Line(key: "k\($0)", name: $0 == 0 ? long : "n\($0)", amounts: "",
                                      note: $0 == 0 ? long : nil, ticked: false)
        }
        let big = ShoppingListSnapshot(generatedAt: .now, sections: [
            .init(aisle: "produce", heading: "Produce", lines: Array(lines.prefix(150))),
            .init(aisle: "other", heading: "Other", lines: Array(lines.dropFirst(150))),
            .init(aisle: "drinks", heading: "Drinks", lines: [.init(key: "x", name: "x", amounts: "", ticked: false)])
        ]).capped()
        XCTAssertEqual(big.sections.flatMap(\.lines).count, 200)
        XCTAssertEqual(big.sections.map(\.aisle), ["produce", "other"], "a section left with no line is dropped")
        let first = big.sections[0].lines[0]
        XCTAssertLessThanOrEqual(first.name.utf8.count, 80)
        XCTAssertEqual(first.name, String(repeating: "é", count: 40), "cut on a character boundary")
        XCTAssertEqual(first.note, String(repeating: "é", count: 40))
    }

    func testEmptiness() {
        XCTAssertTrue(ShoppingListSnapshot(generatedAt: .now, sections: []).isEmpty)
        XCTAssertFalse(snapshot.isEmpty)
    }

    func testTheWords() {
        XCTAssertEqual(ShoppingWatchWords.title, "Shopping")
        XCTAssertEqual(ShoppingWatchWords.noList, "Open LIFT on your phone to load the list.")
        XCTAssertEqual(ShoppingWatchWords.empty,
                       "Nothing planned for the next week, so there is nothing to buy yet.")
    }
}
