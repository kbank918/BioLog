import XCTest
@testable import Strand

final class HealthWritebackSchedulePolicyTests: XCTestCase {
    func testSchedulesOnlyAfterAppleHealthAuthorization() {
        XCTAssertTrue(HealthWritebackSchedulePolicy.shouldSchedule(isAuthorized: true))
        XCTAssertFalse(HealthWritebackSchedulePolicy.shouldSchedule(isAuthorized: false))
    }

    func testRequestsNextRefreshOneHourAfterScheduling() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(
            HealthWritebackSchedulePolicy.earliestBeginDate(after: now),
            now.addingTimeInterval(3_600)
        )
    }

    func testForgettingTheHeartRateMarksLeavesOtherSettings() throws {
        let suite = "hr-marks-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for key in ["hkHRWriteCursor.v1.my-whoop", "hkHRWriteCursor.v1.whoop-2", "other"] { defaults.set(5, forKey: key) }
        HealthWritebackSchedulePolicy.forgetHeartRateMarks(in: defaults)
        XCTAssertEqual(defaults.integer(forKey: "hkHRWriteCursor.v1.my-whoop"), 0)
        XCTAssertEqual(defaults.integer(forKey: "hkHRWriteCursor.v1.whoop-2"), 0)
        XCTAssertEqual(defaults.integer(forKey: "other"), 5)
    }
}
