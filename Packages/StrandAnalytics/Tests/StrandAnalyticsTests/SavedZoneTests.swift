import XCTest
import WhoopStore
@testable import StrandAnalytics

/// Days saved before a flight stay as they were saved. Twin: Kotlin `SavedZoneTest`.
final class SavedZoneTests: XCTestCase {
    private let bangkok = 7 * 3_600

    private func d(_ day: String, _ slept: Double?, strain: Double = 10, exercises: Int? = nil) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: slept, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: nil, avgHrv: nil, recovery: slept.map { _ in 50 }, strain: strain,
                    exerciseCount: exercises)
    }

    private func byDay(_ rows: [DailyMetric]) -> [String: DailyMetric] {
        Dictionary(uniqueKeysWithValues: rows.map { ($0.day, $0) })
    }

    /// At home until Wednesday 2026-07-08, then landed in London the same day.
    private var landed: SavedZone {
        SavedZone(offsetSec: bangkok, lastDay: "2026-07-08")
            .next(offsetSec: 0, today: "2026-07-08", newestDay: "2026-07-07", editedDays: [])
    }

    func testSevenHoursWestKeepsTheSavedDays() {
        let saved = byDay([d("2026-07-06", 400), d("2026-07-07", 410), d("2026-07-08", 420)])
        // In London time Wednesday's night ended on Tuesday, so Tuesday has it and Wednesday has none.
        var fresh = [d("2026-07-08", nil, strain: 12), d("2026-07-07", 420), d("2026-07-06", 410), d("2026-07-05", 400)]
        XCTAssertEqual(landed.keepSaved(&fresh, saved: saved, savedCycleDays: []), ["2026-07-08"])
        // Tuesday and Monday are left alone, Sunday had no row yet, Wednesday keeps its night and gets the new strain.
        XCTAssertEqual(fresh, [d("2026-07-08", 420, strain: 12), d("2026-07-05", 400)])
    }

    func testDaysAfterTheChangeAreWrittenAsUsual() {
        var fresh = [d("2026-07-09", 300), d("2026-07-08", 430)]
        let saved = byDay([d("2026-07-09", 400), d("2026-07-08", 420)])
        XCTAssertEqual(landed.keepSaved(&fresh, saved: saved, savedCycleDays: []), [])
        XCTAssertEqual(fresh.map(\.totalSleepMin), [300, 430])
    }

    func testAnActivityAddedLaterStillReachesAKeptDay() {
        let saved = byDay([d("2026-07-06", 400), d("2026-07-07", 410)])
        var fresh = [d("2026-07-07", 420, strain: 14, exercises: 2), d("2026-07-06", 410, strain: 11)]
        // Only Tuesday was counted from the start it was saved with; Monday stays as it is.
        XCTAssertEqual(landed.keepSaved(&fresh, saved: saved, savedCycleDays: ["2026-07-07"]), ["2026-07-07"])
        XCTAssertEqual(fresh, [d("2026-07-07", 410, strain: 14, exercises: 2)])
    }

    func testASecondNightOnASavedDayIsNoNap() {
        XCTAssertEqual(landed.napsOnly(["2026-07-06": 45, "2026-07-07": 400, "2026-07-08": 200]),
                       ["2026-07-06": 45, "2026-07-08": 200])
    }

    func testClockChangesAndTheSameZoneKeepNothing() {
        let zone = SavedZone(offsetSec: 0, lastDay: "2026-10-24")
        for offset in [0, 3_600] {
            let next = zone.next(offsetSec: offset, today: "2026-10-25", newestDay: "2026-10-25",
                                 editedDays: ["2026-10-20"])
            XCTAssertEqual(next, SavedZone(offsetSec: offset, lastDay: "2026-10-25"))
            XCTAssertFalse(next.keeps("2026-10-24"))
        }
    }

    func testDataFromBeforeTheFlightStillCompletesItsDay() {
        // The strap was last read on Monday: Monday and Tuesday are not finished, Sunday is.
        let zone = SavedZone(offsetSec: bangkok, lastDay: "2026-07-06")
            .next(offsetSec: 0, today: "2026-07-08", newestDay: "2026-07-08", editedDays: [])
        XCTAssertTrue(zone.keeps("2026-07-05"))
        XCTAssertFalse(zone.keeps("2026-07-06"))
        XCTAssertFalse(zone.keeps("2026-07-07"))
    }

    func testMoreFlightsMoveTheLineForwardOnly() {
        // A stop on the way: seen from there the newest data is still Tuesday's, but Tuesday was finished.
        let stop = SavedZone(offsetSec: bangkok, lastDay: "2026-07-08")
            .next(offsetSec: 4 * 3_600, today: "2026-07-08", newestDay: "2026-07-07", editedDays: [])
        XCTAssertEqual(stop.next(offsetSec: 0, today: "2026-07-08", newestDay: "2026-07-07", editedDays: []).keepBefore,
                       "2026-07-08")
        // Two weeks later back home: the days abroad stay as they were scored abroad.
        let home = landed.next(offsetSec: 0, today: "2026-07-20", newestDay: "2026-07-20", editedDays: [])
            .next(offsetSec: bangkok, today: "2026-07-21", newestDay: "2026-07-21", editedDays: [])
        XCTAssertEqual(home.keepBefore, "2026-07-20")
        // Far enough west to land on the day before: that day goes on, so it is not kept.
        let west = SavedZone(offsetSec: bangkok, lastDay: "2026-07-08")
            .next(offsetSec: -10 * 3_600, today: "2026-07-07", newestDay: nil, editedDays: [])
        XCTAssertEqual(west.keepBefore, "2026-07-07")
    }

    func testAnEditedDayIsScoredAgain() {
        let edited = landed.next(offsetSec: 0, today: "2026-07-09", newestDay: "2026-07-09",
                                 editedDays: ["2026-07-07", "2026-07-09"])
        XCTAssertFalse(edited.keeps("2026-07-07"))
        XCTAssertTrue(edited.keeps("2026-07-06"))
        // It stays that way in the next pass, and through the stored text.
        let next = edited.next(offsetSec: 0, today: "2026-07-10", newestDay: "2026-07-10", editedDays: [])
        XCTAssertEqual(next.editedDays, ["2026-07-07"])
        XCTAssertEqual(SavedZone(text: next.text), next)
    }

    func testTheStoredTextIsReadBackOrIgnored() {
        XCTAssertEqual(SavedZone(text: landed.text), landed)
        XCTAssertNil(SavedZone(text: nil))
        XCTAssertNil(SavedZone(text: "x|y"))
    }

    func testTheFirstDayAfterTheFlightCountsFromItsOwnNight() {
        let tuesdayNight = 1_783_440_000 // 2026-07-07 16:00 UTC, 23:00 in Bangkok
        // A sleep on the plane looks like Wednesday's night in London; the hours before it are Wednesday's too.
        var boundaries = [PhysiologicalSteps.CycleBoundary(sleepId: "plane", onset: tuesdayNight + 14 * 3_600)]
        var days = ["plane": "2026-07-08"]
        var owners = ["plane": "w"]
        func put(_ zone: SavedZone) -> Set<String> {
            PhysiologicalSteps.addSavedCycles(
                &boundaries, dayById: &days, ownerById: &owners,
                markers: [(owner: "w", onsets: ["2026-07-07": tuesdayNight - 86_400, "2026-07-08": tuesdayNight,
                                                "2026-07-09": 1])],
                zone: zone)
        }
        XCTAssertEqual(put(landed), ["2026-07-07", "2026-07-08"])
        let added = boundaries.sorted { $0.onset < $1.onset }
        XCTAssertEqual(added.map(\.onset), [tuesdayNight - 86_400, tuesdayNight])
        XCTAssertEqual(added.map { days[$0.sleepId] }, ["2026-07-07", "2026-07-08"])
        // A day edited since keeps the start found now, and without a change of zone nothing is put back.
        XCTAssertEqual(put(SavedZone(offsetSec: 0, lastDay: "2026-07-08", keepBefore: landed.keepBefore,
                                     editedDays: ["2026-07-08"])), ["2026-07-07"])
        XCTAssertEqual(put(SavedZone(offsetSec: 0, lastDay: "2026-07-08")), [])
    }
}
