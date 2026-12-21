package com.noop.ui

import com.noop.R
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test

/** The bands, target and energy words the Today hero and its insight read from. */
class TodayInsightTest {

    @Test
    fun recoveryBandsSwitchAt34And67() {
        assertEquals(listOf(0, 0, 1, 1, 2, 2), listOf(0.0, 33.9, 34.0, 66.9, 67.0, 100.0).map(::recoveryBand))
    }

    @Test
    fun strainIsComparedOnTheZeroToTwentyOneScale() {
        val band = OptimalStrainRange(10, 14)
        // Stored strain is 0–100, so 10 of 21 is 47.6.
        assertEquals(listOf(-1, 0, 0, 1), listOf(40.0, 48.0, 66.0, 70.0).map { strainVsTarget(it, band) })
    }

    @Test
    fun targetLabelsFollowTheChosenScale() {
        val band = OptimalStrainRange(14, 18)
        assertArrayEquals(arrayOf<Any>("14", "18"), strainBandLabels(band, EffortScale.WHOOP))
        assertArrayEquals(arrayOf<Any>("67", "86"), strainBandLabels(band, EffortScale.HUNDRED))
    }

    @Test
    fun everyEnergyStepHasAWord() {
        assertEquals(R.string.checkin_energy_drained, energyWordRes(1))
        assertEquals(R.string.checkin_energy_okay, energyWordRes(5))
        assertEquals(R.string.checkin_energy_good, energyWordRes(7))
        assertEquals(R.string.checkin_energy_great, energyWordRes(10))
        assertEquals(5, (1..10).map(::energyWordRes).distinct().size)
    }
}
