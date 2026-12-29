import XCTest
import WhoopStore
@testable import StrandAnalytics

/// Twin of the Android WhoopSleepModelTest.
final class WhoopSleepModelTests: XCTestCase {
    private func d(_ day: String, _ slept: Double?, _ effort: Double? = nil, efficiency: Double? = nil) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: slept, efficiency: efficiency, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil, strain: effort, exerciseCount: nil)
    }

    func testAShortNightCarriesDebtIntoTheNextNightsNeed() throws {
        let n = WhoopSleepModel.run([d("2026-06-01", 360), d("2026-06-02", 480), d("2026-06-03", 500)])
        XCTAssertEqual(try XCTUnwrap(n["2026-06-01"]).needMin, 438, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(n["2026-06-02"]).debtMin, 0.53 * 78, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(n["2026-06-02"]).needMin, 438 + 0.53 * 78, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(n["2026-06-03"]).debtMin, 0, accuracy: 1e-9)   // 480 covered need + debt
    }

    func testYesterdaysStrainAndNapsMoveTonightsNeed() throws {
        // Effort 100 = strain 21 on WHOOP's scale: +21 x 4.25 min; a 30-min nap that day: -30 min.
        let n = WhoopSleepModel.run([d("2026-06-01", 540, 100), d("2026-06-02", 500, 0)], napMinByDay: ["2026-06-01": 30])
        XCTAssertEqual(try XCTUnwrap(n["2026-06-02"]).needMin, 438 + 21 * 4.25 - 30, accuracy: 1e-9)
    }

    func testAMissingNightHoldsDebtAndNeedHasAFloor() throws {
        let n = WhoopSleepModel.run([d("2026-06-01", 300), d("2026-06-02", nil), d("2026-06-03", 600)],
                                    napMinByDay: ["2026-06-02": 400])
        XCTAssertEqual(try XCTUnwrap(n["2026-06-02"]).debtMin, try XCTUnwrap(n["2026-06-03"]).debtMin, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(n["2026-06-03"]).needMin, WhoopSleepModel.minNeedMin, accuracy: 1e-9)
    }

    func testTonightCarriesLastNightsShortfallAndIsWhatThatNightIsLaterScoredAgainst() throws {
        let days = [d("2026-06-01", 480, 40), d("2026-06-02", 204, 60)]
        let tonight = WhoopSleepModel.tonight(days)
        let later = WhoopSleepModel.run(days + [d("2026-06-03", 400)])
        XCTAssertEqual(later["2026-06-03"], tonight)
        XCTAssertEqual(tonight.debtMin, 0.53 * (try XCTUnwrap(later["2026-06-02"]).needMin - 204), accuracy: 1e-9)
        XCTAssertEqual(tonight.needMin, 438 + tonight.debtMin + 4.25 * 0.21 * 60, accuracy: 1e-9)
        // A row opened after midnight, before the sleep: that row's own night is still the one to come.
        XCTAssertEqual(WhoopSleepModel.tonight(days + [d("2026-06-03", nil, 1)]).debtMin, tonight.debtMin, accuracy: 1e-9)
        XCTAssertEqual(WhoopSleepModel.tonight([]).needMin, WhoopSleepModel.baseNeedMin, accuracy: 1e-9)
    }

    func testTodaysRisingStrainKeepsTheCacheSignatureButAChangedNightDoesNot() {
        func history(_ todayEffort: Double, _ lastSleep: Double) -> [DailyMetric] {
            [d("2026-06-01", 450), d("2026-06-02", lastSleep, 50), d("2026-06-03", 450, todayEffort)]
        }
        func need(_ todayEffort: Double, _ lastSleep: Double = 450) -> WhoopSleepModel.NeedHours {
            WhoopSleepModel.NeedHours(days: history(todayEffort, lastSleep), napMinByDay: [:], fallback: 8)
        }
        XCTAssertEqual(need(20).signature, need(35).signature)
        XCTAssertNotEqual(need(20).signature, need(20, 300).signature)
        // A first sync in the morning scores a day with no row yet: it gets its own need, not the fallback.
        XCTAssertEqual(need(35).at("2026-06-04"), WhoopSleepModel.tonight(history(35, 450)).needMin / 60, accuracy: 1e-9)
        XCTAssertEqual(need(35).at("2026-01-01"), 8, accuracy: 1e-9)
    }

    private let day0 = 1_780_272_000   // 2026-06-01 00:00 UTC

    private func s(_ day: Int, _ fromMin: Int, _ toMin: Int, stage: String? = nil) -> CachedSleepSession {
        let start = day0 + day * 86_400 + fromMin * 60, end = day0 + day * 86_400 + toMin * 60
        return CachedSleepSession(startTs: start, endTs: end, efficiency: nil, restingHr: nil, avgHrv: nil,
                                  stagesJSON: stage.map { "[{\"start\":\(start),\"end\":\(end),\"stage\":\"\($0)\"}]" })
    }

    func testConsistencyComparesTheNightWithTheFourBeforeItAndIgnoresNaps() throws {
        func score(_ sleeps: [CachedSleepSession]) -> [String: Double] {
            WhoopSleepModel.consistencyByDay(sleeps, offsetSec: 0, habitualMidsleepSec: nil)
        }
        let same = (0...4).map { s($0, 60, 540) }
        XCTAssertEqual(try XCTUnwrap(score(same)["2026-06-05"]), -1.113 + 2.011, accuracy: 1e-9)
        // Two hours later than the other four: 240 of 1440 minutes differ from each of them.
        let late = Array(same.dropLast()) + [s(4, 180, 660)]
        XCTAssertEqual(try XCTUnwrap(score(late)["2026-06-05"]), -1.113 + 2.011 * (1 - 240.0 / 1440), accuracy: 1e-9)
        // An afternoon nap is not a bedtime.
        XCTAssertEqual(score(same), score(same + [s(3, 17 * 60, 18 * 60)]))
        XCTAssertEqual(Set(score(same).keys), ["2026-06-03", "2026-06-04", "2026-06-05"])
    }

    func testNapMinutesLeaveOutTheMainNight() {
        let sleeps = [s(1, 0, 420, stage: "light"), s(1, 14 * 60, 14 * 60 + 45, stage: "light")]
        let naps = WhoopSleepModel.napMinutesByDay(sleeps, offsetSec: 0, habitualMidsleepSec: nil)
        XCTAssertEqual(naps, ["2026-06-02": 45])
    }

    func testSurfacesThatHoldOnlyTheDaysCountTheStoredNaps() throws {
        let days = [d("2026-06-01", 440, 48, efficiency: 0.9), d("2026-06-02", 390, 40, efficiency: 0.9)]
        let naps = ["2026-06-01": 90.0, "2026-06-02": 30.0]
        let without = try XCTUnwrap(WhoopSleepModel.rest(days[1], days: days))
        let want = try XCTUnwrap(WhoopSleepModel.rest(days[1], days: days, napMinByDay: naps))
        XCTAssertGreaterThan(abs(want - without), 3)
        WhoopSleepModel.storedNapMinutes = naps
        defer { WhoopSleepModel.storedNapMinutes = [:] }
        XCTAssertEqual(try XCTUnwrap(WhoopSleepModel.rest(days[1], days: days)), want, accuracy: 1e-9)
        XCTAssertEqual(WhoopSleepModel.restByDay(days, days: days),
                       WhoopSleepModel.restByDay(days, days: days, napMinByDay: naps))
        XCTAssertEqual(WhoopSleepModel.run(days), WhoopSleepModel.run(days, napMinByDay: naps))
        XCTAssertEqual(WhoopSleepModel.tonight(days), WhoopSleepModel.tonight(days, napMinByDay: naps))
    }

    func testTheSleepScoreUsesTheNightsOwnNeed() throws {
        let days = [d("2026-06-01", 204, 60, efficiency: 0.9), d("2026-06-02", 440, 30, efficiency: 0.9)]
        let need = try XCTUnwrap(WhoopSleepModel.run(days)["2026-06-02"]).needMin / 60
        let want = try XCTUnwrap(AnalyticsEngine.Rest.composite(daily: days[1], needHours: need))
        XCTAssertEqual(try XCTUnwrap(WhoopSleepModel.rest(days[1], days: days)), want, accuracy: 1e-9)
        XCTAssertGreaterThan(abs(want - (try XCTUnwrap(AnalyticsEngine.Rest.composite(daily: days[1])))), 5)
    }
}
