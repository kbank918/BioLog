package com.noop.ui

import com.noop.analytics.TrainingLoadEngine
import com.noop.data.DailyMetric
import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TrainingLoadsTest {
    private val start = LocalDate.parse("2026-11-01")
    private fun day(i: Int, strain: Double?) =
        DailyMetric(deviceId = "my-whoop", day = start.plusDays(i.toLong()).toString(), strain = strain)

    @Test fun todaysEmptyStrainDoesNotResetTheCount() {
        val days = (0 until 48).map { day(it, 40.0) } + day(48, null)
        val raw = days.map { TrainingLoadEngine.DailyLoad(it.day, it.strain) }
        assertEquals(0, TrainingLoadEngine.evaluate(raw).contiguousDays)
        val (loads, estimated) = trainingLoads(days)
        assertEquals(48, TrainingLoadEngine.evaluate(loads).contiguousDays)
        assertTrue(estimated.isEmpty())
    }

    @Test fun shortHoleBetweenImportAndStrapIsEstimated() {
        val (loads, estimated) = trainingLoads((0 until 20).map { day(it, 40.0) } + day(23, 60.0))
        assertEquals(listOf(20, 21, 22).map { day(it, null).day }, estimated)
        assertEquals(24, TrainingLoadEngine.evaluate(loads).contiguousDays)
        assertEquals(40.0, loads[21].load!!, 1e-9)
    }

    @Test fun longHoleStartsANewRun() {
        val (loads, estimated) = trainingLoads((0 until 20).map { day(it, 40.0) } + day(28, 60.0))
        assertTrue(estimated.isEmpty())
        assertEquals(1, TrainingLoadEngine.evaluate(loads).contiguousDays)
    }

    @Test fun lastStrainDayIsBeforeToday() {
        val days = listOf(day(0, 40.0), day(1, null), day(2, 50.0))
        assertEquals(day(0, 40.0), lastStrainDay(days, day(2, null).day))
        assertNull(lastStrainDay(days, day(0, null).day))
    }
}
