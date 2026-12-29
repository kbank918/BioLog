import XCTest
import WhoopProtocol
import WhoopStore
@testable import StrandAnalytics

/// A day without a scored night is measured from the last resting heart rate, not from 60. Twin: Kotlin
/// `LastRestingHrTest`.
final class LastRestingHRTests: XCTestCase {
    private func d(_ day: String, _ rhr: Int?) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: rhr, avgHrv: nil, recovery: nil, strain: nil, exerciseCount: nil)
    }

    func testUsesTheNewestMeasuredValueNeverALaterOne() {
        let days = [d("2026-06-04", 80), d("2026-06-01", 70), d("2026-06-02", 75), d("2026-06-03", nil)]
        XCTAssertEqual(StrainScorer.lastRestingHR(days, on: "2026-06-03"), 75)
        XCTAssertEqual(StrainScorer.lastRestingHR(days, on: "2026-06-01"), 70)
        XCTAssertNil(StrainScorer.lastRestingHR(days, on: "2026-05-31"))
        // The engine lists this pass's own nights before the stored rows.
        XCTAssertEqual(StrainScorer.lastRestingHR([d("2026-06-02", 50)] + days, on: "2026-06-02"), 50)
    }

    func testADayWithoutANightIsScoredFromIt() throws {
        let start = AnalyticsEngine.dayStartUtcSeconds("2026-06-03")
        let hr = (0..<(4 * 3_600)).map { HRSample(ts: start + 10 * 3_600 + $0, bpm: 100) }
        func scored(_ last: Double?) -> DailyMetric {
            AnalyticsEngine.analyzeDay(day: "2026-06-03", hr: hr, profile: UserProfile(), maxHROverride: 190,
                                       effortMethod: .whoop, lastRestingHR: last).daily
        }
        func want(_ rest: Double) throws -> Double {
            try XCTUnwrap(StrainScorer.strain(hr, maxHR: 190, restingHR: rest, method: .whoop,
                                              sex: UserProfile().sex))
        }
        XCTAssertNil(scored(50).restingHr)
        let measured = try XCTUnwrap(scored(50).strain), unmeasured = try XCTUnwrap(scored(nil).strain)
        XCTAssertEqual(measured, try want(50), accuracy: 1e-9)
        XCTAssertEqual(unmeasured, try want(StrainScorer.defaultRestingHR), accuracy: 1e-9)
        XCTAssertGreaterThan(abs(measured - unmeasured), 0.1)
        XCTAssertEqual(try XCTUnwrap(scored(50).activeKcalEst),
                       Calories.estimateDayCalories(hr, profile: UserProfile(), hrmax: 190, restingHR: 50),
                       accuracy: 1e-9)
    }
}
