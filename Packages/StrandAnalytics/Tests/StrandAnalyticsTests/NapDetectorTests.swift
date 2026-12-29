import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// Twin of the Android NapDetectorTest.
final class NapDetectorTests: XCTestCase {
    private let day = 1_749_513_600   // a UTC midnight
    private func at(_ h: Int, _ m: Int = 0) -> Int { day + h * 3_600 + m * 60 }

    /// A waking day (75 bpm, moving wrist), still and at `bpm` inside each of `quiet`. Data stops at `until`.
    private func naps(_ quiet: [Range<Int>], bpm: Int = 55, until: Int? = nil,
                      recorded: [(start: Int, end: Int)] = []) -> [(start: Int, end: Int)] {
        let ts = at(8)..<(until ?? at(24))
        func still(_ t: Int) -> Bool { quiet.contains { $0.contains(t) } }
        return NapDetector.find(
            dayStart: day,
            hr: stride(from: ts.lowerBound, to: ts.upperBound, by: 5).map { HRSample(ts: $0, bpm: still($0) ? bpm : 75) },
            gravity: ts.map { GravitySample(ts: $0, x: !still($0) && $0 % 2 == 0 ? 0.5 : 0, y: 0, z: 1) },
            restingHr: 52, recorded: recorded)
    }

    func testFindsAnAfternoonNapAndJoinsAShortStir() throws {
        let found = naps([at(17)..<at(17, 40), at(17, 45)..<at(18, 15)])
        XCTAssertEqual(found.count, 1)
        let nap = try XCTUnwrap(found.first)
        XCTAssertTrue((68...75).contains((nap.end - nap.start) / 60), "about 75 minutes")
    }

    func testIgnoresShortWarmMorningAndUnfinishedRests() {
        XCTAssertTrue(naps([at(14)..<at(14, 15)]).isEmpty, "15 minutes")
        XCTAssertTrue(naps([at(14)..<at(15)], bpm: 66).isEmpty, "still but awake")
        XCTAssertTrue(naps([at(9)..<at(10)]).isEmpty, "before the daytime band")
        XCTAssertTrue(naps([at(14)..<at(15)], until: at(14, 40)).isEmpty, "still going")
        XCTAssertTrue(naps([at(19, 30)..<at(24)]).isEmpty, "the start of the night")
    }

    /// Without an imported baseline the mean of the night stands in for it, not its calmest five minutes.
    func testANewUsersNapIsMeasuredAgainstTheMeanOfTheNight() {
        let night = at(-1)..<at(7), nap = at(14)..<at(14, 40), calm = at(3)..<at(3, 10)
        let gravity = (at(-2)..<at(22)).map { t -> GravitySample in
            let moving = !night.contains(t) && !nap.contains(t) && t % 2 == 0
            return GravitySample(ts: t, x: moving ? 0.5 : 0, y: 0, z: 1)
        }
        func sleeps(_ napBpm: Int) -> Int {
            func bpm(_ t: Int) -> Int {
                if nap.contains(t) { return napBpm }
                if !night.contains(t) { return 90 }
                return calm.contains(t) ? 50 : 57
            }
            let hr = stride(from: at(-2), to: at(22), by: 5).map { HRSample(ts: $0, bpm: bpm($0)) }
            return AnalyticsEngine.analyzeDay(day: AnalyticsEngine.dayString(day), hr: hr, gravity: gravity,
                                              profile: UserProfile()).sleepSessions.count
        }
        XCTAssertEqual(sleeps(62), 2, "the night and the nap")
        XCTAssertEqual(sleeps(75), 1, "awake and still: the night only")
    }

    func testLeavesRecordedSleepAlone() {
        XCTAssertTrue(naps([at(14)..<at(15)], recorded: [(start: at(14, 10), end: at(15, 50))]).isEmpty)
        XCTAssertTrue(naps([at(12)..<at(12, 40)], recorded: [(start: at(3), end: at(11, 30))]).isEmpty,
                      "within an hour of a sleep")
        XCTAssertEqual(naps([at(14)..<at(15)], recorded: [(start: at(0), end: at(7))]).count, 1)
    }
}
