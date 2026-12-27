import XCTest
import WhoopStore
import StrandAnalytics
@testable import Strand

final class SleepPageLogicTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    func testBedtimeBeforeMidnightCountsBackwards() {
        let h = 3600
        // 22:30 to 06:30, then 00:30 to 08:30.
        let plan = SleepSchedule([(22 * h + 1800, 30 * h + 1800), (48 * h + 1800, 56 * h + 1800)], calendar: utc)
        XCTAssertEqual(plan.nights.map(\.bedHour), [-1.5, 0.5])
        XCTAssertEqual(plan.typicalBed, -0.5)
        XCTAssertEqual(plan.typicalWake, 7.5)
        XCTAssertEqual(plan.spreadMin, 60, accuracy: 0.001)
    }

    func testHeartRateHasNoValueInAGap() {
        let hr = [HRBucket(ts: 600, bpm: 52.4, minBpm: 50, maxBpm: 54), HRBucket(ts: 660, bpm: 55, minBpm: 55, maxBpm: 55)]
        XCTAssertEqual(nightHeartRate(hr, at: 659), 52)
        XCTAssertEqual(nightHeartRate(hr, at: 719), 55)
        XCTAssertNil(nightHeartRate(hr, at: 720))
        XCTAssertNil(nightHeartRate(hr, at: 599))
    }

    func testPeriodCountsBackFromTheNewestDay() {
        let days = ["2026-01-01", "2026-01-25", "2026-01-31"]
        let metric: SleepModel.Metric = (latest: 80, latestDay: nil, typical: 75, series: [70, 75, 80], days: days)
        XCTAssertEqual(SleepMetricSheet.points(metric, .week).map(\.value), [75, 80])
        XCTAssertEqual(SleepMetricSheet.points(metric, .month).map(\.value), [75, 80])
        XCTAssertEqual(SleepMetricSheet.points(metric, .all).count, 3)
    }

    func testDurationText() {
        XCTAssertEqual(sleepDurationText(45), String(localized: "\(45)m"))
        XCTAssertEqual(sleepDurationText(472), String(localized: "\(7)h \(52)m"))
    }
}
