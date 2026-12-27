import XCTest
import StrandAnalytics
import WhoopStore
@testable import Strand

/// Twin of the Android AutoWorkoutSaveTest.
final class AutoWorkoutSaveTests: XCTestCase {
    private let start = 1_800_000_000
    private var end: Int { start + 40 * 60 }

    private func row(_ from: Int, _ to: Int, _ source: String) -> WorkoutRow {
        WorkoutRow(startTs: from, endTs: to, sport: "Running", source: source, durationS: nil, energyKcal: nil,
                   avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
    }

    /// What each saved workout replaces: one element per workout to save.
    private func save(newestHr: Int? = nil, stored: [WorkoutRow] = [], dismissed: [(start: Int, end: Int)] = [],
                      sleeps: [(start: Int, end: Int)] = []) -> [[WorkoutRow]] {
        AutoWorkoutSave.toSave(
            found: [DetectedWorkout(startSec: start, endSec: end, avgBpm: 140, peakBpm: 165, durationMin: 40)],
            newestHr: newestHr ?? end + 3600, stored: stored, dismissed: dismissed, sleeps: sleeps).map(\.replaces)
    }

    func testAFinishedWorkoutIsSavedOnce() {
        XCTAssertEqual(save(), [[]])
        XCTAssertEqual(save(stored: [row(start, end, "whoop-1-noop")]), [], "already saved")
    }

    func testAWorkoutThatMayStillBeGoingWaits() {
        XCTAssertEqual(save(newestHr: end + 3 * 60), [])
        XCTAssertEqual(save(newestHr: end + 4 * 60).count, 1)
    }

    func testTheLongerVersionReplacesTheOnesCutShort() {
        let parts = [row(start, start + 15 * 60, "whoop-1-noop"), row(end - 13 * 60, end, "whoop-1-noop")]
        XCTAssertEqual(save(stored: parts), [parts])
        XCTAssertEqual(save(stored: [row(start - 600, end, "whoop-1-noop")]), [], "never shortened")
    }

    func testWhatTheWearerLoggedOrRemovedIsLeftAlone() {
        XCTAssertEqual(save(stored: [row(start + 300, end - 300, "manual")]), [])
        XCTAssertEqual(save(dismissed: [(start: start, end: end - 60)]), [])
    }

    func testARestlessNightIsNotAWorkout() {
        XCTAssertEqual(save(sleeps: [(start: start - 3600, end: end + 3600)]), [])
        XCTAssertEqual(save(sleeps: [(start: start - 28_800, end: start + 300)]).count, 1, "a run right after waking")
    }

    func testAWalkNeedsSteps() {
        XCTAssertEqual(AutoWorkoutSave.label(suggested: "Walking", stepsPerMin: 95), "Walking")
        XCTAssertEqual(AutoWorkoutSave.label(suggested: "Walking", stepsPerMin: 40), "detected")
        XCTAssertEqual(AutoWorkoutSave.label(suggested: "Walking", stepsPerMin: nil), "Walking", "no step counter")
        XCTAssertEqual(AutoWorkoutSave.label(suggested: "Yoga", stepsPerMin: 0), "Yoga")
    }

    func testOnlyRealEffortIsKept() {
        let four = StrainScorer.effortValue(fromWhoopStrain: 4)
        XCTAssertNil(AutoWorkoutSave.skipReason(strain: four, motion: 0.2))
        XCTAssertNil(AutoWorkoutSave.skipReason(strain: four, motion: nil), "a strap that sent no movement")
        XCTAssertEqual(AutoWorkoutSave.skipReason(strain: four - 0.1, motion: 0.2), "too light")
        XCTAssertEqual(AutoWorkoutSave.skipReason(strain: nil, motion: 0.2), "too light")
        XCTAssertEqual(AutoWorkoutSave.skipReason(strain: 60, motion: 0.01), "no movement")
    }
}
