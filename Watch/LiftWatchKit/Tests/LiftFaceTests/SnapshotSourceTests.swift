import XCTest
@testable import LiftFace

/// A snapshot the system asks a complication for. In the gallery and the face
/// picker it is a sample, which is right there; anywhere else it is what the face
/// is about to show, and the system uses it, so a sample there is somebody else's
/// calories on the wrist.
final class SnapshotSourceTests: XCTestCase {
    func testAPreviewIsTheSampleAndNeverReadsTheDay() async {
        var read = false
        let entry = await SnapshotSource.resolve(isPreview: true, sample: "sample") {
            read = true
            return "real"
        }
        XCTAssertEqual(entry, "sample")
        XCTAssertFalse(read, "the gallery does not wait on a Health query")
    }

    func testAnythingElseIsTheRealDayAndNeverTheSample() async {
        var sampled = false
        let entry = await SnapshotSource.resolve(isPreview: false, sample: { () -> String in
            sampled = true
            return "sample"
        }(), real: { "real" })
        XCTAssertEqual(entry, "real")
        XCTAssertFalse(sampled)
    }

    func testADayThatCannotBeReadFallsBackToTheSampleRatherThanNothing() async {
        let entry = await SnapshotSource.resolve(isPreview: false, sample: "sample") { nil }
        XCTAssertEqual(entry, "sample", "a snapshot must answer; the timeline will correct it")
    }
}
