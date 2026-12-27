import XCTest
@testable import StrandAnalytics
import WhoopProtocol

/// The daily resting HR is the main night's mean, the figure that lines up with imported WHOOP nights.
/// Kotlin has the same fixtures.
final class PrimaryNightRestingHRDailyTests: XCTestCase {
    private let day = "2026-07-27"
    private var nightStart: Int { AnalyticsEngine.dayStartUtcSeconds(day) - 4 * 3600 }
    private var napStart: Int { AnalyticsEngine.dayStartUtcSeconds(day) + 13 * 3600 }
    private let profile = UserProfile(weightKg: 75, heightCm: 178, age: 30, sex: "male")

    private func sessions(primaryRHR: Int? = nil) -> [SleepSession] {
        let nightEnd = nightStart + 600 * 60
        let napEnd = napStart + 40 * 60
        return [
            SleepSession(start: nightStart, end: nightEnd, efficiency: 0.9,
                         stages: [StageSegment(start: nightStart, end: nightEnd, stage: "light")],
                         restingHR: primaryRHR, avgHRV: nil),
            SleepSession(start: napStart, end: napEnd, efficiency: 0.9,
                         stages: [StageSegment(start: napStart, end: napEnd, stage: "light")],
                         restingHR: nil, avgHRV: nil),
        ]
    }

    private func heartRate(includeNight: Bool = true) -> [HRSample] {
        let night = includeNight ? (0..<1200).map { i in
            HRSample(ts: nightStart + i * 30, bpm: i < 10 ? 55 : 70)
        } : []
        let nap = (0..<80).map { i in HRSample(ts: napStart + i * 30, bpm: 45) }
        return night + nap
    }

    func testMainNightMeanWinsOverItsFloorAndALowerNap() {
        let hr = heartRate()
        XCTAssertEqual(SleepStager.sessionRestingHR(start: nightStart, end: nightStart + 600 * 60, hr: hr), 55)
        let result = AnalyticsEngine.analyzeDay(day: day, hr: hr, rr: [], profile: profile,
                                                providedSleep: sessions())
        XCTAssertEqual(result.daily.restingHr, 70)
    }

    func testProvidedPrimaryValueStillWins() {
        let result = AnalyticsEngine.analyzeDay(day: day, hr: heartRate(), rr: [], profile: profile,
                                                providedSleep: sessions(primaryRHR: 62))
        XCTAssertEqual(result.daily.restingHr, 62)
    }

    func testNapDoesNotFillAnUnmeasuredPrimaryNight() {
        let result = AnalyticsEngine.analyzeDay(day: day, hr: heartRate(includeNight: false), rr: [],
                                                profile: profile, providedSleep: sessions())
        XCTAssertNil(result.daily.restingHr)
    }

    /// A short night, then a shorter and calmer morning sleep: every recovery input is the night's.
    func testASecondSleepChangesNoneOfTheNightsNumbers() {
        func sleep(_ start: Int, minutes: Int, hrv: Double) -> SleepSession {
            let end = start + minutes * 60
            return SleepSession(start: start, end: end, efficiency: 0.9,
                                stages: [StageSegment(start: start, end: end, stage: "light")],
                                restingHR: nil, avgHRV: hrv)
        }
        let dayStart = AnalyticsEngine.dayStartUtcSeconds(day)
        let night = sleep(dayStart - 1_800, minutes: 260, hrv: 45)
        let morning = sleep(dayStart + 24_300, minutes: 200, hrv: 80)
        let hr = [(night, 65), (morning, 52)].flatMap { s, bpm in
            stride(from: s.start, to: s.end, by: 30).map { HRSample(ts: $0, bpm: bpm) }
        }
        func result(_ sleeps: [SleepSession]) -> AnalyticsEngine.DayResult {
            AnalyticsEngine.analyzeDay(day: day, hr: hr, rr: [], profile: profile,
                                       habitualMidsleepSec: 8 * 3_600, providedSleep: sleeps)
        }
        let split = result([night, morning])
        XCTAssertEqual(split.sleepSessions.count, 2)
        XCTAssertEqual(split.daily, result([night]).daily)
        XCTAssertEqual(split.daily.restingHr, 65)
        XCTAssertEqual(split.daily.avgHrv ?? -1, 45, accuracy: 1e-9)
    }
}
