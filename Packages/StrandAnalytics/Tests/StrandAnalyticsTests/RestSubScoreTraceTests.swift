import XCTest
import WhoopProtocol
@testable import StrandAnalytics

final class RestSubScoreTraceTests: XCTestCase {
    func testRestSubScoreLine() {
        // 8 h asleep, 0.92 efficiency, no consistency yet, 1 night-group fragment.
        let line = AnalyticsEngine.Rest.subScoreLine(
            tstSeconds: 8 * 3600, efficiency: 0.92, needHours: 8.0, consistency: nil,
            groupFragments: 1, groupInBedSeconds: 8 * 3600 / 0.92)
        XCTAssertTrue(line.hasPrefix("rest composite="), line)
        for part in ["suff=1.0", "needMin=480", "eff=0.92", "consist=0.79", "group=1"] {
            XCTAssertTrue(line.contains(part), line)
        }
        XCTAssertFalse(line.contains("\u{2014}"))
    }

    // MARK: - CAPTURE-C (#799): sleep provenance line

    func testSleepProvenanceLineMeasured() {
        let line = AnalyticsEngine.sleepProvenanceLine(
            provenance: .measured, hoursAsleepMin: 442.4, sourceRowId: "1700000000")
        XCTAssertEqual(line, "sleepProvenance provenance=measured hoursAsleep=442 sourceRowId=1700000000")
        XCTAssertFalse(line.contains("\u{2014}"))
    }

    func testSleepProvenanceLineImportedShowsSource() {
        XCTAssertEqual(SleepProvenance.imported("whoop").wire, "imported:whoop")
        XCTAssertEqual(SleepProvenance.imported("apple").wire, "imported:apple")
        let line = AnalyticsEngine.sleepProvenanceLine(
            provenance: .imported("whoop"), hoursAsleepMin: 410, sourceRowId: "imp-42")
        XCTAssertTrue(line.contains("provenance=imported:whoop"), line)
        XCTAssertTrue(line.contains("hoursAsleep=410"), line)
        XCTAssertTrue(line.contains("sourceRowId=imp-42"), line)
    }

    func testCompositeMatchesRestComposite() {
        // The line's composite= value must equal Rest.composite from the same inputs (cannot diverge).
        let tst = 7.5 * 3600.0
        let line = AnalyticsEngine.Rest.subScoreLine(
            tstSeconds: tst, efficiency: 0.9, needHours: 8.0, consistency: 0.7,
            groupFragments: 2, groupInBedSeconds: 8.0 * 3600.0)
        let composite = AnalyticsEngine.Rest.composite(
            tstSeconds: tst, efficiency: 0.9, needHours: 8.0, consistency: 0.7)
        let r2 = (composite * 100.0).rounded() / 100.0
        XCTAssertTrue(line.contains("composite=\(r2)"), line)
    }

    // #319: byte-parity with Android SleepMotionLineTest — identical expected strings.
    func testSleepMotionLine() {
        XCTAssertEqual(
            AnalyticsEngine.sleepMotionLine(day: "2026-07-12", grav: 118, hr: 590, sparse: true,
                                            useSleepStagerV2: false, family: .whoop4),
            "sleep-motion day=2026-07-12 grav=118 hr=590 sparse=true stager=V1 family=whoop4")
        XCTAssertEqual(
            AnalyticsEngine.sleepMotionLine(day: "2026-07-12", grav: 800, hr: 590, sparse: false,
                                            useSleepStagerV2: true, family: .whoop5),
            "sleep-motion day=2026-07-12 grav=800 hr=590 sparse=false stager=V2 family=whoop5")
    }

    // MARK: - #271 onset trace (over-early WHOOP 4.0 bedtime)

    func testMedianBpm() {
        XCTAssertNil(AnalyticsEngine.medianBpm([]))
        XCTAssertEqual(AnalyticsEngine.medianBpm([60]), 60)
        XCTAssertEqual(AnalyticsEngine.medianBpm([50, 70, 60]), 60)        // sorted 50,60,70 → idx 1
        XCTAssertEqual(AnalyticsEngine.medianBpm([50, 60, 70, 80]), 70)    // count 4 → idx 2 (upper-middle)
    }

    func testSleepOnsetLineHrNotDipped() {
        // HR still near baseline at onset → ratio ~1.0 → suspected pre-onset-awake over-staging.
        let line = AnalyticsEngine.sleepOnsetLine(onsetTs: 1_700_000_000, hrAtOnsetBpm: 58, baselineHrBpm: 60)
        XCTAssertEqual(line, "sleep-onset onsetTs=1700000000 hrAtOnset=58 baselineHr=60 hrRatio=0.97")
    }

    func testSleepOnsetLineHrDipped() {
        // A real onset: HR dipped well below baseline → ratio < 0.9 (cf. morningReonsetRestingHRMult).
        let line = AnalyticsEngine.sleepOnsetLine(onsetTs: 1_700_000_000, hrAtOnsetBpm: 48, baselineHrBpm: 64)
        XCTAssertTrue(line.contains("hrRatio=0.75"), line)
    }

    func testSleepOnsetLineZeroBaselineIsSafe() {
        let line = AnalyticsEngine.sleepOnsetLine(onsetTs: 1, hrAtOnsetBpm: 50, baselineHrBpm: 0)
        XCTAssertTrue(line.contains("hrRatio=0.0"), line)
    }
}
