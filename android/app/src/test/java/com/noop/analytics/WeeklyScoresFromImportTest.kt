package com.noop.analytics

import com.noop.data.DailyMetric
import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Imported WHOOP days are enough for the weekly scores; the strap does not have to record first. */
class WeeklyScoresFromImportTest {
    private val profile = UserProfile(weightKg = 70.0, heightCm = 175.0, age = 30.0, sex = "male")
    private val saturday = LocalDate.parse("2026-12-19")

    private fun day(date: LocalDate, rhr: Int? = 53, hrv: Double? = 90.0, sleep: Double? = 460.0) =
        DailyMetric(deviceId = "my-whoop", day = date.toString(), restingHr = rhr, avgHrv = hrv,
            totalSleepMin = sleep, efficiency = 0.95, strain = 45.0)

    private val imported = (0L until 28L).map { day(saturday.minusDays(28 - it)) }   // four full weeks

    @Test fun importedDaysAloneGiveVitality() {
        val rows = IntelligenceEngine.vitalityRows(
            IntelligenceEngine.weeklyGateDays(stored = imported, fresh = emptyList()), profile, "x-biolog", "2026-12-19")
        assertEquals(listOf("vitality", "body_age"), rows.map { it.key })
    }

    @Test fun halfScoredStrapDayKeepsTheImportedValues() {
        val last = imported.last()
        val gate = IntelligenceEngine.weeklyGateDays(
            stored = imported, fresh = listOf(DailyMetric(deviceId = "strap", day = last.day, strain = 10.0, avgHrv = 70.0)))
        assertEquals(7, gate.size)
        assertEquals(53, gate.last().restingHr)
        assertEquals(460.0, gate.last().totalSleepMin!!, 0.0)
        assertEquals(70.0, gate.last().avgHrv!!, 0.0)
    }

    @Test fun everyFinishedWeekGetsItsOwnPoint() {
        val thisWeek = listOf(day(saturday), day(saturday.plusDays(1)))
        val (rows, methods) = IntelligenceEngine.weeklyHistoryRows(imported + thisWeek, profile, "x-biolog", "2026-12-22")
        val weeks = listOf("2026-11-21", "2026-11-28", "2026-12-05", "2026-12-12")
        for (key in listOf("vitality", "body_age", "fitness_age", "vo2max_est")) {
            assertEquals(key, weeks, rows.filter { it.key == key }.map { it.day })
        }
        assertEquals(weeks, methods.map { it.day })
    }

    @Test fun aWeekWithTooLittleDataGetsNoPoint() {
        val sparse = listOf(day(saturday.minusDays(7), hrv = null, sleep = null))
        assertTrue(IntelligenceEngine.weeklyHistoryRows(sparse, profile, "x-biolog", "2026-12-22").first.isEmpty())
    }

    @Test fun todaysFirstStepsAreNotADaysTotal() {
        val days = listOf(day(saturday).copy(steps = 8_000), day(saturday.plusDays(1)).copy(steps = 10_000),
            day(saturday.plusDays(2)).copy(steps = 400))
        assertEquals(9_000.0, IntelligenceEngine.finishedDaySteps(days, today = "2026-12-21")!!, 0.0)
        assertEquals(null, IntelligenceEngine.finishedDaySteps(days.takeLast(1), today = "2026-12-21"))
    }
}
