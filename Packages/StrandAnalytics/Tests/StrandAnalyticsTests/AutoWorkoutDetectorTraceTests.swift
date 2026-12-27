import XCTest
@testable import StrandAnalytics
import WhoopProtocol

/// The Workouts & GPS test mode's pure traces. Proves the auto-detect trace returns the SAME
/// [DetectedWorkout] detect(...) does (byte-identical) AND names why each window was offered or dropped,
/// plus the WorkoutsTrace line formatters and the WorkoutsReadout parser. Twin of the Android
/// AutoWorkoutDetectorTraceTest. No em-dashes.
final class AutoWorkoutDetectorTraceTests: XCTestCase {

    /// A flat 1 Hz HR block [start, start+durS) at `bpm`.
    private func block(_ start: Int, _ durS: Int, _ bpm: Int) -> [(ts: Int, bpm: Int)] {
        (0..<durS).map { (ts: start + $0, bpm: bpm) }
    }

    private func elapsedSpan(_ start: Int, _ elapsedS: Int, _ bpm: Int) -> [(ts: Int, bpm: Int)] {
        (0...elapsedS).map { (ts: start + $0, bpm: bpm) }
    }

    func testTraceResultsAreByteIdenticalToDetect() {
        let start = 1_000_000
        let durS = 20 * 60
        let hr = block(start - 600, 600, 65) + block(start, durS, 120) + block(start + durS, 600, 65)
        let plain = AutoWorkoutDetector.detect(hr: hr, restingBpm: 60)
        let (traced, lines) = AutoWorkoutDetector.detectTrace(hr: hr, restingBpm: 60)
        XCTAssertEqual(traced, plain)
        XCTAssertEqual(traced.count, 1)
        // Inputs + thresholds lines present.
        XCTAssertTrue(lines.contains { $0.hasPrefix("autoDetect path=autoDetect hrSamples=") })
        XCTAssertTrue(lines.contains { $0.contains("autoDetect thresholds elevatedMargin=30bpm") })
        XCTAssertTrue(lines.contains { $0.contains("verdict=offered") })
        XCTAssertTrue(lines.contains { $0.contains("autoDetect result windows=1") })
        XCTAssertFalse(lines.contains { $0.contains("\u{2014}") })
    }

    func testTraceNamesNoSustainedSpan() {
        // All rest, never above the floor → no span; the trace must say why.
        let hr = block(1_000_000, 1_800, 65)
        let (traced, lines) = AutoWorkoutDetector.detectTrace(hr: hr, restingBpm: 60)
        XCTAssertTrue(traced.isEmpty)
        XCTAssertTrue(lines.contains { $0.contains("why=noSustainedSpan") })
        XCTAssertTrue(lines.contains { $0.contains("result windows=0") })
    }

    func testTraceNamesSavedOverlapDrop() {
        // A real 20-min window, but a saved span covers it → detect returns [], trace says why.
        let start = 1_000_000
        let durS = 20 * 60
        let hr = block(start, durS, 120)
        let saved = [SavedWorkoutSpan(startSec: start - 60, endSec: start + durS + 60)]
        let plain = AutoWorkoutDetector.detect(hr: hr, restingBpm: 60, savedSpans: saved)
        let (traced, lines) = AutoWorkoutDetector.detectTrace(hr: hr, restingBpm: 60, savedSpans: saved)
        XCTAssertEqual(traced, plain)
        XCTAssertTrue(traced.isEmpty)
        XCTAssertTrue(lines.contains { $0.contains("verdict=dropped why=overlapsSavedWorkout") })
    }

    func testSavedOverlapEvidenceMatchesOracleAndPreservesPolicy() {
        let start = 1_000_000
        let end = start + 5400
        let hr = elapsedSpan(start, 5400, 120)
        let cases: [(String, [SavedWorkoutSpan])] = [
            ("short", [SavedWorkoutSpan(startSec: start + 600, endSec: start + 780)]),
            ("full", [SavedWorkoutSpan(startSec: start, endSec: end)]),
            ("partialBefore", [SavedWorkoutSpan(startSec: start - 300, endSec: start + 180)]),
            ("partialAfter", [SavedWorkoutSpan(startSec: end - 180, endSec: end + 300)]),
            ("enclosing", [SavedWorkoutSpan(startSec: start - 300, endSec: end + 300)]),
            ("touchStart", [SavedWorkoutSpan(startSec: start - 180, endSec: start)]),
            ("touchEnd", [SavedWorkoutSpan(startSec: end, endSec: end + 180)]),
            ("disjoint", [SavedWorkoutSpan(startSec: start - 180, endSec: start - 1)]),
            ("multiple", [SavedWorkoutSpan(startSec: end, endSec: end + 180),
                           SavedWorkoutSpan(startSec: start + 600, endSec: start + 780),
                           SavedWorkoutSpan(startSec: start - 300, endSec: start + 180)]),
        ]
        var actual: [String] = []
        for (name, saved) in cases {
            let (results, trace) = AutoWorkoutDetector.detectTrace(hr: hr, restingBpm: 60, savedSpans: saved)
            XCTAssertEqual(results, AutoWorkoutDetector.detect(hr: hr, restingBpm: 60, savedSpans: saved))
            XCTAssertEqual(trace, AutoWorkoutDetector.detectTrace(
                hr: hr, restingBpm: 60, savedSpans: Array(saved.reversed())).trace)
            actual.append("\(name) results=\(results.count)")
            actual += trace.filter { $0.hasPrefix("autoDetect savedOverlap ") }
        }
        // Verbatim standalone Swift oracle output, also pinned in the Kotlin twin.
        XCTAssertEqual(actual.joined(separator: "\n"), """
            short results=0
            autoDetect savedOverlap candidateSec=5400 savedSec=180 overlapSec=180 savedToCandidate=180/5400
            full results=0
            autoDetect savedOverlap candidateSec=5400 savedSec=5400 overlapSec=5400 savedToCandidate=5400/5400
            partialBefore results=0
            autoDetect savedOverlap candidateSec=5400 savedSec=480 overlapSec=180 savedToCandidate=480/5400
            partialAfter results=0
            autoDetect savedOverlap candidateSec=5400 savedSec=480 overlapSec=180 savedToCandidate=480/5400
            enclosing results=0
            autoDetect savedOverlap candidateSec=5400 savedSec=6000 overlapSec=5400 savedToCandidate=6000/5400
            touchStart results=0
            autoDetect savedOverlap candidateSec=5400 savedSec=180 overlapSec=0 savedToCandidate=180/5400
            touchEnd results=0
            autoDetect savedOverlap candidateSec=5400 savedSec=180 overlapSec=0 savedToCandidate=180/5400
            disjoint results=1
            multiple results=0
            autoDetect savedOverlap candidateSec=5400 savedSec=480 overlapSec=180 savedToCandidate=480/5400
            autoDetect savedOverlap candidateSec=5400 savedSec=180 overlapSec=180 savedToCandidate=180/5400
            autoDetect savedOverlap candidateSec=5400 savedSec=180 overlapSec=0 savedToCandidate=180/5400
            """)
    }

