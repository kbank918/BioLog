import XCTest
import StrandAnalytics
import StrandDesign
import WhoopStore
@testable import Strand

/// Today's pure parts: the sleep card's steps, the day's activities, the strain colour and the saved layout.
@MainActor
final class TodayLogicTests: XCTestCase {
    private let now = 1_800_000_000
    private let hour = 3600

    private func step(_ taps: SleepTaps = SleepTaps(), clock: Int = 7, sleepEnd: Int? = nil, linked: Bool = true,
                      reading: Bool = false, scoring: Bool = false, lastReadAt: Int?? = nil) -> SleepProcessStep? {
        sleepProcessStep(taps: taps, now: now, hour: clock, today: "2026-12-23", sleepEnd: sleepEnd, linked: linked,
                         reading: reading, scoring: scoring, lastReadAt: lastReadAt ?? now - hour)
    }

    func testMorningOffersToEndTheSleepUntilTheNightIsSettled() {
        XCTAssertEqual(step(), .ready)
        XCTAssertEqual(step(sleepEnd: now - 600), .ready)
        XCTAssertNil(step(sleepEnd: now - 2 * hour))
        XCTAssertNil(step(clock: 2))
        XCTAssertNil(step(clock: 15))
        XCTAssertNil(step(SleepTaps(handledDay: "2026-12-23")))
        XCTAssertNil(step(linked: false, lastReadAt: .some(nil)), "no strap")
    }

    func testGoingToSleepShowsTheSleepInProgressAtAnyHour() {
        XCTAssertEqual(step(SleepTaps(bedAt: now - 3 * hour), clock: 2), .asleep)
        XCTAssertEqual(step(SleepTaps(bedAt: now - 20 * hour)), .ready, "a forgotten tap runs out")
        let ended = SleepTaps(bedAt: now - 15 * hour, askedAt: now - 7 * hour)
        XCTAssertNil(step(ended, sleepEnd: now - 7 * hour), "an ended sleep never comes back as in progress")
    }

    func testEndingASleepWalksFromTheStrapToTheResult() {
        var asked = SleepTaps(bedAt: now - 8 * hour, askedAt: now - 120)
        XCTAssertEqual(step(asked, reading: true), .reading)
        XCTAssertEqual(step(asked, scoring: true, lastReadAt: now - 10), .scoring)
        XCTAssertEqual(step(asked, sleepEnd: now - 300, lastReadAt: now - 10), .done)
        XCTAssertEqual(step(asked, lastReadAt: now - 10), .notFound)
        XCTAssertEqual(step(asked, sleepEnd: now - 9 * hour, lastReadAt: now - 10), .notFound, "only a sleep before this one")
        asked.askedAt = now - 5
        XCTAssertEqual(step(asked), .reading, "just tapped")
    }

    func testAStrapOutOfReachIsSaidSo() {
        XCTAssertEqual(step(SleepTaps(askedAt: now - 5), linked: false), .strapNeeded)
        XCTAssertEqual(step(SleepTaps(askedAt: now - 60)), .strapNeeded, "no answer")
    }

    func testTheDayMixesTheNightANapAndTheWorkoutsAndLeavesOtherDaysOut() {
        func asleep(_ start: Int, _ end: Int) -> CachedSleepSession {
            CachedSleepSession(startTs: start, endTs: end, efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil)
        }
        func workout(_ start: Int) -> WorkoutRow {
            WorkoutRow(startTs: start, endTs: start + 1800, sport: "Running", source: "manual", durationS: 1800,
                       energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        }
        let day = 10 * 86_400
        let sleeps = [asleep(day - hour, day + 3 * hour), asleep(day + 3 * hour + 600, day + 7 * hour),
                      asleep(day + 14 * hour, day + 15 * hour), asleep(day - 20 * hour, day - 12 * hour)]
        let feed = dayActivities(workouts: [workout(day + 10 * hour), workout(day - 5 * hour)], sleeps: sleeps,
                                 dayStart: day, nextDayStart: day + 86_400, nightAsleepMin: 432)
        XCTAssertEqual(feed.map(\.startTs), [day + 14 * hour, day + 10 * hour, day - hour])
        guard case .sleep(let nap)? = feed.first, case .sleep(let night)? = feed.last else { return XCTFail("wrong rows") }
        XCTAssertTrue(nap.isNap)
        XCTAssertNil(nap.asleepMin, "no stages: only the time in bed is known")
        XCTAssertFalse(night.isNap)
        XCTAssertEqual(night.asleepMin, 432)
        XCTAssertEqual(night.endTs, day + 7 * hour, "both blocks of the night are one entry")
    }

    func testStrainIsGreenInsideItsTargetAndYellowAboveIt() {
        XCTAssertNil(strainVerdict(8, recovery: 80), "below the target is not bad")
        XCTAssertEqual(strainVerdict(15, recovery: 80), .good)
        XCTAssertEqual(strainVerdict(19, recovery: 80), .watch)
        XCTAssertNil(strainVerdict(15, recovery: nil))
    }

    func testSavedLayoutsKeepTheirOrderAndDropWhatIsGone() {
        XCTAssertEqual(TodayCard.decode(""), TodayCard.allCases)
        XCTAssertEqual(TodayCard.decode("activities,gone,scores,activities"), [.activities, .scores])
        XCTAssertEqual(HealthTile.decode("hrv,steps"), [.steps], "Vitals shows HRV")
        XCTAssertEqual(HealthTile.decode("hrv"), HealthTile.defaults)
    }

    func testStressNamesItsBandOnceItLeavesLow() {
        XCTAssertNotNil(HealthTile.stress(0.6).note)
        XCTAssertEqual(HealthTile.stress(1.8).verdict, .watch)
        XCTAssertNotNil(HealthTile.stress(1.8).note)
        XCTAssertEqual(HealthTile.stress(2.4).verdict, .bad)
        XCTAssertNil(HealthTile.stress(nil).value)
    }

    func testWhoopWordingIsUsedOnlyWhenTheImportAsksIt() {
        XCTAssertEqual(JournalCatalogStore.whoopWording("Did you use a sauna?", imported: ["Used a sauna?"]), "Used a sauna?")
        XCTAssertEqual(JournalCatalogStore.whoopWording("Did you use a sauna?", imported: []), "Did you use a sauna?")
    }
}
