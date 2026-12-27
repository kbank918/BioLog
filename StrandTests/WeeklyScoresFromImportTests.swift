import XCTest
import WhoopStore
@testable import Strand

/// Imported WHOOP days are enough for the weekly scores; the strap does not have to record first.
/// Twin of the Android WeeklyScoresFromImportTest.
@MainActor
final class WeeklyScoresFromImportTests: XCTestCase {
    private let profile = IntelligenceEngine.WeeklyProfile(age: 30, sex: "male", waistCm: 0, heightCm: 175, weightKg: 70)

    private func day(_ key: String, hrv: Double? = 90, sleep: Double? = 460) -> DailyMetric {
        DailyMetric(day: key, totalSleepMin: sleep, efficiency: 0.95, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: 53, avgHrv: hrv, recovery: nil, strain: 45, exerciseCount: nil)
    }

    /// Four full weeks, Saturday 21 November to Friday 18 December 2026.
    private var imported: [DailyMetric] {
        (21...30).map { day("2026-11-\($0)") } + (1...18).map { day(String(format: "2026-12-%02d", $0)) }
    }

    func testImportedDaysAloneGiveVitality() {
        let rows = IntelligenceEngine.vitalityRows(gateDays: Array(imported.suffix(7)), profile: profile,
                                                   satKey: "2026-12-19", today: "2026-12-19")
        XCTAssertEqual(rows.map(\.key), ["vitality", "body_age"])
    }

    func testEveryFinishedWeekGetsItsOwnPoint() {
        let rows = IntelligenceEngine.weeklyHistoryRows(days: imported + [day("2026-12-19"), day("2026-12-20")],
                                                        profile: profile, newestDay: "2026-12-22")
        let weeks = ["2026-11-21", "2026-11-28", "2026-12-05", "2026-12-12"]
        for key in ["vitality", "body_age", "fitness_age", "vo2max_est"] {
            XCTAssertEqual(rows.points.filter { $0.key == key }.map(\.day), weeks, key)
        }
        XCTAssertEqual(rows.provenance.map(\.day), weeks)
    }

    func testAWeekWithTooLittleDataGetsNoPoint() {
        XCTAssertTrue(IntelligenceEngine.weeklyHistoryRows(
            days: [day("2026-12-12", hrv: nil, sleep: nil)], profile: profile, newestDay: "2026-12-22").points.isEmpty)
    }
}
