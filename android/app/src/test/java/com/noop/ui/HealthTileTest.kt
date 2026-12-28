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

    private fun note(v: Vital) = vitalNote(v, day = "2026-12-22")

    @Test fun `an ordinary reading is only its number`() {
        assertNull(note(vital(71.0, VitalBands.Band.IN_RANGE)))
    }

    @Test fun `out of range, estimated and carried readings say so`() {
        assertEquals("Off your baseline", note(vital(40.0, VitalBands.Band.OUT_OF_RANGE)))
        assertEquals("Estimate (unverified)", note(vital(97.0, VitalBands.Band.IN_RANGE, estimate = true)))
        assertEquals("as of 2026-12-20", note(vital(71.0, VitalBands.Band.IN_RANGE, day = "2026-12-20")))
        assertEquals(
            "Off your baseline · as of 2026-12-20",
            note(vital(40.0, VitalBands.Band.OUT_OF_RANGE, day = "2026-12-20")),
        )
    }

    @Test fun `stress names its band once it leaves low`() {
        assertEquals("Low", stressTile(0.6, "Calibrating").note)
        assertEquals("Medium", stressTile(1.8, "Calibrating").note)
        assertEquals("High", stressTile(2.4, "Calibrating").note)
        assertEquals(HealthTile(DashboardCard.STRESS, null, null, "Calibrating"), stressTile(null, "Calibrating"))
    }

    @Test fun `fitness age says how far it is from the wearer's own age`() {
        assertEquals("5 years younger", ageGapNote(25.0, 30))
        assertEquals("1 year older", ageGapNote(31.0, 30))
        assertEquals("About your age", ageGapNote(30.2, 30))
    }

    @Test fun `Today never offers or restores a box that Vitals shows`() {
        assertEquals(3, DashboardCard.defaultSelection.distinct().size)
        assertEquals(emptyList<DashboardCard>(), (DashboardCard.defaultSelection + DashboardCard.hiddenOptions(emptyList())).filter { it.onVitals })
        assertEquals(DashboardCard.defaultSelection, DashboardCardPrefs.decodeEnabled("[\"gone\"]"))
        // A selection saved before the numbers moved to Vitals.
        assertEquals(
            listOf(DashboardCard.STRESS, DashboardCard.STEPS),
            DashboardCardPrefs.decodeEnabled("[\"hrv\",\"restingHr\",\"stress\",\"steps\",\"stress\",\"vitality\"]"),
        )
    }
}
