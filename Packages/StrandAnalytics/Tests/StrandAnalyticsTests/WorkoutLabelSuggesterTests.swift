import XCTest
import WhoopStore
@testable import StrandAnalytics

/// Twin of the Android WorkoutLabelSuggesterTest.
final class WorkoutLabelSuggesterTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!

    /// 2026-12-`day` at `hour`:`minute` UTC.
    private func ts(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Int {
        1_796_083_200 + (day - 1) * 86_400 + hour * 3_600 + minute * 60
    }

    private func row(_ day: Int, _ hour: Int, _ sport: String, _ hr: Int, _ min: Int) -> WorkoutRow {
        WorkoutRow(startTs: ts(day, hour), endTs: ts(day, hour) + min * 60, sport: sport, source: "manual",
                   durationS: Double(min * 60), energyKcal: nil, avgHr: hr, maxHr: nil, strain: nil, distanceM: nil,
                   zonesJSON: nil, notes: nil, steps: nil)
    }

    // 2026-12-01 is a Tuesday: weekly Tuesday-evening badminton, weekday-morning yoga.
    private var history: [WorkoutRow] {
        [row(1, 19, "Badminton", 140, 70), row(8, 19, "Badminton", 145, 65), row(15, 19, "Badminton", 138, 75),
         row(2, 7, "Yoga", 95, 60), row(9, 7, "Yoga", 98, 60), row(16, 7, "Yoga", 92, 55)]
    }

    private func suggest(_ start: Int, _ bpm: Int, _ min: Int, _ rows: [WorkoutRow]) -> String? {
        WorkoutLabelSuggester.suggest(startSec: start, avgBpm: bpm, durationMin: min, history: rows, timeZone: utc)
    }

    func testSuggestsTheHabitualSportForASimilarBout() {
        XCTAssertEqual(AnalyticsEngine.dayString(ts(1, 0)), "2026-12-01", "the fixture's own calendar")
        XCTAssertEqual(suggest(ts(22, 19, 10), 142, 68, history), "Badminton")
        XCTAssertEqual(suggest(ts(23, 7), 96, 58, history), "Yoga")
    }

    func testNoSuggestionWhenNothingSimilarHappenedBefore() {
        XCTAssertNil(suggest(ts(22, 13), 170, 15, history))
    }

    func testGenericLabelsNeverVoteAndFutureRowsAreIgnored() {
        let generic = [row(1, 12, "Workout", 120, 20), row(8, 12, "Activity", 121, 20), row(15, 12, "Other", 119, 20)]
        XCTAssertNil(suggest(ts(22, 12), 120, 20, generic))
        // Only rows BEFORE the bout count: a lone earlier match is not enough evidence.
        XCTAssertNil(suggest(ts(5, 19), 142, 68, history))
    }

    func testASplitVoteIsLeftUnsuggested() {
        let mixed = [row(1, 18, "Tennis", 130, 50), row(8, 18, "Pickleball", 131, 50), row(15, 18, "Badminton", 129, 50)]
        XCTAssertNil(suggest(ts(22, 18), 130, 50, mixed))
    }
}
