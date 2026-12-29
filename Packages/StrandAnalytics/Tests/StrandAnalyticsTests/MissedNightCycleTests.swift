import XCTest
@testable import StrandAnalytics

/// A night without a main sleep must not glue its day to the day before it. Twin: Kotlin `MissedNightCycleTest`.
final class MissedNightCycleTests: XCTestCase {
    /// Monday 2026-06-01 is day 1; UTC.
    private func at(_ day: Int, _ hours: Double) -> Int {
        1_780_272_000 + (day - 1) * 86_400 + Int(hours * 3_600)
    }

    private func night(_ day: Int, _ from: Double, _ hours: Double) -> PhysiologicalSteps.SleepBlock {
        PhysiologicalSteps.SleepBlock(onset: at(day, from), end: at(day, from + hours))
    }

    /// Each day's cycle as [start, end], built from its sleeps the way the engine does it.
    private func cycles(_ sleeps: [PhysiologicalSteps.SleepBlock], now: Int, tz: Int = 0) -> [String: [Int]] {
        var boundaries: [PhysiologicalSteps.CycleBoundary] = []
        var days: [String: String] = [:]
        var owners: [String: String] = [:]
        for (day, blocks) in Dictionary(grouping: sleeps, by: { AnalyticsEngine.dayString($0.end, offsetSec: tz) }) {
            let main = PhysiologicalSteps.classifyForCycle(blocks, offsetSec: tz, habitualMidsleepSec: nil)
                .filter { $0.kind == .mainSleep }
            guard let onset = main.map(\.effectiveOnset).min() else { continue }
            boundaries.append(PhysiologicalSteps.CycleBoundary(sleepId: "\(onset)", onset: onset))
            days["\(onset)"] = day
            owners["\(onset)"] = "strap"
        }
        PhysiologicalSteps.addMissedNights(&boundaries, dayById: &days, ownerById: &owners, now: now, offsetSec: tz)
        var out: [String: [Int]] = [:]
        for window in PhysiologicalSteps.cycleWindows(boundaries, now: now) where owners[window.sleepId] != nil {
            if let day = days[window.sleepId] { out[day] = [window.onset, window.endExclusive] }
        }
        return out
    }

    func testAMissedNightInTheMiddleGetsItsOwnDay() {
        XCTAssertEqual(cycles([night(1, 23, 8), night(3, 23, 8)], now: at(4, 20)),
                       ["2026-06-02": [at(1, 23), at(3, 0)],
                        "2026-06-03": [at(3, 0), at(3, 23)],
                        "2026-06-04": [at(3, 23), at(4, 20)]])
    }

    func testANightThatStartsAfterMidnightKeepsItsOwnDay() {
        XCTAssertEqual(cycles([night(2, 5, 8), night(4, 5, 8)], now: at(4, 20)),
                       ["2026-06-02": [at(2, 5), at(3, 0)],
                        "2026-06-03": [at(3, 0), at(4, 5)],
                        "2026-06-04": [at(4, 5), at(4, 20)]])
    }

    func testALateSleeperAndAFlightEastKeepTheDayWithoutANight() {
        // Asleep from 06:30 to 14:00: the day after has its midnight only ten hours later.
        let late = cycles([night(2, 6.5, 7.5), night(4, 6.5, 7.5)], now: at(4, 20))
        XCTAssertEqual(late["2026-06-03"], [at(3, 0), at(4, 6.5)])
        // Last night in London, none on the plane, to bed at 22:00 in Bangkok: 39.5 hours, but two days.
        let east = cycles([night(2, 23.5, 8), night(4, 15, 8)], now: at(5, 6), tz: 7 * 3_600)
        XCTAssertEqual(east["2026-06-04"], [at(3, 17), at(4, 15)])
    }

    func testTwoMissedNightsAtTheEndGiveTwoDaysAndTheNewDayStartsAtFour() {
        let lastNight = [night(1, 23, 8)]
        XCTAssertEqual(cycles(lastNight, now: at(3, 14)).keys.sorted(), ["2026-06-02"], "39 h: still open")
        let beforeFour = cycles(lastNight, now: at(4, 3))
        XCTAssertEqual(beforeFour.keys.sorted(), ["2026-06-02", "2026-06-03"])
        XCTAssertEqual(beforeFour["2026-06-03"], [at(3, 0), at(4, 3)])
        let got = cycles(lastNight, now: at(4, 10))
        XCTAssertEqual(got["2026-06-03"], [at(3, 0), at(4, 0)])
        XCTAssertEqual(got["2026-06-04"], [at(4, 0), at(4, 10)])
    }

    func testANormalWeekIsUntouched() {
        let week = (1...7).map { night($0, $0 % 2 == 0 ? 22 : 25.5, 8) }
        let now = at(8, 21)
        let got = cycles(week, now: now)
        let days = (2...8).map { "2026-06-0\($0)" }
        XCTAssertEqual(got.keys.sorted(), days)
        let ends = week.dropFirst().map(\.onset) + [now]
        XCTAssertEqual(days.map { got[$0] ?? [] }, zip(week, ends).map { [$0.onset, $1] })
    }

    func testADayWithOnlyANapOrAShortNightStillGetsItsOwnDay() {
        for extra in [night(3, 14, 1), night(3, 2, 2.5)] {
            let got = cycles([night(1, 23, 8), extra, night(3, 23, 8)], now: at(4, 20))
            XCTAssertEqual(got["2026-06-03"], [at(3, 0), at(3, 23)])
        }
    }

    func testAClockChangeAndAnotherTimeZoneKeepTheDays() {
        // One offset per pass: after the clocks go back, a 23:00 from before the change reads as 22:00.
        let autumn = cycles([night(1, 22, 8), night(3, 23, 8)], now: at(4, 20))
        XCTAssertEqual(autumn.keys.sorted(), ["2026-06-02", "2026-06-03", "2026-06-04"])
        // Seven hours east of UTC the added midnight is the local one, 17:00 UTC.
        let east = cycles([night(1, 16, 8), night(3, 16, 8)], now: at(4, 10), tz: 7 * 3_600)
        XCTAssertEqual(east["2026-06-03"], [at(2, 17), at(3, 16)])
    }
}
