package com.noop.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class VerdictTest {
    @Test
    fun `sleep colour agrees with the word beside it`() {
        for (score in 0..100) {
            val expected = when (sleepScoreWord(score.toDouble())) {
                "Poor" -> Verdict.BAD
                "Fair" -> Verdict.WATCH
                else -> Verdict.GOOD
            }
            assertEquals("score $score", expected, sleepVerdict(score.toDouble()))
        }
        assertNull(sleepVerdict(null))
    }

    @Test
    fun `strain is good in its target, careful above it, and not judged below it`() {
        fun stored(whoop: Double) = whoop / 21.0 * 100.0
        // A recovery of 50 asks for 10 to 14.
        assertNull(strainVerdict(stored(6.0), 50.0))
        assertEquals(Verdict.GOOD, strainVerdict(stored(12.0), 50.0))
        assertEquals(Verdict.WATCH, strainVerdict(stored(17.0), 50.0))
        assertNull("no recovery, so no target", strainVerdict(stored(17.0), null))
        assertNull(strainVerdict(null, 50.0))
    }

    @Test
    fun `stress and ages`() {
        assertEquals(listOf(Verdict.GOOD, Verdict.WATCH, Verdict.BAD), listOf(0.9, 1.0, 2.0).map { stressVerdict(it) })
        assertEquals(Verdict.GOOD, fitnessAgeVerdict(24.0, 25))
        assertEquals(Verdict.WATCH, fitnessAgeVerdict(27.0, 25))
        assertNull("no age in the profile", fitnessAgeVerdict(27.0, 0))
        assertEquals(Verdict.GOOD, vitalityVerdict(57.0))
        assertEquals(Verdict.WATCH, vitalityVerdict(44.0))
    }

    @Test
    fun `only the verdict tokens are green, yellow or red`() {
        for (t in listOf(LightTokens, DarkTokens)) {
            val neutral = listOf(
                t.accent, t.accentHover, t.gold, t.metricCyan, t.metricPurple, t.metricAmber, t.metricRose,
                t.chargeColor, t.effortColor, t.restColor, t.stressColor, t.sleepAwake, t.sleepLight, t.sleepREM,
                t.sleepDeep, t.zone1, t.zone2, t.zone3, t.zone4, t.zone5,
            )
            // Blue is the strongest channel in every blue and in the slate grey, and never in the verdict colours.
            neutral.forEach { assertEquals("$it", it.blue, maxOf(it.red, it.green, it.blue)) }
        }
    }
}
