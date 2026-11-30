import XCTest
import SwiftData
import LiftCore
@testable import Lift

/// `data.shoppingItems` and `data.shoppingNotes` (BACKUP-FORMAT.md): the shape
/// every LIFT and Coach build writes, and the library's merge rule -- an older
/// file never deletes anything, and what this phone holds wins.
@MainActor
final class ShoppingBackupTests: XCTestCase {
    private func makeContext() -> ModelContext { ModelContext(LiftStore.makeContainer(inMemory: true)) }
    private func isolatedDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "ShoppingBackupTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func items(in context: ModelContext) -> [AddedShoppingItem] {
        ((try? context.fetch(FetchDescriptor<AddedShoppingItem>())) ?? []).sorted { $0.text < $1.text }
    }

    private func notes(in context: ModelContext) -> [ShoppingNote] {
        ((try? context.fetch(FetchDescriptor<ShoppingNote>())) ?? []).sorted { $0.itemKey < $1.itemKey }
    }

    private func file(_ data: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["v": 1, "app": "lift", "saved": "2026-11-30", "data": data])
    }

    private func dataSection(_ file: Data) throws -> [String: Any] {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: file) as? [String: Any])
        return try XCTUnwrap(root["data"] as? [String: Any])
    }

    func testBackupRoundTripsItemsAndNotes() throws {
        let source = makeContext()
        let id = try XCTUnwrap(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
        source.insert(AddedShoppingItem(id: id, text: "Birthday candles", note: "the tall ones",
                                        addedAt: Date(timeIntervalSince1970: 1_700_000_000.123)))
        source.insert(AddedShoppingItem(text: "Bread", addedAt: Date(timeIntervalSince1970: 1_700_000_100)))
        source.insert(ShoppingNote(itemKey: "lemons", text: "unwaxed"))
        try source.save()

        let backup = try BackupStore.build(context: source, defaults: isolatedDefaults("\(#function).build"))
        let data = try dataSection(backup)
        let written = try XCTUnwrap(data["shoppingItems"] as? [[String: Any]])
        XCTAssertEqual(written.count, 2)
        XCTAssertEqual(written.first?["id"] as? String, "6f9619ff-8b86-d011-b42d-00c04fc964ff", "ids in lower case")
        XCTAssertEqual(written.first?["addedAt"] as? Int, 1_700_000_000_123, "epoch ms")
        XCTAssertEqual(written.first?["note"] as? String, "the tall ones")
        XCTAssertNil(written.last?["note"], "no note is no key")
        XCTAssertNil(written.first?["clientId"], "LIFT has one person and writes no clientId")
        let writtenNotes = try XCTUnwrap(data["shoppingNotes"] as? [[String: Any]])
        XCTAssertEqual(writtenNotes.count, 1)
        XCTAssertEqual(writtenNotes.first?["key"] as? String, "lemons")
        XCTAssertEqual(writtenNotes.first?["text"] as? String, "unwaxed")
        XCTAssertNil(data["shopping"], "ticks are never backed up")

        let target = makeContext()
        let result = BackupStore.restore(context: target, from: backup, defaults: isolatedDefaults())
        XCTAssertTrue(result.ok)
        let back = items(in: target)
        XCTAssertEqual(back.map(\.text), ["Birthday candles", "Bread"])
        XCTAssertEqual(back.first?.id, id)
        XCTAssertEqual(back.first?.note, "the tall ones")
        XCTAssertEqual(back.first?.addedAt.timeIntervalSince1970 ?? 0, 1_700_000_000.123, accuracy: 0.0005)
        XCTAssertNil(back.last?.note)
        XCTAssertEqual(notes(in: target).map(\.text), ["unwaxed"])
        XCTAssertNil(BackupStore.storedForeignData()["shoppingItems"],
                     "a section this app stores is not also held as foreign data")

        // Restoring the same file again adds nothing.
        _ = BackupStore.restore(context: target, from: backup, defaults: isolatedDefaults("\(#function).again"))
        XCTAssertEqual(items(in: target).count, 2)
        XCTAssertEqual(notes(in: target).count, 1)
    }

    func testEmptySectionsAreLeftOut() throws {
        let data = try dataSection(try BackupStore.build(context: makeContext(), defaults: isolatedDefaults()))
        XCTAssertNil(data["shoppingItems"])
        XCTAssertNil(data["shoppingNotes"])
    }

    func testOlderBackupNeverDeletesAnItem() throws {
        let old = makeContext()
        ShoppingListEdits.add("Eggs", in: old)
        let oldFile = try BackupStore.build(context: old, defaults: isolatedDefaults("\(#function).build"))

        let phone = makeContext()
        ShoppingListEdits.add("Milk", in: phone)
        _ = BackupStore.restore(context: phone, from: oldFile, defaults: isolatedDefaults())
        XCTAssertEqual(items(in: phone).map(\.text), ["Eggs", "Milk"])

        // And a file that has no section at all changes nothing.
        let empty = try file(["food": []])
        _ = BackupStore.restore(context: phone, from: empty, defaults: isolatedDefaults("\(#function).empty"))
        XCTAssertEqual(items(in: phone).map(\.text), ["Eggs", "Milk"])
    }

    func testTheCopyOnThisPhoneWins() throws {
        let id = UUID()
        let phone = makeContext()
        phone.insert(AddedShoppingItem(id: id, text: "Oat milk", note: "barista", addedAt: .now))
        phone.insert(ShoppingNote(itemKey: "lemons", text: "unwaxed"))
        try phone.save()

        let backup = try file([
            "shoppingItems": [["id": id.uuidString, "text": "Milk", "note": "old", "addedAt": 1_000]],
            "shoppingNotes": [["key": "lemons", "text": "any"], ["key": "limes", "text": "ripe"]]
        ])
        _ = BackupStore.restore(context: phone, from: backup, defaults: isolatedDefaults())

        let back = items(in: phone)
        XCTAssertEqual(back.count, 1, "an upper-case id is the same item")
        XCTAssertEqual(back.first?.text, "Oat milk")
        XCTAssertEqual(back.first?.note, "barista")
        XCTAssertEqual(notes(in: phone).map(\.itemKey), ["lemons", "limes"])
        XCTAssertEqual(notes(in: phone).map(\.text), ["unwaxed", "ripe"])
    }

    func testJunkIsSkippedAndAMissingTimeIsTheRestore() throws {
        let restoreTime = Date(timeIntervalSince1970: 1_800_000_000)
        let context = makeContext()
        let added = BackupStore.restoreShopping(
            items: [
                ["text": "no id"],
                ["id": "", "text": "blank id"],
                ["id": UUID().uuidString, "text": "   "],
                ["id": UUID().uuidString],
                "not a row",
                ["id": "web-fallback-7", "text": "Pears", "addedAt": true],
                ["id": UUID().uuidString, "text": "Plums", "note": "  "]
            ],
            notes: [
                ["key": "", "text": "no key"],
                ["key": "figs", "text": "  "],
                ["key": "dates", "text": "medjool"],
                42
            ],
            context: context, now: restoreTime)
        XCTAssertEqual(added, 3)
        let back = items(in: context)
        XCTAssertEqual(back.map(\.text), ["Pears", "Plums"])
        XCTAssertEqual(back.first?.addedAt, restoreTime, "an addedAt that is not a number is the restore's time")
        XCTAssertEqual(back.first?.id, BackupStore.recordID("web-fallback-7"),
                       "an id that is not a UUID derives a stable one")
        XCTAssertNil(back.last?.note, "a blank note is no note")
        XCTAssertEqual(notes(in: context).map(\.itemKey), ["dates"])
    }

    func testAFileWrittenBeforeThisRestoresUnchanged() throws {
        let context = makeContext()
        let before = try file([
            "food": [["id": UUID().uuidString, "name": "Toast", "calories": 90, "proteinG": 3,
                      "carbsG": 15, "fatG": 1, "date": "2026-11-01", "meal": "breakfast"]]
        ])
        let result = BackupStore.restore(context: context, from: before, defaults: isolatedDefaults())
        XCTAssertTrue(result.ok)
        XCTAssertEqual(result.added, 1)
        XCTAssertTrue(items(in: context).isEmpty)
        XCTAssertTrue(notes(in: context).isEmpty)
    }

    /// A build before V12 held a file's shopping sections as foreign data. That
    /// copy is never written out in place of the list this phone keeps.
    func testAHeldForeignCopyIsDroppedNotWrittenBack() throws {
        let held = ["shoppingItems": [["id": UUID().uuidString, "text": "Stale"]]]
        let saved = UserDefaults.standard.data(forKey: BackupStore.foreignDataKey)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: BackupStore.foreignDataKey) }
            else { UserDefaults.standard.removeObject(forKey: BackupStore.foreignDataKey) }
        }
        UserDefaults.standard.set(try JSONSerialization.data(withJSONObject: held), forKey: BackupStore.foreignDataKey)
        let data = try dataSection(try BackupStore.build(context: makeContext(), defaults: isolatedDefaults()))
        XCTAssertNil(data["shoppingItems"])
    }
}
