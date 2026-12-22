package com.noop.analytics

import com.noop.data.DailyMetric
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/**
 * #1493: VO₂max jumped between two values with nothing to explain it — "always around 50, all of a sudden
 * it is 64", then 51 again the same day.
 *
 * A missing waist does not blank VO₂max, it silently swaps the estimator. `FitnessAgeEngine.compute`
 * returns the waist-based Nes value only when a waist is supplied, and `fitnessAgeRows` otherwise falls
 * back to the Uth HR-ratio formula — writing THAT under the same "vo2max_est" key, with the card labelling
 * both simply "Estimated".
 *
 * Two passes built their own `UserProfile` longhand and one of them omitted `waistCm`, so the post-offload
 * pass scored with Uth while the 15-minute pass scored with Nes, and the card showed whichever ran last.
 * Both now build through `ProfileStore.toUserProfile()`.
 *
 * These tests pin the mechanism rather than the plumbing, because it is what makes the bug invisible: the
 * two estimators disagree by a wide margin for exactly the population that sets a waist in the first place.
 */
class Vo2MaxWaistProfileTest {

    private val computedId = "my-whoop-biolog"
    private val satKey = "2026-08-15"

    /** Seven nights of wear, comfortably past the 4-day coverage floor, with a fit user's resting HR. */
    private fun week(restingHr: Int = 43) = (1..7).map { i ->
        DailyMetric(
            deviceId = computedId, day = "2026-08-0$i",
            restingHr = restingHr, strain = 120.0,
        )
    }

    private fun profile(waistCm: Double) = UserProfile(
        weightKg = 78.0, heightCm = 182.0, age = 40.0, sex = "male", waistCm = waistCm,
    )

    private fun vo2(rows: List<com.noop.data.MetricSeriesRow>): Double? =
        rows.firstOrNull { it.key == "vo2max_est" }?.value

    /**
     * The jump users saw (#1493) was the waist-free formula reading ~14 higher for a fit person. With the
     * height/weight formula in its place, losing the waist must no longer move the number visibly.
     */
    @Test fun losingTheWaistNoLongerMovesTheNumberMuch() {
        val withWaist = vo2(IntelligenceEngine.fitnessAgeRows(week(), profile(92.0), computedId, satKey))!!
        val without = vo2(IntelligenceEngine.fitnessAgeRows(week(), profile(0.0), computedId, satKey))!!
        assertTrue("$withWaist vs $without", abs(without - withWaist) < 3.0)
    }

    /**
     * The fix's actual contract: a profile that carries the waist takes the Nes branch. Pinned by value so
     * "carries the waist" cannot degrade into "happens to produce something".
     */
    @Test fun aProfileCarryingTheWaistTakesTheNesBranch() {
        val withWaist = vo2(IntelligenceEngine.fitnessAgeRows(week(), profile(92.0), computedId, satKey))
        val nes = FitnessAgeEngine.compute(
            age = 40.0, sex = "male", restingHR = 43.0,
            paIndex = FitnessAgeEngine.physicalActivityIndexFromStrain(7, 120.0),
            waistCm = 92.0,
        )?.vo2max
        assertNotNull(nes)
        assertEquals(nes!!, withWaist!!, 0.001)
    }
}
