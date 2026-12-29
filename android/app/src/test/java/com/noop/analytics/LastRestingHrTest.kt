package com.noop.analytics

import com.noop.data.DailyMetric
import com.noop.data.HrSample
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** A day without a scored night is measured from the last resting heart rate, not from 60. */
class LastRestingHrTest {
    private fun d(day: String, rhr: Int?) = DailyMetric(deviceId = "w", day = day, restingHr = rhr)

    @Test fun usesTheNewestMeasuredValue_neverALaterOne() {
        val days = listOf(d("2026-06-04", 80), d("2026-06-01", 70), d("2026-06-02", 75), d("2026-06-03", null))
        assertEquals(75.0, StrainScorer.lastRestingHr(days, "2026-06-03")!!, 0.0)
        assertEquals(70.0, StrainScorer.lastRestingHr(days, "2026-06-01")!!, 0.0)
        assertNull(StrainScorer.lastRestingHr(days, "2026-05-31"))
        // The engine lists this pass's own nights before the stored rows.
        assertEquals(50.0, StrainScorer.lastRestingHr(listOf(d("2026-06-02", 50)) + days, "2026-06-02")!!, 0.0)
    }

    @Test fun aDayWithoutANightIsScoredFromIt() {
        val start = AnalyticsEngine.dayStartUtcSeconds("2026-06-03")
        val hr = (0 until 4 * 3_600L).map { HrSample("w", start + 10 * 3_600L + it, 100) }
        fun strain(last: Double?) = AnalyticsEngine.analyzeDay(
            day = "2026-06-03", hr = hr, profile = UserProfile(), maxHROverride = 190.0,
            effortMethod = StrainScorer.Method.WHOOP, lastRestingHR = last,
        ).daily.also { assertNull(it.restingHr) }.strain!!
        fun want(rest: Double) = StrainScorer.strain(
            hr, maxHR = 190.0, restingHR = rest, method = StrainScorer.Method.WHOOP, sex = UserProfile().sex,
        )!!
        assertEquals(want(50.0), strain(50.0), 1e-9)
        assertEquals(want(StrainScorer.defaultRestingHR), strain(null), 1e-9)
        assertNotEquals(strain(null), strain(50.0), 0.1)
    }
}
