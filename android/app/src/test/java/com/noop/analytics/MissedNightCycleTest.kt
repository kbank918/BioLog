package com.noop.analytics

import org.junit.Assert.assertEquals
import org.junit.Test

/** A night without a main sleep must not glue its day to the day before it. */
class MissedNightCycleTest {
    /** Monday 2026-06-01 is day 1; UTC. */
    private fun at(day: Int, hours: Double): Long = 1780272000L + (day - 1) * 86_400L + (hours * 3_600).toLong()

    private fun night(day: Int, from: Double, hours: Double) =
        PhysiologicalSteps.SleepBlock(at(day, from), at(day, from + hours))

    /** Each day's cycle as start..end, built from its sleeps the way the engine does it. */
    private fun cycles(sleeps: List<PhysiologicalSteps.SleepBlock>, now: Long, tz: Long = 0L): Map<String, LongRange> {
        val boundaries = ArrayList<PhysiologicalSteps.CycleBoundary>()
        val days = LinkedHashMap<String, String>()
        val owners = LinkedHashMap<String, String>()
        for ((day, blocks) in sleeps.groupBy { AnalyticsEngine.dayString(it.end, tz) }) {
            val onset = PhysiologicalSteps.mainSleepOnset(blocks, tz, null) ?: continue
            boundaries += PhysiologicalSteps.CycleBoundary("$onset", onset)
            days["$onset"] = day
            owners["$onset"] = "strap"
        }
        PhysiologicalStepCycleEngine.addMissedNights(boundaries, days, owners, now, tz)
        return PhysiologicalSteps.cycleWindows(boundaries, now)
            .filter { it.sleepId in owners }
            .associate { days.getValue(it.sleepId) to it.onset..it.endExclusive }
    }

    @Test fun aMissedNightInTheMiddleGetsItsOwnDay() {
        assertEquals(
            mapOf(
                "2026-06-02" to at(1, 23.0)..at(3, 0.0),
                "2026-06-03" to at(3, 0.0)..at(3, 23.0),
                "2026-06-04" to at(3, 23.0)..at(4, 20.0),
            ),
            cycles(listOf(night(1, 23.0, 8.0), night(3, 23.0, 8.0)), now = at(4, 20.0)),
        )
    }

    @Test fun aNightThatStartsAfterMidnightKeepsItsOwnDay() {
        assertEquals(
            mapOf(
                "2026-06-02" to at(2, 5.0)..at(3, 0.0),
                "2026-06-03" to at(3, 0.0)..at(4, 5.0),
                "2026-06-04" to at(4, 5.0)..at(4, 20.0),
            ),
            cycles(listOf(night(2, 5.0, 8.0), night(4, 5.0, 8.0)), now = at(4, 20.0)),
        )
    }

    @Test fun aLateSleeperAndAFlightEastKeepTheDayWithoutANight() {
        // Asleep from 06:30 to 14:00: the day after has its midnight only ten hours later.
        val late = cycles(listOf(night(2, 6.5, 7.5), night(4, 6.5, 7.5)), now = at(4, 20.0))
        assertEquals(at(3, 0.0)..at(4, 6.5), late["2026-06-03"])
        // Last night in London, none on the plane, to bed at 22:00 in Bangkok: 39.5 hours, but two days.
        val east = cycles(listOf(night(2, 23.5, 8.0), night(4, 15.0, 8.0)), now = at(5, 6.0), tz = 7 * 3_600L)
        assertEquals(at(3, 17.0)..at(4, 15.0), east["2026-06-04"])
    }

    @Test fun twoMissedNightsAtTheEndGiveTwoDays_andTheNewDayStartsAtFour() {
        val lastNight = listOf(night(1, 23.0, 8.0))
        assertEquals(setOf("2026-06-02"), cycles(lastNight, now = at(3, 14.0)).keys) // 39 h: still open
        val beforeFour = cycles(lastNight, now = at(4, 3.0))
        assertEquals(setOf("2026-06-02", "2026-06-03"), beforeFour.keys)
        assertEquals(at(3, 0.0)..at(4, 3.0), beforeFour["2026-06-03"])
        val got = cycles(lastNight, now = at(4, 10.0))
        assertEquals(at(3, 0.0)..at(4, 0.0), got["2026-06-03"])
        assertEquals(at(4, 0.0)..at(4, 10.0), got["2026-06-04"])
    }

    @Test fun aNormalWeekIsUntouched() {
        val week = (1..7).map { night(it, if (it % 2 == 0) 22.0 else 25.5, 8.0) }
        val now = at(8, 21.0)
        val got = cycles(week, now)
        assertEquals((2..8).map { "2026-06-0$it" }, got.keys.toList())
        assertEquals(week.map { it.onset }, got.values.map { it.first })
        assertEquals(week.drop(1).map { it.onset } + now, got.values.map { it.last })
    }

    @Test fun aDayWithOnlyANapOrAShortNightStillGetsItsOwnDay() {
        for (extra in listOf(night(3, 14.0, 1.0), night(3, 2.0, 2.5))) {
            val got = cycles(listOf(night(1, 23.0, 8.0), extra, night(3, 23.0, 8.0)), now = at(4, 20.0))
            assertEquals(at(3, 0.0)..at(3, 23.0), got["2026-06-03"])
        }
    }

    @Test fun aClockChangeAndAnotherTimeZoneKeepTheDays() {
        // One offset per pass: after the clocks go back, a 23:00 from before the change reads as 22:00.
        val autumn = cycles(listOf(night(1, 22.0, 8.0), night(3, 23.0, 8.0)), now = at(4, 20.0))
        assertEquals(listOf("2026-06-02", "2026-06-03", "2026-06-04"), autumn.keys.toList())
        // Seven hours east of UTC the added midnight is the local one, 17:00 UTC.
        val east = cycles(listOf(night(1, 16.0, 8.0), night(3, 16.0, 8.0)), now = at(4, 10.0), tz = 7 * 3_600L)
        assertEquals(at(2, 17.0)..at(3, 16.0), east["2026-06-03"])
    }
}
