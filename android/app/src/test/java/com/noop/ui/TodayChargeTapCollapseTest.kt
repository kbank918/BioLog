package com.noop.ui

import com.noop.R
import com.noop.analytics.ReadinessEngine
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * The one-word readiness read kept on the hero (#205), twin of the Swift TodayView.readinessWord.
 */
class TodayChargeTapCollapseTest {

    @Test
    fun readinessWord_mapsEveryLevel() {
        assertEquals(R.string.today_readiness_push, readinessWord(ReadinessEngine.Level.PRIMED))
        assertEquals(R.string.today_readiness_maintain, readinessWord(ReadinessEngine.Level.BALANCED))
        assertEquals(R.string.today_readiness_rest, readinessWord(ReadinessEngine.Level.STRAINED))
        assertEquals(R.string.today_readiness_rest, readinessWord(ReadinessEngine.Level.RUNDOWN))
    }

    @Test
    fun readinessWord_insufficientHasNoWord() {
        assertNull(readinessWord(ReadinessEngine.Level.INSUFFICIENT))
    }

}
