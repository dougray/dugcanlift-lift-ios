import XCTest
import CryptoKit
import LiftCore
@testable import Lift

/// "Show effort as RIR" (spec rule 4, item 27). The words are LiftCore's
/// `Effort`, checked against `effort-cases.json`; only the words change, and
/// RPE is what every set keeps.
final class EffortSettingTests: XCTestCase {

    private func isolatedDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "EffortSettingTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private static func fixtureData() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "effort-cases", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    func testTheFixtureIsTheKitsBytes() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "effort-cases", withExtension: "sha256"))
        let pinned = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(SHA256.hash(data: try Self.fixtureData()).map { String(format: "%02x", $0) }.joined(), pinned)
    }

    private struct Fixture: Decodable {
        let display: [Display]
        let typed: [Typed]
        struct Display: Decodable {
            let rpe: Double; let scale: String; let text: String; let inline: String; let labeled: String
        }
        struct Typed: Decodable { let typed: Double; let scale: String; let expect: Double? }
    }

    func testEveryKitCase() throws {
        let fixture = try JSONDecoder().decode(Fixture.self, from: Self.fixtureData())
        for item in fixture.display {
            let scale = EffortSetting.scale(item.scale)
            XCTAssertEqual(Effort.text(rpe: item.rpe, scale: scale), item.text, "\(item.rpe) \(item.scale)")
            XCTAssertEqual(Effort.inline(rpe: item.rpe, scale: scale), item.inline, "\(item.rpe) \(item.scale)")
            XCTAssertEqual(Effort.labeled(rpe: item.rpe, scale: scale), item.labeled, "\(item.rpe) \(item.scale)")
        }
        for item in fixture.typed {
            XCTAssertEqual(Effort.rpe(typed: item.typed, scale: EffortSetting.scale(item.scale)), item.expect,
                           "\(item.typed) \(item.scale)")
        }
    }

    func testTheSettingIsStoredOnlyWhileOn() {
        let defaults = isolatedDefaults()
        XCTAssertEqual(EffortSetting.current(defaults), .rpe)
        EffortSetting.set(.rir, in: defaults)
        XCTAssertEqual(defaults.string(forKey: EffortSetting.key), "rir")
        XCTAssertEqual(EffortSetting.current(defaults), .rir)
        EffortSetting.set(.rpe, in: defaults)
        XCTAssertNil(defaults.object(forKey: EffortSetting.key))
        XCTAssertEqual(EffortSetting.scale("junk"), .rpe)
    }

    func testAFieldShowsRIRAndStoresRPE() {
        XCTAssertEqual(EffortSetting.fieldValue(rpe: 8, scale: .rir), 2)
        XCTAssertEqual(EffortSetting.fieldValue(rpe: 8, scale: .rpe), 8)
        XCTAssertNil(EffortSetting.fieldValue(rpe: nil, scale: .rir))
        XCTAssertEqual(EffortSetting.rpe(fromField: 2, scale: .rir), 8)
        XCTAssertEqual(EffortSetting.rpe(fromField: 0, scale: .rir), 10, "Nothing left is RPE 10")
        XCTAssertNil(EffortSetting.rpe(fromField: 0, scale: .rpe), "An RPE field's 0 has always been blank")
        XCTAssertNil(EffortSetting.rpe(fromField: nil, scale: .rir))
        XCTAssertNil(EffortSetting.rpe(fromField: 11, scale: .rir))
    }

    func testASetReadsRIRAndKeepsItsRPE() {
        let set = SetEntry(orderIndex: 0, weightKg: WeightUnit.pounds.toKilograms(185), reps: 5, rpe: 8)
        XCTAssertEqual(set.display(unit: .pounds, effort: .rpe), "185 x 5 @8")
        XCTAssertEqual(set.display(unit: .pounds, effort: .rir), "185 x 5 RIR 2")
        XCTAssertEqual(set.rpe, 8)
    }
}
