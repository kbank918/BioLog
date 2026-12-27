import XCTest
import WhoopProtocol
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

    func testItNeverPassesTheTop() {
        XCTAssertTrue((20.0...21.0).contains(strain([(1440, 190)])))
    }
}
