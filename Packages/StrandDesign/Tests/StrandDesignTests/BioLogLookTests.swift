import XCTest
import SwiftUI
@testable import StrandDesign

final class BioLogLookTests: XCTestCase {
    func testVerdictEdges() {
        XCTAssertNil(Verdict.recovery(nil))
        XCTAssertEqual(Verdict.recovery(67), .good)
        XCTAssertEqual(Verdict.recovery(66.9), .watch)
        XCTAssertEqual(Verdict.recovery(33.9), .bad)
        XCTAssertEqual(Verdict.sleep(70), .good)
        XCTAssertEqual(Verdict.sleep(49), .bad)
        XCTAssertEqual(Verdict.fitnessAge(30.4, age: 30), .good)
        XCTAssertEqual(Verdict.fitnessAge(31, age: 30), .watch)
        XCTAssertNil(Verdict.fitnessAge(31, age: 0))
        XCTAssertEqual(Verdict.vitality(49.5), .good)
    }

    /// December 2026 starts on a Tuesday and has 31 days.
    func testMonthGrid() {
        let sunday = MonthDays.grid(month: "2026-12", firstWeekday: 1)
        XCTAssertEqual(sunday.count, 5)
        XCTAssertEqual(sunday[0], [nil, nil, "2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04", "2026-12-05"])
        XCTAssertEqual(MonthDays.grid(month: "2026-12", firstWeekday: 2)[0].first(where: { $0 != nil }), "2026-12-01")
        XCTAssertEqual(MonthDays.grid(month: "2028-02", firstWeekday: 1).joined().compactMap { $0 }.count, 29)
        XCTAssertTrue(MonthDays.grid(month: "bad", firstWeekday: 1).isEmpty)
    }

    func testArrowsSkipEmptyMonths() {
        let days = ["2026-09-30", "2026-12-01", "2026-12-20"]
        XCTAssertEqual(MonthDays.adjacent(days, from: "2026-12-20", forward: false), "2026-09-30")
        XCTAssertEqual(MonthDays.adjacent(days, from: "2026-09-30", forward: true), "2026-12-20")
        XCTAssertNil(MonthDays.adjacent(days, from: "2026-12-20", forward: true))
    }

    /// A score one point past an edge must not get a mixed colour.
    func testRecoveryBandsAreFlat() {
        for (score, color) in [(33.0, StrandPalette.recovery000), (34, StrandPalette.recovery055),
                               (66, StrandPalette.recovery055), (67, StrandPalette.recovery100)] {
            XCTAssertEqual(StrandPalette.recoveryColor(score).rgbaComponents.r, color.rgbaComponents.r, accuracy: 0.001)
            XCTAssertEqual(StrandPalette.recoveryColor(score).rgbaComponents.g, color.rgbaComponents.g, accuracy: 0.001)
        }
    }
}
