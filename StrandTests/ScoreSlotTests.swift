import XCTest
import WhoopStore
@testable import Strand

final class ScoreSlotTests: XCTestCase {
    private let latest = "2026-12-23" // a Wednesday

    private func day(_ key: String, recovery: Double? = nil, strain: Double? = nil) -> DailyMetric {
        DailyMetric(day: key, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: nil, avgHrv: nil, recovery: recovery, strain: strain, exerciseCount: nil)
    }

    func testWindowsStartWhereTheirLabelSays() {
        XCTAssertEqual(ChartRange.day.start(latest), "2026-12-17")
        XCTAssertEqual(ChartRange.week.start(latest), "2026-11-02") // a Monday, eight weeks with this one
        XCTAssertEqual(ChartRange.month.start(latest), "2026-11-24")
        XCTAssertEqual(ChartRange.year.start(latest), "2026-01-01")
        XCTAssertEqual(ChartRange.year.next("2026-12-01"), "2027-01-01")
    }

    func testADayWithoutScoresKeepsItsPlaceBetweenTwoThatHaveThem() {
        let slots = ScoreSlot.slots(.day, latest: latest, days: [
            day("2026-12-19", recovery: 50), day("2026-12-20"), day("2026-12-21", strain: 40),
        ])
        XCTAssertEqual(slots, [
            ScoreSlot(day: "2026-12-19", recovery: 50, strain: nil),
            ScoreSlot(day: "2026-12-20", recovery: nil, strain: nil),
            ScoreSlot(day: "2026-12-21", recovery: nil, strain: 40),
        ])
    }

    func testAMetricIsWindowedFromItsNewestReadingAndAveragedPerBucket() {
        let readings: [(day: String, value: Double)] = [
            ("2025-11-30", 1), ("2026-10-30", 10), ("2026-11-02", 20), ("2026-12-21", 30), ("2026-12-23", 50),
        ]
        XCTAssertEqual(ChartRange.month.window(readings).map(\.day), ["2026-12-21", "2026-12-23"])
        XCTAssertEqual(ChartRange.week.averaged(ChartRange.week.window(readings)).map(\.value), [20, 40])
        XCTAssertEqual(ChartRange.year.averaged(ChartRange.year.window(readings)).map(\.day),
                       ["2026-10-01", "2026-11-01", "2026-12-01"])
        XCTAssertTrue(ChartRange.month.window([]).isEmpty)
    }

    func testWeeksAndMonthsAreAverages() {
        let days = [day("2026-12-14", recovery: 40), day("2026-12-20", recovery: 60), day("2026-12-21", recovery: 80)]
        XCTAssertEqual(ScoreSlot.slots(.week, latest: latest, days: days).map(\.recovery), [50, 80])
        XCTAssertEqual(ScoreSlot.slots(.year, latest: latest, days: days).map(\.recovery), [60])
    }
}
