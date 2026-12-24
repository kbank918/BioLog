package com.noop.ui

import com.noop.data.DailyMetric
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Vitals says why HRV and resting HR are blank after a night staged from heart rate alone (#1801), and only then. */
class HrOnlyNoteTest {

    private fun night(day: String, hrOnly: Boolean?, hrv: Double? = null, rhr: Int? = null) =
        DailyMetric(deviceId = "my-whoop", day = day, sleepHrOnly = hrOnly, avgHrv = hrv, restingHr = rhr)

    @Test fun `only a heart-rate-only night with a blank explains itself`() {
        assertTrue(showsHrOnlyNote(listOf(night("2026-09-03", true))))
        assertFalse("it has its vitals", showsHrOnlyNote(listOf(night("2026-09-03", true, hrv = 42.0, rhr = 55))))
        assertFalse("staged normally", showsHrOnlyNote(listOf(night("2026-09-03", false))))
        assertFalse("not known", showsHrOnlyNote(listOf(night("2026-09-03", null))))
        assertFalse(showsHrOnlyNote(emptyList()))
    }

    @Test fun `an older night never explains a newer one`() {
        assertFalse(showsHrOnlyNote(listOf(night("2026-09-02", true), night("2026-09-03", false))))
        assertTrue("today has no night yet", showsHrOnlyNote(listOf(night("2026-09-02", true), night("2026-09-03", null))))
    }
}
