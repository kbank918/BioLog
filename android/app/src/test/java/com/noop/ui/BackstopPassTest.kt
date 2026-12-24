package com.noop.ui

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The background recalculation is a safety net: often while someone looks, rarely with the screen off. */
class BackstopPassTest {
    private val start = 1_000_000L
    private fun due(visible: Boolean, minutesSinceLast: Long) =
        backstopPassDue(visible, lastPassAt = start + 60, startedAt = start, now = start + 60 + minutesSinceLast * 60)

    @Test fun aFreshProcessAlwaysRunsOnce() =
        assertTrue(backstopPassDue(visible = false, lastPassAt = start - 1, startedAt = start, now = start + 1))

    @Test fun onScreenItWaitsFiveMinutes() {
        assertFalse(due(visible = true, minutesSinceLast = 4))
        assertTrue(due(visible = true, minutesSinceLast = 5))
    }

    @Test fun offScreenItWaitsTwoHours() {
        assertFalse(due(visible = false, minutesSinceLast = 119))
        assertTrue(due(visible = false, minutesSinceLast = 120))
    }
}
