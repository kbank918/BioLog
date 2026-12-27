import XCTest
@testable import Strand
import StrandAnalytics
import WhoopStore

/// #1391: VO₂max is offered even WITHOUT a waist. `fitnessAgeRows` persists `vo2max_est` = the Nes 2011 waist-based
/// estimate when a waist is set, else the Jurca 2005 height/weight estimate, and the Uth 2004 HR ratio
/// (15.3·HRmax/RHR, HRmax = Tanaka(age)) only without height or weight. Recent runs beat all three.
/// Twin of the Android Vo2maxFallbackTest.
@MainActor
final class Vo2maxFallbackTests: XCTestCase {
    private typealias IE = IntelligenceEngine

    private func profile(waistCm: Double = 0, weightKg: Double = 80, hrMaxOverride: Int = 0) -> IE.WeeklyProfile {
        IE.WeeklyProfile(age: 40, sex: "male", waistCm: waistCm, heightCm: 175, weightKg: weightKg,
                         hrMaxOverride: hrMaxOverride)
    }

    /// ≥ minCoverageDays (4) RHR nights + strain so the fitness-age gate can compute.
    private let gate: [DailyMetric] = (0..<7).map { i in
        DailyMetric(day: String(format: "2026-08-%02d", 9 + i), totalSleepMin: nil, efficiency: nil,
                    deepMin: nil, remMin: nil, lightMin: nil, disturbances: nil, restingHr: 60,
                    avgHrv: nil, recovery: nil, strain: 50, exerciseCount: nil)
    }

    private func stored(_ p: IE.WeeklyProfile) -> Double? {
        IE.fitnessAgeRows(gateDays: gate, profile: p, satKey: "2026-08-15").first { $0.key == "vo2max_est" }?.value
    }

    func testNoWaistAndNoWeightFallsBackToTheUthHrRatio() throws {
        // Uth: 15.3 × Tanaka(40)=180 / RHR 60 = 45.9
        XCTAssertEqual(try XCTUnwrap(stored(profile(weightKg: 0))), 15.3 * 180 / 60, accuracy: 1e-6)
    }

    func testWaistSetUsesTheNesWaistBasedEstimate() throws {
        let nes = try XCTUnwrap(stored(profile(waistCm: 90)))
        let paIndex = FitnessAgeEngine.physicalActivityIndexFromStrain(activeDaysPerWeek: 7, meanActiveStrain: 50)
        XCTAssertEqual(nes, FitnessAgeEngine.estimateVO2max(age: 40, sex: "male", waistCm: 90,
                                                            restingHR: 60, paIndex: paIndex), accuracy: 1e-6)
        XCTAssertGreaterThan(abs(nes - (try XCTUnwrap(stored(profile())))), 0.01, "not the waist-free number")
    }

    func testJurcaMatchesTheEquationWorkedByHand() {
        // 18.07 + 2.77 − 4.0 − 0.17·25 − 0.03·60 + 1.76 = 12.55 METs × 3.5
        XCTAssertEqual(FitnessAgeEngine.estimateVO2maxJurca(age: 40, sex: "male", bmi: 25, restingHR: 60,
                                                            activeDaysPerWeek: 4), 43.925, accuracy: 1e-9)
        XCTAssertEqual(FitnessAgeEngine.estimateVO2maxJurca(age: 40, sex: "female", bmi: 25, restingHR: 60,
                                                            activeDaysPerWeek: 4), 34.23, accuracy: 1e-9)
    }

    private func run(_ distanceM: Double?, _ avgHr: Int?, minutes: Int = 30, maxHr: Int = 170) -> WorkoutRow {
        WorkoutRow(startTs: 0, endTs: minutes * 60, sport: "Running", source: "manual", durationS: nil,
                   energyKcal: nil, avgHr: avgHr, maxHr: maxHr, strain: nil, distanceM: distanceM,
                   zonesJSON: nil, notes: nil, steps: nil)
    }

    func testRecentRunsBeatTheRestingFormulas() throws {
        // 5 km in 30 min = 166.7 m/min; HRmax 180, rest 60, average 150 → 75 % of reserve.
        let first = try XCTUnwrap(IE.vo2Max(gateDays: gate, profile: profile(waistCm: 90), runs: [run(5000, 150)]))
        XCTAssertEqual(first.estimator, .run)
        XCTAssertEqual(first.value, 3.5 + 0.2 * (5000.0 / 30.0) / 0.75, accuracy: 1e-6)
        // A higher heart rate seen in the run, then the user's own max, each replace the age estimate.
        let high = [run(5000, 150, maxHr: 195)]
        let seen = try XCTUnwrap(IE.vo2Max(gateDays: gate, profile: profile(waistCm: 90), runs: high))
        let own = try XCTUnwrap(IE.vo2Max(gateDays: gate, profile: profile(waistCm: 90, hrMaxOverride: 175), runs: high))
        XCTAssertEqual(seen.value, 3.5 + 0.2 * (5000.0 / 30.0) / (90.0 / 135.0), accuracy: 1e-6)
        XCTAssertEqual(own.value, 3.5 + 0.2 * (5000.0 / 30.0) / (90.0 / 115.0), accuracy: 1e-6)
    }

    func testRunsThatCannotSupportAnEstimateAreIgnored() {
        let unusable = [
            run(nil, 150), run(5000, nil), run(2000, 150, minutes: 10),   // no distance, no HR, too short
            run(3000, 150), run(15000, 150), run(5000, 100),              // walking, too fast, too easy
        ]
        XCTAssertEqual(IE.vo2Max(gateDays: gate, profile: profile(waistCm: 90), runs: unusable)?.estimator, .nes)
    }

    func testNewlyComputedPointRecordsTheEstimatorUsedAtComputeTime() {
        func method(_ p: IE.WeeklyProfile) -> ScoreInputProvenanceRow? {
            IE.vo2MaxProvenance(points: IE.fitnessAgeRows(gateDays: gate, profile: p, satKey: "2026-08-15"),
                                estimator: IE.vo2Max(gateDays: gate, profile: p)?.estimator).first
        }
        let jurca = method(profile())
        XCTAssertEqual(jurca?.sourceId, Vo2MaxEstimator.jurca.rawValue)
        XCTAssertEqual(jurca?.day, "2026-08-15")
        XCTAssertEqual(jurca?.key, "vo2max_est")
        XCTAssertEqual(method(profile(waistCm: 90))?.sourceId, Vo2MaxEstimator.nes.rawValue)
        XCTAssertNil(Vo2MaxEstimator(rawValue: "my-whoop"))
    }
}
