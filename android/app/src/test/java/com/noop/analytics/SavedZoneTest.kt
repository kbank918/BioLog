package com.noop.analytics

import com.noop.data.DailyMetric
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Days saved before a flight stay as they were saved. */
class SavedZoneTest {
    private val bangkok = 7 * 3_600L

    private fun d(day: String, slept: Double?, strain: Double = 10.0) =
        DailyMetric(deviceId = "w-biolog", day = day, totalSleepMin = slept, strain = strain, recovery = slept?.let { 50.0 })

    /** At home until Wednesday 2026-07-08, then landed in London the same day. */
    private val landed = SavedZone(bangkok, "2026-07-08").next(0L, "2026-07-08", "2026-07-07", emptySet())

    @Test fun sevenHoursWestKeepsTheSavedDays() {
        val saved = listOf(d("2026-07-06", 400.0), d("2026-07-07", 410.0), d("2026-07-08", 420.0)).associateBy { it.day }
        // In London time Wednesday's night ended on Tuesday, so Tuesday has it and Wednesday has none.
        val fresh = mutableListOf(
            d("2026-07-08", null, strain = 12.0), d("2026-07-07", 420.0), d("2026-07-06", 410.0), d("2026-07-05", 400.0),
        )
        assertEquals("2026-07-08", landed.keepSaved(fresh, saved))
        // Tuesday and Monday are left alone, Sunday had no row yet, Wednesday keeps its night and gets the new strain.
        assertEquals(listOf(saved.getValue("2026-07-08").copy(strain = 12.0), d("2026-07-05", 400.0)), fresh)
    }

    @Test fun daysAfterTheChangeAreWrittenAsUsual() {
        val fresh = mutableListOf(d("2026-07-09", 300.0), d("2026-07-08", 430.0))
        assertNull(landed.keepSaved(fresh, listOf(d("2026-07-09", 400.0), d("2026-07-08", 420.0)).associateBy { it.day }))
        assertEquals(listOf(300.0, 430.0), fresh.map { it.totalSleepMin })
    }

    @Test fun clockChangesAndTheSameZoneKeepNothing() {
        val zone = SavedZone(0L, "2026-10-24")
        for (offset in listOf(0L, 3_600L)) {
            val next = zone.next(offset, "2026-10-25", "2026-10-25", setOf("2026-10-20"))
            assertEquals(SavedZone(offset, "2026-10-25"), next)
            assertFalse(next.keeps("2026-10-24"))
        }
    }

    @Test fun dataFromBeforeTheFlightStillCompletesItsDay() {
        // The strap was last read on Monday: Monday and Tuesday are not finished, Sunday is.
        val zone = SavedZone(bangkok, "2026-07-06").next(0L, "2026-07-08", "2026-07-08", emptySet())
        assertTrue(zone.keeps("2026-07-05"))
        assertFalse(zone.keeps("2026-07-06"))
        assertFalse(zone.keeps("2026-07-07"))
    }

    @Test fun moreFlightsMoveTheLineForwardOnly() {
        // A stop on the way: seen from there the newest data is still Tuesday's, but Tuesday was finished.
        val stop = SavedZone(bangkok, "2026-07-08").next(4 * 3_600L, "2026-07-08", "2026-07-07", emptySet())
        assertEquals("2026-07-08", stop.next(0L, "2026-07-08", "2026-07-07", emptySet()).keepBefore)
        // Two weeks later back home: the days abroad stay as they were scored abroad.
        val home = landed.next(0L, "2026-07-20", "2026-07-20", emptySet()).next(bangkok, "2026-07-21", "2026-07-21", emptySet())
        assertEquals("2026-07-20", home.keepBefore)
        // Far enough west to land on the day before: that day goes on, so it is not kept.
        assertEquals("2026-07-07", SavedZone(bangkok, "2026-07-08").next(-10 * 3_600L, "2026-07-07", null, emptySet()).keepBefore)
    }

    @Test fun anEditedDayIsScoredAgain() {
        val edited = landed.next(0L, "2026-07-09", "2026-07-09", setOf("2026-07-07", "2026-07-09"))
        assertFalse(edited.keeps("2026-07-07"))
        assertTrue(edited.keeps("2026-07-06"))
        // It stays that way in the next pass, and through the stored text.
        val next = edited.next(0L, "2026-07-10", "2026-07-10", emptySet())
        assertEquals(setOf("2026-07-07"), next.editedDays)
        assertEquals(next, SavedZone.parse(next.serialize()))
    }

    @Test fun theStoredTextIsReadBackOrIgnored() {
        assertEquals(landed, SavedZone.parse(landed.serialize()))
        assertNull(SavedZone.parse(null))
        assertNull(SavedZone.parse("x|y"))
    }

    @Test fun theFirstDayAfterTheFlightCountsFromItsOwnNight() {
        val tuesdayNight = 1783440000L // 2026-07-07 16:00 UTC, 23:00 in Bangkok
        val markers = mapOf("w" to mapOf("2026-07-07" to tuesdayNight - 86_400L, "2026-07-08" to tuesdayNight, "2026-07-09" to 1L))
        val boundaries = ArrayList<PhysiologicalSteps.CycleBoundary>()
        val days = LinkedHashMap<String, String>()
        val owners = LinkedHashMap<String, String>()
        PhysiologicalStepCycleEngine.addSavedCycles(boundaries, days, owners, markers, landed.keepBefore)
        assertEquals(listOf(tuesdayNight - 86_400L, tuesdayNight), boundaries.map { it.onset })
        assertEquals(listOf("2026-07-07", "2026-07-08"), boundaries.map { days[it.sleepId] })
        // Without a change of zone nothing is added.
        PhysiologicalStepCycleEngine.addSavedCycles(boundaries, days, owners, mapOf("w" to mapOf("2026-07-06" to 1L)), "")
        assertEquals(2, boundaries.size)
    }
}
