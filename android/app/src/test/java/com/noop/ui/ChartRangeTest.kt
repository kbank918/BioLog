package com.noop.ui

import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDate

/** The Hrs / Day / Week / Month / Year scopes every trend chart shares. */
class ChartRangeTest {

    private val latest = LocalDate.parse("2026-12-23") // a Wednesday

    private fun daily(count: Int, value: (Int) -> Double = { 60.0 + it }): List<VitalReading> =
        (0 until count).map { VitalReading(latest.minusDays((count - 1 - it).toLong()).toString(), value(it), "s$it") }

    @Test fun windowsStartWhereTheirLabelSays() {
        assertEquals("2026-12-17", ChartRange.DAY.start(latest).toString())
        assertEquals("2026-11-02", ChartRange.WEEK.start(latest).toString()) // a Monday, eight weeks incl. this one
        assertEquals("2026-11-24", ChartRange.MONTH.start(latest).toString())
        assertEquals("2026-01-01", ChartRange.YEAR.start(latest).toString())
    }

    @Test fun weekAveragesMondayWeeksAndKeepsThePartialOne() {
        val points = ChartRange.WEEK.points(
            listOf("2026-12-13" to 10.0, "2026-12-14" to 40.0, "2026-12-20" to 60.0, "2026-12-21" to 80.0),
        )
        assertEquals(listOf("2026-12-07" to 10.0, "2026-12-14" to 50.0, "2026-12-21" to 80.0), points)
    }

    @Test fun yearAveragesCalendarMonths() {
        val points = ChartRange.YEAR.points(listOf("2026-10-01" to 1.0, "2026-10-31" to 3.0, "2026-12-01" to 9.0))
        assertEquals(listOf("2026-10-01" to 2.0, "2026-12-01" to 9.0), points)
    }

    @Test fun fullHistoryGivesSevenEightThirtyAndTwelvePoints() {
        val readings = daily(400)
        val counts = ChartRange.entries.drop(1).map { range ->
            range.points(filterVitalReadings(readings, range).map { it.day to it.value }).size
        }
        assertEquals(listOf(7, 8, 30, 12), counts)
    }

    @Test fun aRangeUnlocksOnceItCanDrawALine() {
        assertEquals(emptyList<ChartRange>(), unlockedRanges(daily(1), minPoints = 2))
        assertEquals(listOf(ChartRange.DAY, ChartRange.MONTH), unlockedRanges(daily(3), minPoints = 2))
        assertEquals(listOf(ChartRange.DAY, ChartRange.WEEK, ChartRange.MONTH), unlockedRanges(daily(10), minPoints = 2))
        assertEquals(ChartRange.entries.drop(1), unlockedRanges(daily(40), minPoints = 2))
    }

    /** Two readings two months apart: only Year can join them, and Hrs is never unlocked from daily data. */
    @Test fun sparseHistoryUnlocksOnlyWhatItCanDraw() {
        val sparse = listOf(VitalReading("2026-10-05", 60.0, "a"), VitalReading("2026-12-23", 61.0, "b"))
        assertEquals(listOf(ChartRange.YEAR), unlockedRanges(sparse, minPoints = 2))
    }

    @Test fun windowFollowsTheNewestReadingAndSkipsBadDays() {
        val readings = listOf(
            VitalReading("bad-day", 55.0, "unknown"),
            VitalReading("2026-12-16", 56.0, "before"),
            VitalReading("2026-12-17", 57.0, "first"),
            VitalReading("2026-12-23", 59.0, "last"),
        )
        assertEquals(readings.takeLast(2), filterVitalReadings(readings, ChartRange.DAY))
        assertEquals(emptyList<VitalReading>(), filterVitalReadings(emptyList(), ChartRange.YEAR))
    }
}
