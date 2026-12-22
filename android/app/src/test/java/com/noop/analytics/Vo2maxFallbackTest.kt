package com.noop.analytics

import com.noop.data.DailyMetric
import com.noop.data.Vo2MaxEstimator
import com.noop.data.WorkoutRow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/**
 * #1391: VO₂max is offered even WITHOUT a waist. `fitnessAgeRows` persists `vo2max_est` = the Nes 2011
 * waist-based estimate when a waist is set, else the Jurca 2005 height/weight estimate, and the Uth 2004
 * HR-ratio (15.3·HRmax/RHR, HRmax = Tanaka(age)) only without height or weight. Recent runs beat all three.
 */
class Vo2maxFallbackTest {
    // ≥ minCoverageDays (4) RHR nights + strain so the fitness-age gate can compute.
    private fun gate(rhr: Int) = (0 until 7).map {
        DailyMetric(deviceId = "my-whoop", day = "2026-08-%02d".format(9 + it), restingHr = rhr, strain = 50.0)
    }

    @Test
    fun noWaistAndNoWeight_fallsBackToUthHrRatioEstimate() {
        val profile = UserProfile(age = 40.0, sex = "male", waistCm = 0.0, weightKg = 0.0)
        val rows = IntelligenceEngine.fitnessAgeRows(gate(rhr = 60), profile, "my-whoop-biolog", "2026-08-15")
        val vo2 = rows.firstOrNull { it.key == "vo2max_est" }
        assertNotNull("without a waist, VO₂max must still be offered via the Uth fallback", vo2)
        // Uth: 15.3 × Tanaka(40)=180 / RHR 60 = 45.9
        assertEquals(15.3 * StrainScorer.tanakaHRmax(40.0) / 60.0, vo2!!.value, 1e-6)
    }

    @Test
    fun waistSet_usesTheNesWaistBasedEstimate() {
        val noWaist = UserProfile(age = 40.0, sex = "male", waistCm = 0.0)
        val withWaist = UserProfile(age = 40.0, sex = "male", waistCm = 90.0, heightCm = 175.0, weightKg = 80.0)
        val jurca = IntelligenceEngine.fitnessAgeRows(gate(60), noWaist, "my-whoop-biolog", "2026-08-15")
            .first { it.key == "vo2max_est" }.value
        val nes = IntelligenceEngine.fitnessAgeRows(gate(60), withWaist, "my-whoop-biolog", "2026-08-15")
            .first { it.key == "vo2max_est" }.value
        // With a waist the persisted value is the Nes waist-based estimate (waist term present)…
        val paIndex = FitnessAgeEngine.physicalActivityIndexFromStrain(7, 50.0)
        assertEquals(FitnessAgeEngine.estimateVO2max(40.0, "male", 90.0, 60.0, paIndex), nes, 1e-6)
        // …and it is a different number from the waist-free one.
        assertTrue("Nes (waist) and Jurca (height/weight) estimates should differ", abs(nes - jurca) > 0.01)
    }

    @Test
    fun jurcaMatchesTheEquationWorkedByHand() {
        // 18.07 + 2.77 − 4.0 − 0.17·25 − 0.03·60 + 1.76 = 12.55 METs × 3.5
        assertEquals(43.925, FitnessAgeEngine.estimateVO2maxJurca(40.0, "male", 25.0, 60.0, 4), 1e-9)
        assertEquals(34.23, FitnessAgeEngine.estimateVO2maxJurca(40.0, "female", 25.0, 60.0, 4), 1e-9)
    }

    private fun run(distanceM: Double?, avgHr: Int?, minutes: Int = 30, maxHr: Int = 170) = WorkoutRow(
        deviceId = "my-whoop", startTs = 0, endTs = minutes * 60L, sport = "Running", source = "manual",
        avgHr = avgHr, maxHr = maxHr, distanceM = distanceM,
    )

    @Test
    fun recentRunsBeatTheRestingFormulas() {
        val profile = UserProfile(age = 40.0, sex = "male", waistCm = 90.0)
        // 5 km in 30 min = 166.7 m/min; HRmax 180, rest 60, average 150 → 75 % of reserve.
        val (value, method) = IntelligenceEngine.vo2Max(gate(60), profile, listOf(run(5000.0, 150)))!!
        assertEquals(Vo2MaxEstimator.RUN, method)
        assertEquals(3.5 + 0.2 * (5000.0 / 30.0) / 0.75, value, 1e-6)
        // A higher heart rate seen in the run, then the user's own max, each replace the age estimate.
        val seen = IntelligenceEngine.vo2Max(gate(60), profile, listOf(run(5000.0, 150, maxHr = 195)))!!.first
        val own = IntelligenceEngine.vo2Max(
            gate(60), profile.copy(hrMaxOverride = 175.0), listOf(run(5000.0, 150, maxHr = 195)))!!.first
        assertEquals(3.5 + 0.2 * (5000.0 / 30.0) / (90.0 / 135.0), seen, 1e-6)
        assertEquals(3.5 + 0.2 * (5000.0 / 30.0) / (90.0 / 115.0), own, 1e-6)
    }

    @Test
    fun runsThatCannotSupportAnEstimateAreIgnored() {
        val profile = UserProfile(age = 40.0, sex = "male", waistCm = 90.0)
        val unusable = listOf(
            run(null, 150), run(5000.0, null), run(2000.0, 150, minutes = 10), // no distance, no HR, too short
            run(3000.0, 150), run(15000.0, 150), run(5000.0, 100),             // walking, too fast, too easy
        )
        assertEquals(Vo2MaxEstimator.NES, IntelligenceEngine.vo2Max(gate(60), profile, unusable)!!.second)
    }

    @Test
    fun newlyComputedPoint_recordsTheEstimatorUsedAtComputeTime() {
        val computedId = "my-whoop-biolog"
        val noWaist = UserProfile(age = 40.0, sex = "male", waistCm = 0.0)
        val withWaist = UserProfile(age = 40.0, sex = "male", waistCm = 90.0)
        fun method(p: UserProfile) = IntelligenceEngine.vo2Max(gate(60), p)?.second
        val jurcaRows = IntelligenceEngine.fitnessAgeRows(gate(60), noWaist, computedId, "2026-08-15")
        val nesRows = IntelligenceEngine.fitnessAgeRows(gate(60), withWaist, computedId, "2026-08-22")

        val jurca = IntelligenceEngine.vo2MaxProvenance(jurcaRows, method(noWaist), computedId).single()
        val nes = IntelligenceEngine.vo2MaxProvenance(nesRows, method(withWaist), computedId).single()

        assertEquals("jurca", jurca.sourceId)
        assertEquals("2026-08-15", jurca.day)
        assertEquals("vo2max_est", jurca.key)
        assertEquals("nes", nes.sourceId)
        assertEquals(Vo2MaxEstimator.JURCA, Vo2MaxEstimator.fromProvenanceId(jurca.sourceId))
        assertEquals(Vo2MaxEstimator.NES, Vo2MaxEstimator.fromProvenanceId(nes.sourceId))
    }

    @Test
    fun missingLegacyProvenance_remainsUnknown() {
        assertEquals(null, Vo2MaxEstimator.fromProvenanceId(null))
        assertEquals(null, Vo2MaxEstimator.fromProvenanceId("my-whoop"))
    }
}
