package com.noop.ui

import java.time.DayOfWeek
import java.time.YearMonth
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MonthCalendarTest {

    @Test fun everyMonthFillsWholeWeeksAndKeepsEveryDayUnderItsWeekday() {
        for (first in listOf(DayOfWeek.MONDAY, DayOfWeek.SUNDAY, DayOfWeek.SATURDAY)) {
            for (m in 1..12) {
                val month = YearMonth.of(2028, m)   // a leap year
                val weeks = monthGrid(month, first)
                assertTrue(weeks.all { it.size == 7 })
                assertEquals((1..month.lengthOfMonth()).toList(), weeks.flatten().mapNotNull { it?.dayOfMonth })
                weeks.forEach { week ->
                    week.forEachIndexed { i, d -> if (d != null) assertEquals(first.plus(i.toLong()), d.dayOfWeek) }
                }
            }
        }
    }

    @Test fun arrowsSkipEmptyMonthsAndStopAtTheEnds() {
        val days = listOf("2025-12-30", "2026-03-02", "2026-03-19", "2026-04-01")
        assertEquals("2026-03-19", adjacentMonthDay(days, "2026-04-01", forward = false))
        assertEquals("2025-12-30", adjacentMonthDay(days, "2026-03-02", forward = false))
        assertEquals("2026-03-19", adjacentMonthDay(days, "2025-12-30", forward = true))
        assertNull(adjacentMonthDay(days, "2025-12-30", forward = false))
        assertNull(adjacentMonthDay(days, "2026-04-01", forward = true))
    }

    @Test fun onlyValuesTooWideForACellAreShortened() {
        val whole: (Double) -> String = { it.toInt().toString() }
        assertEquals("999", dayCellValue(999.0, whole))
        assertEquals("12.3k", dayCellValue(12_345.0, whole))
    }
}
