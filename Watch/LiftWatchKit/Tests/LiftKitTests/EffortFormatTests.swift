import XCTest
import CryptoKit
import LiftKit
import LiftSync

/// Effort as RIR on the watch (LIFT superproject spec
/// `2026-12-02-train-from-alpha-progression-design.md`, rule 4 and item 27).
/// `PlanFormat`'s effort words are a port of LiftCore's `Effort`, which this
/// package does not link, so they are checked against the kit's own
/// `effort-cases.json`, copied here byte for byte with its `.sha256`.
final class EffortFormatTests: XCTestCase {

    private func fixtureData() throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "effort-cases", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    func testTheFixtureIsTheKitsBytes() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "effort-cases", withExtension: "sha256"))
        let pinned = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(SHA256.hash(data: try fixtureData()).map { String(format: "%02x", $0) }.joined(), pinned)
    }

    private struct Fixture: Decodable {
        let display: [Display]
        struct Display: Decodable {
            let rpe: Double; let scale: String; let text: String; let inline: String; let labeled: String
        }
    }

    func testEveryKitDisplayCase() throws {
        let fixture = try JSONDecoder().decode(Fixture.self, from: fixtureData())
        XCTAssertFalse(fixture.display.isEmpty)
        for item in fixture.display {
            let rir = item.scale == "rir"
            XCTAssertEqual(PlanFormat.effortText(item.rpe, rir: rir), item.text, "\(item.rpe) \(item.scale)")
            XCTAssertEqual(PlanFormat.effortInline(item.rpe, rir: rir), item.inline, "\(item.rpe) \(item.scale)")
            XCTAssertEqual(PlanFormat.effortLabeled(item.rpe, rir: rir), item.labeled, "\(item.rpe) \(item.scale)")
        }
    }

    func testTheStepperReadsRIRFourToZeroForRPESixToTen() {
        let steps = stride(from: 6.0, through: 10, by: 0.5).map { PlanFormat.effortText($0, rir: true) }
        XCTAssertEqual(steps, ["4", "3.5", "3", "2.5", "2", "1.5", "1", "0.5", "0"])
        XCTAssertEqual(PlanFormat.effortLabel(rir: true), "RIR")
        XCTAssertEqual(PlanFormat.effortLabel(rir: false), "RPE")
    }

    func testAPrescriptionAndALoggedSetReadRIRAndKeepRPE() {
        let set = PrescribedSet(weightKg: 100, reps: 5, rpe: 8, restSeconds: nil)
        XCTAssertEqual(set.summary(unit: .kilograms), "100 x 5 @8")
        XCTAssertEqual(set.summary(unit: .kilograms, rir: true), "100 x 5 RIR 2")
        XCTAssertEqual(set.rpe, 8)
        let last = LastPerformed(weightKg: 100, reps: 5, rpe: 8.5, performedOn: "2026-12-01")
        XCTAssertEqual(last.summary(unit: .kilograms, rir: true), "100x5 RIR 1.5")
    }
}
