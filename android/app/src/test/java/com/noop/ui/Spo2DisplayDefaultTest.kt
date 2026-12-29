package com.noop.ui

import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

/** The Settings switch reads the getter, the SpO₂ tile reads the flow: they must agree, also before the first tap. */
@RunWith(RobolectricTestRunner::class)
class Spo2DisplayDefaultTest {
    private val context = RuntimeEnvironment.getApplication()

    private fun tileSeesOn() = runBlocking { NoopPrefs.spo2CandidateDisplayFlow(context).first() }

    @Test fun switchAndTileAgree() {
        NoopPrefs.of(context).edit().remove(NoopPrefs.KEY_SPO2_CANDIDATE_DISPLAY).commit()
        assertEquals("never touched", NoopPrefs.spo2CandidateDisplay(context), tileSeesOn())
        for (on in listOf(false, true)) {
            NoopPrefs.setSpo2CandidateDisplay(context, on)
            assertEquals(on, tileSeesOn())
        }
    }
}
