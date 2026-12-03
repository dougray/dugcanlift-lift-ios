import XCTest
import LiftCore
@testable import Lift

/// "Import from a photo" (LIFT superproject,
/// `docs/superpowers/plans/2026-11-12-recime-1-photo-import.md`, Task 7): what
/// the caption box and the line under it do while pictures are read.
final class PhotoImportTests: XCTestCase {

    func testTheWords() {
        XCTAssertEqual(PhotoImport.row, "Import from a photo")
        XCTAssertEqual(PhotoImport.reading, "Reading the photo…")
        XCTAssertEqual(PhotoImport.nothingRead,
                       "Couldn't read any text in that photo. Try a clearer or closer one.")
        XCTAssertEqual(PhotoImport.checkNumbers, "Check the numbers. A photo can misread them.")
    }

    func testCancellingThePickerChangesNothing() {
        var photo = PhotoImport()
        photo.picked(count: 0)
        XCTAssertEqual(photo.phase, .idle)
        XCTAssertNil(photo.boxText)
        XCTAssertNil(photo.note)
    }

    func testOnlyAllEmptyIsAFailure() {
        var photo = PhotoImport()
        photo.picked(count: 2)
        photo.finished(text: " \n")
        XCTAssertEqual(photo.phase, .nothingRead)
        XCTAssertEqual(photo.note, PhotoImport.nothingRead)
        XCTAssertNil(photo.boxText, "the box keeps what it had")
        XCTAssertEqual(PhotoRecipeText.join([[[" "]], [["Serves 4"]]]), "Serves 4",
                       "a blank picture beside a caption is not a failure")
    }

    func testTextReplacesTheBox() {
        var photo = PhotoImport()
        photo.picked(count: 1)
        XCTAssertEqual(photo.note, PhotoImport.reading)
        photo.finished(text: "2 eggs")
        XCTAssertEqual(photo.boxText, "2 eggs")
        XCTAssertEqual(photo.note, PhotoImport.checkNumbers)
    }

    func testNoSecondPickWhileReading() {
        var photo = PhotoImport()
        photo.picked(count: 1)
        XCTAssertFalse(photo.canPick)
        photo.picked(count: 3)
        XCTAssertEqual(photo.phase, .reading)
        photo.finished(text: "Toast")
        XCTAssertTrue(photo.canPick)
    }

    func testPicturesJoinInOrderWithABlankLineBetween() {
        XCTAssertEqual(PhotoRecipeText.join([[["  2 eggs ", ""], ["Mix well"]], [["Serves 2"]]]),
                       "2 eggs\n\nMix well\n\nServes 2")
    }
}
