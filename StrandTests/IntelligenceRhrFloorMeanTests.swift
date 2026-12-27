import XCTest
@testable import Strand

/// Pins the strap-log line that carries both resting heart rates of a night. BioLog's `restingHr` is the night MEAN,
/// as WHOOP reports it; the line also names the FLOOR (the lowest sustained 5 minutes) so a report can show how far
/// apart they are. Kotlin twin: `IntelligenceRhrFloorMeanTest`, byte-identical lines.
@MainActor
final class IntelligenceRhrFloorMeanTests: XCTestCase {

    private typealias IE = IntelligenceEngine

    func testBothNumbersShipWhenTheFloorIsBelowTheMean() {
        // An in-bed stretch that dips to a 48 bpm floor but averages 55: both numbers ship.
        let bpms = [48, 50, 52, 55, 58, 60, 62]   // mean = 55.0 → "55"
        let line = IE.rhrFloorMeanLogLine(day: "2026-06-12", floor: 48, inBedBpms: bpms)
        XCTAssertEqual(line,
            "rhr day=2026-06-12 floor=48 nightMean=55 inBedSamples=7 "
            + "(mean = BioLog RHR; floor = lowest sustained 5 minutes)")
    }

    func testMeanRoundsToNearest() {
        // 50,51,52,54 → 207/4 = 51.75 → rounds to 52 (banker-free .rounded()), matching Kotlin Math.round.
        let line = IE.rhrFloorMeanLogLine(day: "2026-06-13", floor: 50, inBedBpms: [50, 51, 52, 54])
        XCTAssertTrue(line.contains("floor=50 nightMean=52 inBedSamples=4"), line)
    }

    func testEmptyInBed_meanIsNil() {
        // A banked floor but no HR sample fell inside a matched session (edge): mean reads "nil", not 0,
        // and the line is still emitted so the night stays visible in the log.
        let line = IE.rhrFloorMeanLogLine(day: "2026-06-12", floor: 47, inBedBpms: [])
        XCTAssertEqual(line,
            "rhr day=2026-06-12 floor=47 nightMean=nil inBedSamples=0 "
            + "(mean = BioLog RHR; floor = lowest sustained 5 minutes)")
    }

    func testFloorNeverExceedsMean_byConstruction() {
        // Sanity on the framing itself: across any in-bed set the floor (a min over the same span) is
        // <= the mean.
        let bpms = [44, 46, 49, 53, 57, 61]
        let mean = Double(bpms.reduce(0, +)) / Double(bpms.count)
        XCTAssertLessThanOrEqual(Double(bpms.min()!), mean)
    }

    func testLineCarriesNoEmDash() {
        // House style: never an em-dash in shared text.
        let line = IE.rhrFloorMeanLogLine(day: "2026-06-12", floor: 48, inBedBpms: [48, 60])
        XCTAssertFalse(line.contains("—"))
    }
}
