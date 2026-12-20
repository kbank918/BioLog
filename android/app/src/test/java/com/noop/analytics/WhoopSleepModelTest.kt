package com.noop.analytics

import com.noop.data.DailyMetric
import org.junit.Assert.assertEquals
import org.junit.Test

class WhoopSleepModelTest {
    private fun d(day: String, slept: Double?, effort: Double? = null) =
        DailyMetric(deviceId = "w", day = day, totalSleepMin = slept, strain = effort)

    @Test fun shortNightCarriesDebtIntoTheNextNightsNeed() {
        val n = WhoopSleepModel.run(listOf(d("2026-06-01", 360.0), d("2026-06-02", 480.0), d("2026-06-03", 500.0)))
        assertEquals(438.0, n["2026-06-01"]!!.needMin, 1e-9)
        assertEquals(0.53 * (438.0 - 360.0), n["2026-06-02"]!!.debtMin, 1e-9)
        assertEquals(438.0 + 0.53 * 78.0, n["2026-06-02"]!!.needMin, 1e-9)
        assertEquals(0.0, n["2026-06-03"]!!.debtMin, 1e-9) // 480 covered need + debt
    }

    @Test fun yesterdaysStrainAndNapsMoveTonightsNeed() {
        // Effort 100 on NOOP's axis = strain 21 on WHOOP's: +21 x 4.25 min; a 30-min nap that day: -30 min.
        val days = listOf(d("2026-06-01", 500.0, effort = 100.0), d("2026-06-02", 500.0, effort = 0.0))
        val n = WhoopSleepModel.run(days, napMinByDay = mapOf("2026-06-01" to 30.0))
        assertEquals(438.0 + 21.0 * 4.25 - 30.0, n["2026-06-02"]!!.needMin, 1e-9)
    }

    @Test fun missingNightHoldsDebt_andNeedHasAFloor() {
        val n = WhoopSleepModel.run(
            listOf(d("2026-06-01", 300.0), d("2026-06-02", null), d("2026-06-03", 600.0)),
            napMinByDay = mapOf("2026-06-02" to 400.0),
        )
        assertEquals(n["2026-06-02"]!!.debtMin, n["2026-06-03"]!!.debtMin, 1e-9)
        assertEquals(WhoopSleepModel.MIN_NEED_MIN, n["2026-06-03"]!!.needMin, 1e-9)
    }
}
