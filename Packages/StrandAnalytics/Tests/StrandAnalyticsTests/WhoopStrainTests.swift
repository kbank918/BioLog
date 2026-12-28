import XCTest
import WhoopProtocol
import WhoopStore
@testable import StrandAnalytics

/// `StrainScorer.Method.whoop` on the 0-21 scale, for a resting heart rate of 50 and a maximum of 190.
/// Twin of the Android WhoopStrainTest.
final class WhoopStrainTests: XCTestCase {
    private func strain(_ parts: [(minutes: Int, bpm: Int)], method: StrainScorer.Method = .whoop) -> Double {
        let bpm = parts.flatMap { Array(repeating: $0.bpm, count: $0.minutes * 60) }
        let hr = bpm.enumerated().map { HRSample(ts: 1_800_000_000 + $0.offset, bpm: $0.element) }
        return (StrainScorer.strain(hr, maxHR: 190, restingHR: 50, method: method) ?? -100) * 21 / 100
    }

    func testABriskWalkCountsWhereTheZoneRecipeSawNothing() {
        XCTAssertEqual(strain([(30, 106)], method: .edwards), 0)
        XCTAssertEqual(strain([(30, 106)]), 5.0, accuracy: 0.3)
    }

    func testAHardHourLandsWhereWhoopPutsIt() {
        XCTAssertEqual(strain([(60, 148)]), 14.2, accuracy: 0.5)
    }

    func testSittingStillAddsNothingAndAnActivityAlwaysLiftsTheDay() {
        XCTAssertEqual(strain([(600, 65)]), 0)
        XCTAssertGreaterThan(strain([(600, 65), (300, 80), (20, 110)]), strain([(600, 65), (300, 80)]) + 1)
    }

    func testMuscleWorkAddsItsExtraByItsLength() {
        func extra(_ sport: String, _ minutes: Int) -> Double {
            StrainScorer.activityExtra(sport: sport, seconds: minutes * 60) * 21 / 100
        }
        XCTAssertEqual(extra("Strength Training", 90), 4.2, accuracy: 0.01)
        XCTAssertEqual(extra("Weightlifting", 30), 2.1, accuracy: 0.01)
        XCTAssertEqual(extra("Yoga", 60), 4.3, accuracy: 0.01)
        for sport in ["Running", "Activity", "Strength Trainer"] { XCTAssertEqual(extra(sport, 60), 0) }
        XCTAssertEqual(StrainScorer.renamedStrain(50, from: "Weightlifting", to: "Walking", seconds: 3600) ?? -1,
                       30, accuracy: 0.01)
        XCTAssertNil(StrainScorer.renamedStrain(nil, from: "", to: "Yoga", seconds: 3600))
    }

    func testADayCountsTheMuscleWorkInItOnceAndNeverReadsLessThanIt() {
        let start = 1_800_000_000 + 600 * 60
        let bpm = [(600, 65), (60, 100), (300, 70)].flatMap { Array(repeating: $0.1, count: $0.0 * 60) }
        let hr = bpm.enumerated().map { HRSample(ts: 1_800_000_000 + $0.offset, bpm: $0.element) }
        func day(_ sports: [String], method: StrainScorer.Method = .whoop) -> Double {
            let rows = sports.enumerated().map { late, sport in
                WorkoutRow(startTs: start + late * 60, endTs: start + 3600 + late * 60, sport: sport, source: "manual",
                           durationS: 3600, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                           distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
            }
            return (StrainScorer.dayStrain(hr, activities: rows, maxHR: 190, restingHR: 50,
                                           method: method, sex: "male") ?? -100) * 21 / 100
        }
        XCTAssertEqual(day(["Walking"]), day([]))
        XCTAssertGreaterThanOrEqual(day(["Weightlifting"]), strain([(60, 100)]) + 4.2 - 0.02)
        XCTAssertEqual(day(["Weightlifting", "Strength"]), day(["Weightlifting"]), "the same session from two sources")
        XCTAssertEqual(day(["Yoga"], method: .edwards), 0, "other recipes have no such extra")
    }

    func testItNeverPassesTheTop() {
        XCTAssertTrue((20.0...21.0).contains(strain([(1440, 190)])))
    }
}
