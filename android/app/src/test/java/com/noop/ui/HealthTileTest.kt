package com.noop.ui

import androidx.compose.ui.graphics.Color
import com.noop.analytics.VitalBands
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The Health monitor's boxes: a plain number when all is ordinary, and one note for what it would hide. */
class HealthTileTest {

    private fun vital(value: Double?, band: VitalBands.Band, day: String = "2026-12-22", estimate: Boolean = false) = Vital(
        key = "hrv", label = "HRV", unit = "ms", value = value, format = { it.toInt().toString() },
        readingDay = day, asOfLabel = "as of $day", missingCaption = "No reading",
        banding = VitalBands.Result(band, VitalBands.Basis.PERSONAL, nights = 20), metricColor = Color.Blue, isEstimate = estimate,
    )

    private fun tile(v: Vital?) = vitalTile(DashboardCard.HRV, v, day = "2026-12-22")

    @Test fun `an ordinary reading is only its number`() {
        assertEquals(HealthTile(DashboardCard.HRV, "71 ms", Verdict.GOOD), tile(vital(71.0, VitalBands.Band.IN_RANGE)))
    }

    @Test fun `out of range, estimated and carried readings say so`() {
        assertEquals("Off your baseline", tile(vital(40.0, VitalBands.Band.OUT_OF_RANGE)).note)
        assertEquals("Estimate (unverified)", tile(vital(97.0, VitalBands.Band.IN_RANGE, estimate = true)).note)
        assertEquals("as of 2026-12-20", tile(vital(71.0, VitalBands.Band.IN_RANGE, day = "2026-12-20")).note)
        assertEquals(
            "Off your baseline · as of 2026-12-20",
            tile(vital(40.0, VitalBands.Band.OUT_OF_RANGE, day = "2026-12-20")).note,
        )
    }

    @Test fun `no reading is a dash with no verdict`() {
        assertEquals(HealthTile(DashboardCard.HRV, null), tile(null))
        assertEquals(HealthTile(DashboardCard.HRV, null), tile(vital(null, VitalBands.Band.NO_DATA)))
    }

    @Test fun `stress names its band once it leaves low`() {
        assertNull(stressTile(0.6, "Calibrating").note)
        assertEquals("Medium", stressTile(1.8, "Calibrating").note)
        assertEquals("High", stressTile(2.4, "Calibrating").note)
        assertEquals(HealthTile(DashboardCard.STRESS, null, null, "Calibrating"), stressTile(null, "Calibrating"))
    }

    @Test fun `a vital that is off gets a box, an ordinary one does not`() {
        val steps = HealthTile(DashboardCard.STEPS, "8,000")
        val hrv = tile(vital(40.0, VitalBands.Band.OUT_OF_RANGE))
        val ok = HealthTile(DashboardCard.RESTING_HR, "52 bpm", Verdict.GOOD)
        assertEquals(listOf(hrv, steps), healthBoxes(listOf(steps), listOf(hrv, ok, HealthTile(DashboardCard.SKIN_TEMP, null))))
        assertEquals("picked already, so not twice", listOf(steps, hrv), healthBoxes(listOf(steps, hrv), listOf(hrv, ok)))
    }

    @Test fun `fitness age says how far it is from the wearer's own age`() {
        assertEquals("5 years younger", ageGapNote(25.0, 30))
        assertEquals("1 year older", ageGapNote(31.0, 30))
        assertEquals("About your age", ageGapNote(30.2, 30))
    }

    @Test fun `the default is one row of what Vitals does not show`() {
        assertEquals(3, DashboardCard.defaultSelection.distinct().size)
        assertEquals(emptyList<DashboardCard>(), DashboardCard.defaultSelection.filter { it in WATCHED_VITALS })
        assertEquals(DashboardCard.defaultSelection, DashboardCardPrefs.decodeEnabled("[\"gone\"]"))
        assertEquals(listOf(DashboardCard.HRV), DashboardCardPrefs.decodeEnabled("[\"hrv\",\"gone\",\"hrv\"]"))
    }
}
