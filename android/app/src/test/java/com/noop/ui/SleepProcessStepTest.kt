package com.noop.ui

import com.noop.ui.SleepProcessStep.ASLEEP
import com.noop.ui.SleepProcessStep.DONE
import com.noop.ui.SleepProcessStep.NOT_FOUND
import com.noop.ui.SleepProcessStep.READING
import com.noop.ui.SleepProcessStep.READY
import com.noop.ui.SleepProcessStep.SCORING
import com.noop.ui.SleepProcessStep.STRAP_NEEDED
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SleepProcessStepTest {
    private val now = 1_800_000_000L
    private val hour = 3600L

    private fun step(
        taps: SleepTaps = SleepTaps(), clock: Int = 7, sleepEnd: Long? = null, linked: Boolean = true,
        reading: Boolean = false, scoring: Boolean = false, lastReadAt: Long? = now - hour,
    ) = sleepProcessStep(taps, now, clock, "2026-12-23", sleepEnd, linked, reading, scoring, lastReadAt)

    @Test
    fun morningOffersToEndTheSleepUntilTheNightIsSettled() {
        assertEquals(READY, step())
        assertEquals(READY, step(sleepEnd = now - 600))
        assertNull(step(sleepEnd = now - 2 * hour))
        assertNull(step(clock = 2))
        assertNull(step(clock = 15))
        assertNull(step(taps = SleepTaps(handledDay = "2026-12-23")))
        assertNull("no strap", step(linked = false, lastReadAt = null))
    }

    @Test
    fun goingToSleepShowsTheSleepInProgressAtAnyHour() {
        assertEquals(ASLEEP, step(SleepTaps(bedAt = now - 3 * hour), clock = 2))
        assertEquals("a forgotten tap runs out", READY, step(SleepTaps(bedAt = now - 20 * hour)))
        val ended = SleepTaps(bedAt = now - 15 * hour, askedAt = now - 7 * hour)
        assertNull("an ended sleep never comes back as in progress", step(ended, sleepEnd = now - 7 * hour))
    }

    @Test
    fun endingASleepWalksFromTheStrapToTheResult() {
        val asked = SleepTaps(bedAt = now - 8 * hour, askedAt = now - 120)
        assertEquals("just tapped", READING, step(asked.copy(askedAt = now - 5)))
        assertEquals(READING, step(asked, reading = true))
        assertEquals(SCORING, step(asked, scoring = true, lastReadAt = now - 10))
        assertEquals(DONE, step(asked, sleepEnd = now - 300, lastReadAt = now - 10))
        assertEquals(NOT_FOUND, step(asked, lastReadAt = now - 10))
        assertEquals("only a sleep before this one", NOT_FOUND, step(asked, sleepEnd = now - 9 * hour, lastReadAt = now - 10))
    }

    @Test
    fun aStrapOutOfReachIsSaidSo() {
        assertEquals(STRAP_NEEDED, step(SleepTaps(askedAt = now - 5), linked = false))
        assertEquals("no answer", STRAP_NEEDED, step(SleepTaps(askedAt = now - 60)))
    }
}
