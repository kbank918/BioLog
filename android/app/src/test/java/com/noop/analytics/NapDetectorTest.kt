package com.noop.analytics

import com.noop.data.GravitySample
import com.noop.data.HrSample
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class NapDetectorTest {
    private val day = 1_749_513_600L            // a UTC midnight
    private fun at(h: Int, m: Int = 0) = day + h * 3_600L + m * 60L

    /** A waking day (75 bpm, moving wrist), still and at [bpm] inside each of [quiet]. Data stops at [until]. */
    private fun naps(
        vararg quiet: Pair<Long, Long>,
        bpm: Int = 55,
        until: Long = at(24),
        recorded: List<Pair<Long, Long>> = emptyList(),
    ): List<Pair<Long, Long>> {
        val ts = at(8) until until
        fun still(t: Long) = quiet.any { (s, e) -> t in s until e }
        return NapDetector.find(
            day,
            hr = ts.step(5).map { HrSample("t", it, if (still(it)) bpm else 75) },
            gravity = ts.map { GravitySample("t", it, if (!still(it) && it % 2 == 0L) 0.5 else 0.0, 0.0, 1.0) },
            restingHr = 52.0, recorded = recorded,
        )
    }

    private fun minutes(n: Pair<Long, Long>) = (n.second - n.first) / 60

    @Test fun findsAnAfternoonNapAndJoinsAShortStir() {
        val found = naps(at(17) to at(17, 40), at(17, 45) to at(18, 15))
        assertEquals(1, found.size)
        assertTrue("about 75 minutes, was ${minutes(found[0])}", minutes(found[0]) in 68..75)
    }

    @Test fun ignoresShortWarmMorningAndUnfinishedRests() {
        assertTrue("15 minutes", naps(at(14) to at(14, 15)).isEmpty())
        assertTrue("still but awake", naps(at(14) to at(15), bpm = 66).isEmpty())
        assertTrue("before the daytime band", naps(at(9) to at(10)).isEmpty())
        assertTrue("still going", naps(at(14) to at(15), until = at(14, 40)).isEmpty())
        assertTrue("the start of the night", naps(at(19, 30) to at(24)).isEmpty())
    }

    /** Without an imported baseline the mean of the night stands in for it, not its calmest five minutes. */
    @Test fun aNewUsersNapIsMeasuredAgainstTheMeanOfTheNight() {
        val ts = at(-2) until at(22)
        fun night(t: Long) = t in at(-1) until at(7)
        fun nap(t: Long) = t in at(14) until at(14, 40)
        val gravity = ts.map { GravitySample("t", it, if (!night(it) && !nap(it) && it % 2 == 0L) 0.5 else 0.0, 0.0, 1.0) }
        fun sleeps(napBpm: Int) = AnalyticsEngine.analyzeDay(
            day = AnalyticsEngine.dayString(day, 0L),
            hr = ts.step(5).map { HrSample("t", it, when {
                nap(it) -> napBpm
                !night(it) -> 90
                it in at(3) until at(3, 10) -> 50
                else -> 57
            }) },
            gravity = gravity, profile = UserProfile(),
        ).sleepSessions
        assertEquals("the night and the nap", 2, sleeps(62).size)
        assertEquals("awake and still: the night only", 1, sleeps(75).size)
    }

    @Test fun leavesRecordedSleepAlone() {
        assertTrue(naps(at(14) to at(15), recorded = listOf(at(14, 10) to at(15, 50))).isEmpty())
        assertTrue("within an hour of a sleep", naps(at(12) to at(12, 40), recorded = listOf(at(3) to at(11, 30))).isEmpty())
        assertEquals(1, naps(at(14) to at(15), recorded = listOf(at(0) to at(7))).size)
    }
}
