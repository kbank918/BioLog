package com.noop.ui

import com.noop.data.DailyMetric
import com.noop.data.HrBucket
import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ScoreSlotsTest {
    private val latest = LocalDate.parse("2026-12-23") // a Wednesday

    private fun day(day: String, recovery: Double? = null, strain: Double? = null) =
        DailyMetric(deviceId = "x", day = day, recovery = recovery, strain = strain)

    @Test fun aDayWithoutOneScoreKeepsItsPlace_andEmptyEndsAreLeftOff() {
        val slots = scoreSlots(
            ChartRange.DAY, latest,
            listOf(day("2026-12-10", 10.0), day("2026-12-19", 84.0, 29.0), day("2026-12-21", 88.0), day("2026-12-22", 91.0, 52.0), day("2026-12-23")),
            mapOf("2026-12-22" to 92.0, "2026-12-10" to 50.0),
        )
        assertEquals(listOf("2026-12-19", "2026-12-20", "2026-12-21", "2026-12-22"), slots.map { it.day })
        assertEquals(ScoreSlot("2026-12-20", null, null, null), slots[1])
        assertEquals(ScoreSlot("2026-12-21", 88.0, null, null), slots[2])
        assertEquals(ScoreSlot("2026-12-22", 91.0, 92.0, 52.0), slots[3])
    }

    @Test fun weeksAndMonthsAreAveraged() {
        val days = listOf(day("2026-12-07", 40.0), day("2026-12-13", 60.0), day("2026-12-22", 91.0))
        assertEquals(
            listOf("2026-12-07" to 50.0, "2026-12-14" to null, "2026-12-21" to 91.0),
            scoreSlots(ChartRange.WEEK, latest, days, emptyMap()).map { it.day to it.recovery },
        )
        assertEquals(listOf("2026-12-01"), scoreSlots(ChartRange.YEAR, latest, days, emptyMap()).map { it.day })
    }

    @Test fun aMinuteTheStrapMissedHasNoHeartRate() {
        fun minute(ts: Long, bpm: Double) = HrBucket(bucket = ts, avgBpm = bpm, minBpm = bpm, maxBpm = bpm)
        val hr = listOf(minute(600, 50.4), minute(660, 52.0), minute(900, 61.0))
        assertEquals(50, heartRateAt(hr, 659))
        assertEquals(52, heartRateAt(hr, 660))
        assertNull(heartRateAt(hr, 720))
        assertNull(heartRateAt(hr, 599))
        assertEquals(61, heartRateAt(hr, 930))
    }
}
