package com.noop.analytics

import com.noop.data.HrSample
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

    @Test fun `it never passes the top`() = assertTrue(strain(1440 to 190) in 20.0..21.0)
}
