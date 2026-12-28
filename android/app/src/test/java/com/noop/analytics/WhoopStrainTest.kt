package com.noop.analytics

import com.noop.data.HrSample
import com.noop.data.WorkoutRow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** [StrainScorer.Method.WHOOP] on the 0-21 scale, for a resting heart rate of 50 and a maximum of 190. */
class WhoopStrainTest {

    private fun minutes(vararg parts: Pair<Int, Int>): List<HrSample> {
        var ts = 1_800_000_000L
        return parts.flatMap { (min, bpm) -> List(min * 60) { HrSample("s", ts++, bpm) } }
    }

    private fun strain(vararg parts: Pair<Int, Int>, method: StrainScorer.Method = StrainScorer.Method.WHOOP) =
        StrainScorer.strain(minutes(*parts), maxHR = 190.0, restingHR = 50.0, method = method)!! * 21 / 100

    @Test fun `a brisk walk counts, where the zone recipe saw nothing`() {
        assertEquals(0.0, strain(30 to 106, method = StrainScorer.Method.EDWARDS), 0.0)
        assertEquals(5.0, strain(30 to 106), 0.3)
    }

    @Test fun `a hard hour lands where WHOOP puts it`() = assertEquals(14.2, strain(60 to 148), 0.5)

    @Test fun `sitting still adds nothing and an activity always lifts the day`() {
        assertEquals(0.0, strain(600 to 65), 0.0)
        val day = strain(600 to 65, 300 to 80)
        assertTrue(strain(600 to 65, 300 to 80, 20 to 110) > day + 1)
    }

    @Test fun `muscle work adds its extra, by its length`() {
        fun extra(sport: String, min: Long) = StrainScorer.activityExtra(sport, min * 60) * 21 / 100
        assertEquals(4.2, extra("Strength Training", 90), 0.01)
        assertEquals(2.1, extra("Weightlifting", 30), 0.01)
        assertEquals(4.3, extra("Yoga", 60), 0.01)
        assertEquals(0.0, extra("Running", 60) + extra("Activity", 60) + extra("Strength Trainer", 60), 0.0)
        assertEquals(30.0, StrainScorer.renamedStrain(50.0, "Weightlifting", "Walking", 3600)!!, 0.01)
        assertEquals(null, StrainScorer.renamedStrain(null, "", "Yoga", 3600))
    }

    @Test fun `a day counts the muscle work in it once and never reads less than it`() {
        val hr = minutes(600 to 65, 60 to 100, 300 to 70)
        val start = hr.first().ts + 600 * 60
        fun activity(sport: String, late: Long = 0) = WorkoutRow("s", start + late, start + 3600 + late, sport, "manual")
        fun day(vararg a: WorkoutRow) =
            StrainScorer.dayStrain(hr, a.toList(), 190.0, 50.0, StrainScorer.Method.WHOOP, "male")!! * 21 / 100
        val plain = day()
        assertEquals(plain, day(activity("Walking")), 0.0)
        val lifted = day(activity("Weightlifting"))
        assertTrue(lifted >= strain(60 to 100) + 4.2 - 0.02)
        assertEquals("the same session from two sources", lifted, day(activity("Weightlifting"), activity("Strength", 60)), 0.0)
        assertEquals("other recipes have no such extra", 0.0, StrainScorer.dayStrain(
            hr, listOf(activity("Yoga")), 190.0, 50.0, StrainScorer.Method.EDWARDS, "male")!!, 0.0)
    }

    @Test fun `it never passes the top`() = assertTrue(strain(1440 to 190) in 20.0..21.0)
}