    func testTraceNamesMotionNotConfirmed() {
        // A real HR window but a flat (no-motion) series → motion-confirm gate drops it.
        let start = 1_000_000
        let durS = 20 * 60
        let hr = block(start, durS, 120)
        let motion = (0..<durS).map { AutoWorkoutDetector.MotionPoint(ts: start + $0, intensity: 0.0) }
        let plain = AutoWorkoutDetector.detect(hr: hr, restingBpm: 60, motion: motion)
        let (traced, lines) = AutoWorkoutDetector.detectTrace(hr: hr, restingBpm: 60, motion: motion)
        XCTAssertEqual(traced, plain)
        XCTAssertTrue(traced.isEmpty)
        XCTAssertTrue(lines.contains { $0.contains("verdict=dropped why=motionNotConfirmed") })
    }

    func testTraceUsesAnExplicitDurationWithoutChangingDefault() {
        let start = 2_000_000
        let hr = elapsedSpan(start, 10 * 60, 120)

        XCTAssertTrue(AutoWorkoutDetector.detect(hr: hr, restingBpm: 60).isEmpty)
        let (traced, lines) = AutoWorkoutDetector.detectTrace(
            hr: hr, restingBpm: 60, minimumSustainedMinutes: 10.0, path: "shadow")

        XCTAssertEqual(traced.count, 1)
        XCTAssertTrue(lines.contains { $0.contains("path=shadow") })
        XCTAssertTrue(lines.contains { $0.contains("minSustainedMin=10.0") })
    }

    func testWorkoutsTraceLineShapes() {
        XCTAssertEqual(
            WorkoutsTrace.sessionLine(event: "start", sportKey: "running", hrSamples: 0),
            "session event=start sport=running hrSamples=0")
        XCTAssertEqual(
            WorkoutsTrace.sessionLine(event: "end", sportKey: "running", hrSamples: 1200,
                                      durationSec: 1260, gpsPoints: 240),
            "session event=end sport=running hrSamples=1200 durationSec=1260 gpsPoints=240")
        XCTAssertEqual(
            WorkoutsTrace.gpsLine(rawFixes: 250, acceptedPoints: 240, distanceM: 5012.6),
            "gps rawFixes=250 accepted=240 distanceM=5013 (filter: accuracy+speed gate)")
        XCTAssertEqual(
            WorkoutsTrace.dedupLine(sportKey: "running", keptSource: "strap", droppedSource: "apple",
                                    keptRichness: 5, droppedRichness: 1),
            "dedup sport=running kept=strap(richness=5) dropped=apple(richness=1) (same activity, richer kept)")
        // #1735/#2187: analytics bouts never create generic workout rows. They either remain analytics-only
        // or enrich/drop against a real manual/imported workout.
        XCTAssertEqual(
            WorkoutsTrace.detectedBoutLine(verdict: "analyticsOnly", durMin: 42, avgBpm: 148),
            "detectedBout verdict=analyticsOnly durMin=42 avgBpm=148")
        XCTAssertEqual(
            WorkoutsTrace.detectedBoutLine(verdict: "droppedOverlap", durMin: 42, avgBpm: 148,
                                                 overlapSource: "manual"),
            "detectedBout verdict=droppedOverlap durMin=42 avgBpm=148 overlapSource=manual")
        XCTAssertEqual(
            WorkoutsTrace.detectedBoutLine(verdict: "droppedOverlapBackfilled", durMin: 42, avgBpm: 148,
                                            overlapSource: "apple"),
            "detectedBout verdict=droppedOverlapBackfilled durMin=42 avgBpm=148 overlapSource=apple")
    }

    func testWorkoutsReadoutParsesLastSession() {
        let tail = [
            "[workouts] session event=start sport=running hrSamples=0",
            "[workouts] session event=end sport=running hrSamples=1200 durationSec=1260 gpsPoints=240",
        ]
        XCTAssertEqual(WorkoutsReadout.lastSessionSummary(taggedTail: tail),
                       "event=end sport=running hrSamples=1200 durationSec=1260 gpsPoints=240")
        XCTAssertNil(WorkoutsReadout.lastSessionSummary(taggedTail: []))
    }
}
