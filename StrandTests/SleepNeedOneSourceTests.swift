import XCTest
import StrandAnalytics
import WhoopStore
@testable import Strand

/// "Hours vs needed" divides by the same per-night need the sleep-debt ledger, the debt tile and the Sleep score
/// use (`WhoopSleepModel`), not by the wearer's own mean sleep, which drifts down with a chronic deficit. Twin:
/// `SleepImportedFiguresTest.hoursVsNeededUsesTheNormativeNeedWithoutAnImport`.
final class SleepNeedOneSourceTests: XCTestCase {

    override func setUp() {
        super.setUp()
        WhoopSleepModel.storedNapMinutes = [:]   // another test's store may have left some
    }

    private func nightsFixture(asleepMin: Double, count: Int) -> [DailyMetric] {
        // Dated back from today's logical day so the tile's staleness-bounded `latest` reads the newest.
        let cal = Calendar.current
        let anchor = Date()
        return (0..<count).reversed().map { offset in
            let date = cal.date(byAdding: .day, value: -offset, to: anchor) ?? anchor
            return DailyMetric(day: BodyVitalSigns.logicalDayKey(date), totalSleepMin: asleepMin, efficiency: 0.9,
                               deepMin: nil, remMin: nil, lightMin: nil, disturbances: nil, restingHr: nil,
                               avgHrv: nil, recovery: nil, strain: nil, exerciseCount: nil)
        }
    }

    func testAShortSleeperIsMeasuredAgainstANeedThatCarriesTheDebt() throws {
        let days = nightsFixture(asleepMin: 390, count: 10)       // a steady 6.5h
        let need = try XCTUnwrap(WhoopSleepModel.run(days)[days[9].day]).needMin
        XCTAssertGreaterThan(need, WhoopSleepModel.baseNeedMin + 40, "short sleep every night raises the need")
        let latest = SleepModel.hoursVsNeededSeries(days: days, importedSleep: [:]).latest
        XCTAssertEqual(latest ?? -1, 390 / need * 100, accuracy: 1e-9)
    }

    func testALongSleeperOwesNothing() {
        let days = nightsFixture(asleepMin: 540, count: 10)       // a steady 9h
        XCTAssertEqual(SleepModel.debtNeedMin(days: days), WhoopSleepModel.baseNeedMin, accuracy: 1e-9)
        XCTAssertEqual(SleepModel.hoursVsNeededSeries(days: days, importedSleep: [:]).latest ?? -1,
                       540 / WhoopSleepModel.baseNeedMin * 100, accuracy: 1e-9)
    }

    func testAnImportedNeedStillWinsForItsDay() {
        let days = nightsFixture(asleepMin: 400, count: 1)
        let imported = [days[0].day: ImportedSleepFigures(performancePct: nil, consistencyPct: nil, needMin: 500, debtMin: nil)]
        XCTAssertEqual(SleepModel.hoursVsNeededSeries(days: days, importedSleep: imported).latest ?? -1,
                       400.0 / 500.0 * 100.0, accuracy: 1e-9)
    }
}
