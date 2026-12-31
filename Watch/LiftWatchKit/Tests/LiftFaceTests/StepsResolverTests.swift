import XCTest
@testable import LiftFace

/// Steps are never a confident zero. `0 steps` is shown only once a read has
/// worked on this watch, because HealthKit hides a refusal: a denied app reads
/// the same "no data" as a person who has not moved.
final class StepsResolverTests: XCTestCase {
    private let today = "2026-12-29"

    private func reading(_ request: StepsReading.Request = .asked, sum: Double? = nil, failed: Bool = false) -> StepsReading {
        StepsReading(request: request, sum: sum, failed: failed)
    }

    func testNotYetAskedIsNeverZero() {
        for everRead in [false, true] {
            XCTAssertEqual(StepsResolver.state(reading(.shouldRequest), todayKey: today, cache: nil, everRead: everRead),
                           .needsPermission)
        }
        XCTAssertEqual(StepsResolver.state(reading(.shouldRequest, sum: 500), todayKey: today, cache: nil, everRead: true),
                       .needsPermission, "a sum with no permission asked is not trusted")
    }

    func testASumIsACount() {
        XCTAssertEqual(StepsResolver.state(reading(sum: 6240.9), todayKey: today, cache: nil, everRead: false), .count(6240))
    }

    func testNoValueEverReadStaysAllowInLIFT() {
        XCTAssertEqual(StepsResolver.state(reading(sum: nil), todayKey: today, cache: nil, everRead: false), .needsPermission)
        XCTAssertEqual(StepsResolver.state(reading(.unknown, sum: nil), todayKey: today, cache: nil, everRead: false), .needsPermission)
    }

    func testNoValueAfterOneWasReadIsAZeroCount() {
        XCTAssertEqual(StepsResolver.state(reading(sum: nil), todayKey: today, cache: nil, everRead: true), .count(0))
    }

    func testNoValueAfterTodayWasAlreadyCountedIsNotAZero() {
        // Steps only add up through a day: a count of 4,100 this morning and "no
        // data" now means access was taken away, not that the person un-walked.
        XCTAssertEqual(StepsResolver.state(reading(sum: nil), todayKey: today,
                                           cache: (dayKey: today, count: 4_100), everRead: true), .unknown)
        XCTAssertEqual(StepsResolver.state(reading(sum: nil), todayKey: today,
                                           cache: (dayKey: today, count: 0), everRead: true), .count(0))
        XCTAssertEqual(StepsResolver.state(reading(sum: nil), todayKey: today,
                                           cache: (dayKey: "2026-12-28", count: 9_000), everRead: true), .count(0),
                       "yesterday's count says nothing about today")
    }

    func testAQueryErrorUsesTodaysCache() {
        XCTAssertEqual(StepsResolver.state(reading(failed: true), todayKey: today,
                                           cache: (dayKey: today, count: 4100), everRead: true), .count(4100))
    }

    func testAQueryErrorWithNoCacheLeavesTheLineOut() {
        XCTAssertEqual(StepsResolver.state(reading(failed: true), todayKey: today, cache: nil, everRead: true), .unknown)
    }

    func testStepsFromYesterdaysCacheAreIgnored() {
        XCTAssertEqual(StepsResolver.state(reading(failed: true), todayKey: today,
                                           cache: (dayKey: "2026-12-28", count: 9000), everRead: true), .unknown)
    }

    func testNonFiniteOrNegativeSumsAreNotACount() {
        XCTAssertEqual(StepsResolver.state(reading(sum: .nan), todayKey: today, cache: nil, everRead: true), .count(0))
        XCTAssertEqual(StepsResolver.state(reading(sum: -5), todayKey: today, cache: nil, everRead: true), .count(0))
    }
}

/// A count the face holds in memory belongs to the day it was read, so a watch
/// woken after midnight does not show yesterday's walk until the new read ends.
final class StepsForDayTests: XCTestCase {
    func testACountIsShownOnItsOwnDay() {
        let held = StepsForDay(dayKey: "2026-12-29", state: .count(8_200))
        XCTAssertEqual(held.state(onDay: "2026-12-29"), .count(8_200))
    }

    func testYesterdaysCountIsUnknownToday() {
        let held = StepsForDay(dayKey: "2026-12-29", state: .count(8_200))
        XCTAssertEqual(held.state(onDay: "2026-12-30"), .unknown)
    }

    func testAPermissionLineSurvivesTheNewDay() {
        // "Allow in LIFT" is about the watch, not the day.
        let held = StepsForDay(dayKey: "2026-12-29", state: .needsPermission)
        XCTAssertEqual(held.state(onDay: "2026-12-30"), .needsPermission)
    }
}
