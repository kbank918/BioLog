import XCTest
@testable import Strand

/// The automatic max heart rate goes up when it was really reached, and one wrong reading cannot move it.
/// Twin of the Android ObservedMaxHrTest.
@MainActor
final class ObservedMaxHRTests: XCTestCase {
    private let keys = ["profile.dateOfBirth", "profile.age", "profile.hrMaxOverride", "profile.hrMaxSeen",
                        "profile.hrRestMonth", "profile.hrZoneThresholds"]
    private var saved: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        for key in keys {
            if let value = UserDefaults.standard.object(forKey: key) { saved[key] = value }
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        for key in keys {
            if let value = saved[key] { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        super.tearDown()
    }

    func testAPeakCountsOnceAnotherDayComesClose() {
        XCTAssertEqual(ObservedMaxHR.confirmed(bestOfEachDay: [180, 194, 191, 190], ageMax: 187), 194)
        XCTAssertEqual(ObservedMaxHR.confirmed(bestOfEachDay: [194, 186, 185], ageMax: 187), 186, "one day is not proof")
        XCTAssertEqual(ObservedMaxHR.confirmed(bestOfEachDay: [194], ageMax: 187), 0)
        XCTAssertEqual(ObservedMaxHR.confirmed(bestOfEachDay: [], ageMax: 187), 0)
    }

    func testWrongReadingsAreIgnored() {
        XCTAssertEqual(ObservedMaxHR.confirmed(bestOfEachDay: [205, 191, 190], ageMax: 187), 191, "one spike")
        XCTAssertEqual(ObservedMaxHR.confirmed(bestOfEachDay: [220, 219, 191, 190], ageMax: 187), 191, "impossible, twice")
    }

    func testAnOldPeakSlowlyCountsForLess() throws {
        let day = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        func worth(_ unit: Calendar.Component, _ n: Int) throws -> Int {
            ObservedMaxHR.fadedPeak(194, day: day, now: try XCTUnwrap(Calendar.current.date(byAdding: unit, value: n, to: day)))
        }
        XCTAssertEqual(try worth(.month, 11), 194, "the first year in full")
        XCTAssertEqual(try worth(.year, 1), 193)
        XCTAssertEqual(try worth(.year, 10), 187)
    }

    private func thirtyYearOld() -> ProfileStore {
        let profile = ProfileStore()
        profile.dateOfBirth = ProfileStore.dateOfBirth(forAge: 30)
        return profile
    }

    func testZonesMoveWithTheProfileUntilTheUserSetsTheirOwn() {
        let profile = thirtyYearOld()
        profile.hrMaxSeen = 200
        func starts() -> [Int] { profile.hrZoneSet.zones.map { Int($0.lower) } }
        XCTAssertEqual(starts(), [100, 120, 140, 160, 180], "no resting heart rate yet: shares of the max")
        profile.hrRestMonth = 50
        XCTAssertEqual(starts(), [110, 140, 155, 170, 185])
        profile.hrMaxSeen = 190
        XCTAssertEqual(starts(), [106, 134, 148, 162, 176])

        profile.setCustomHRZonesEnabled(true)
        XCTAssertEqual(starts(), [106, 134, 148, 162, 176], "the editor starts from the zones in use")
        profile.hrRestMonth = 60
        XCTAssertEqual(starts(), [106, 134, 148, 162, 176], "the user's own zones stay")
        profile.setCustomHRZonesEnabled(false)
        XCTAssertEqual(starts().first, 112)
    }

    func testTheProfileUsesTheHigherOfAgeAndActivitiesAndTheUserStillWins() {
        let profile = thirtyYearOld()
        XCTAssertEqual(profile.hrMax, 187)
        XCTAssertNil(profile.hrMaxKnown, "the age formula stays the engine's own")

        profile.hrMaxSeen = 180
        XCTAssertEqual(profile.hrMax, 187, "a lower peak does not pull it down")
        profile.hrMaxSeen = 194
        XCTAssertEqual(profile.hrMax, 194)
        XCTAssertEqual(profile.effortHRmax, 194)

        profile.stepHRMax(by: 1)
        XCTAssertEqual(profile.hrMax, 195)
        profile.hrMaxSeen = 198
        XCTAssertEqual(profile.hrMax, 195, "the user's own number stays")
        for _ in 0..<3 { profile.stepHRMax(by: 1) }
        XCTAssertEqual(profile.hrMaxOverride, 0, "back on the automatic number is automatic")
    }
}
