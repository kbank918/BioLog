package com.noop.analytics

import com.noop.data.DailyMetric
import com.noop.data.SleepSession
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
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
        val days = listOf(d("2026-06-01", 540.0, effort = 100.0), d("2026-06-02", 500.0, effort = 0.0))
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

    @Test fun tonightCarriesLastNightsShortfall_andIsWhatThatNightIsLaterScoredAgainst() {
        val days = listOf(d("2026-06-01", 480.0, 40.0), d("2026-06-02", 204.0, 60.0))
        val tonight = WhoopSleepModel.tonight(days)
        assertEquals(WhoopSleepModel.run(days + d("2026-06-03", 400.0))["2026-06-03"], tonight)
        assertEquals(0.53 * (WhoopSleepModel.run(days + d("2026-06-03", 400.0))["2026-06-02"]!!.needMin - 204.0), tonight.debtMin, 1e-9)
        assertEquals(438.0 + tonight.debtMin + 4.25 * 0.21 * 60.0, tonight.needMin, 1e-9)
        // A row opened after midnight, before the sleep: that row's own night is still the one to come.
        assertEquals(tonight.debtMin, WhoopSleepModel.tonight(days + d("2026-06-03", null, 1.0)).debtMin, 1e-9)
        assertEquals(WhoopSleepModel.BASE_NEED_MIN, WhoopSleepModel.tonight(emptyList()).needMin, 1e-9)
    }

    @Test fun todaysRisingStrainKeepsTheCacheSignature_butAChangedNightDoesNot() {
        fun history(todayEffort: Double, lastSleep: Double) =
            listOf(d("2026-06-01", 450.0), d("2026-06-02", lastSleep, 50.0), d("2026-06-03", 450.0, todayEffort))
        fun need(todayEffort: Double, lastSleep: Double = 450.0) =
            WhoopSleepModel.NeedHours(history(todayEffort, lastSleep), emptyMap(), 8.0)
        assertEquals(need(20.0).toString(), need(35.0).toString())
        assertNotEquals(need(20.0).toString(), need(20.0, lastSleep = 300.0).toString())
        // A first sync in the morning scores a day with no row yet: it gets its own need, not the fallback.
        assertEquals(WhoopSleepModel.tonight(history(35.0, 450.0)).needMin / 60.0, need(35.0).at("2026-06-04"), 1e-9)
        assertEquals(8.0, need(35.0).at("2026-01-01"), 1e-9)
    }

    @Test fun consistencyComparesTheNightWithTheFourBeforeIt_andIgnoresNaps() {
        val day0 = 1780272000L // 2026-06-01 00:00 UTC
        fun s(day: Int, fromMin: Int, toMin: Int) =
            SleepSession(deviceId = "w", startTs = day0 + day * 86_400L + fromMin * 60L, endTs = day0 + day * 86_400L + toMin * 60L)
        fun score(sleeps: List<SleepSession>) = WhoopSleepModel.consistencyByDay(sleeps, 0L, null)
        val same = (0..4).map { s(it, 60, 540) }
        assertEquals(-1.113 + 2.011, score(same).getValue("2026-06-05"), 1e-9)
        // Two hours later than the other four: 240 of 1440 minutes differ from each of them.
        val late = same.dropLast(1) + s(4, 180, 660)
        assertEquals(-1.113 + 2.011 * (1 - 240.0 / 1440), score(late).getValue("2026-06-05"), 1e-9)
        // The 0% bug: an afternoon nap is not a bedtime.
        assertEquals(score(same), score(same + s(3, 17 * 60, 18 * 60)))
        assertEquals(setOf("2026-06-03", "2026-06-04", "2026-06-05"), score(same).keys)
    }

    @Test fun napMinutesMatchTheSleepTab() {
        val tz = java.util.TimeZone.getDefault().getOffset(1780387200000L) / 1000L
        fun s(start: Long, min: Int, kind: String) = SleepSession(
            deviceId = "w", startTs = start, endTs = start + min * 60L,
            stagesJSON = """[{"start":$start,"end":${start + min * 60L},"stage":"$kind"}]""")
        val day = 1780358400L - tz // 2026-06-02 00:00 local
        val sleeps = listOf(s(day, 420, "light"), s(day + 14 * 3600, 45, "light"))
        val naps = WhoopSleepModel.napMinutesByDay(sleeps, tz, null)
        assertEquals(mapOf("2026-06-02" to 45.0), naps)
        assertEquals(com.noop.ui.napSleepMinutesByDay(sleeps), naps)
    }

    @Test fun surfacesThatHoldOnlyTheDaysCountTheStoredNaps() {
        val days = listOf(d("2026-06-01", 440.0, 48.0), d("2026-06-02", 390.0, 40.0)).map { it.copy(efficiency = 0.9, recovery = 50.0) }
        val naps = mapOf("2026-06-01" to 90.0, "2026-06-02" to 30.0)
        val without = WhoopSleepModel.rest(days[1], days)!!
        val want = WhoopSleepModel.rest(days[1], days, naps)!!
        assertNotEquals(without, want, 3.0)
        WhoopSleepModel.storedNapMinutes = naps
        try {
            assertEquals(want, WhoopSleepModel.rest(days[1], days)!!, 1e-9)
            assertEquals(WhoopSleepModel.run(days, naps), WhoopSleepModel.run(days))
            assertEquals(WhoopSleepModel.tonight(days, naps).needMin, com.noop.ui.debtNeedMin(days), 1e-9)
            val widget = com.noop.ble.NotifyDayStateCache { null }.resolve(days, "2026-06-02", "2026-06-02", false).widgetRest
            assertEquals(Math.round(want).toInt(), widget)
        } finally {
            WhoopSleepModel.storedNapMinutes = emptyMap()
        }
    }

    @Test fun everyRestSurfaceUsesTheNightsOwnNeed() {
        val days = listOf(d("2026-06-01", 204.0, 60.0), d("2026-06-02", 440.0, 30.0)).map { it.copy(efficiency = 0.9, recovery = 50.0) }
        val want = RestScorer.restFromDaily(days[1], sleepNeedHours = WhoopSleepModel.run(days)["2026-06-02"]!!.needMin / 60.0)!!
        assertNotEquals(RestScorer.restFromDaily(days[1])!!, want, 5.0)
        assertEquals(want, WhoopSleepModel.rest(days[1], days)!!, 1e-9)
        val points = com.noop.ui.buildSleepMetricPoints(days, "performance").toMap()
        assertEquals(want, points["2026-06-02"]!!, 1e-9)
        val widget = com.noop.ble.NotifyDayStateCache { null }.resolve(days, "2026-06-02", "2026-06-02", false).widgetRest
        assertEquals(Math.round(want).toInt(), widget)
        val base = BaselineState(50.0, 6.0, 14, 0, BaselineStatus.TRUSTED)
        val scored = days[1].copy(avgHrv = 50.0, restingHr = 55)
        val need = WhoopSleepModel.NeedHours(days, emptyMap(), 8.0)
        fun charge(n: WhoopSleepModel.NeedHours?) =
            IntelligenceEngine.recomputeRecoveryDaily(scored, null, ProfileBaselines(hrv = base), n).recovery!!
        assertEquals(RecoveryScorer.recovery(hrv = 50.0, rhr = 55.0, resp = null, hrvBaseline = base, rhrBaseline = null,
            respBaseline = null, sleepPerf = want / 100.0, skinTempDev = null)!!, charge(need), 1e-9)
        assertNotEquals(charge(null), charge(need), 0.1)
    }
}
