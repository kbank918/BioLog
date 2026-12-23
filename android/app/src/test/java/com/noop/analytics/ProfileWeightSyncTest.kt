package com.noop.analytics

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The resolver both the profile weight sync and the Today Weight tile read. */
class ProfileWeightSyncTest {

    @Test
    fun newest_picksTheLatestDay_notTheLastListed() {
        val readings = listOf(
            WeightReading("2026-09-20", 73.0),
            WeightReading("2026-09-25", 72.4),
            WeightReading("2026-09-22", 72.9),
        )
        assertEquals(WeightReading("2026-09-25", 72.4), ProfileWeightSync.newest(readings))
    }

    @Test
    fun newest_nullWhenThereIsNoReading() {
        assertNull(ProfileWeightSync.newest(emptyList()))
    }
}
