package com.noop.analytics

import com.noop.data.GravitySample
import com.noop.data.HrSample
import kotlin.math.sqrt

/**
 * Daytime naps the sleep detector leaves out (it needs 90 minutes in the daytime): a stretch where the wrist
 * stays still AND the heart rate stays close to resting. Found again on every scoring pass, like a night, so
 * a nap grows with its data and one the user deletes stays deleted (its tombstone).
 *
 * shortcut: thresholds checked on a few days of one wearer only; lying very still
 * awake for 20 minutes with a resting-level heart rate still reads as a nap. Re-check after a few weeks of naps.
 */
object NapDetector {
    const val MIN_NAP_MIN = 20

    /** The five-minute mean heart rate may sit this far (bpm) above resting. */
    const val HR_ABOVE_RESTING = 8

    /** The five-minute mean wrist movement (g) that still reads as lying still. */
    const val STILL_G = 0.08

    /** A stir or a data hole up to this long (minutes) stays inside the nap. */
    const val JOIN_GAP_MIN = 10

    private const val DAY_MIN = 1_440

    /**
     * The naps of the day that starts at [dayStart] (unix seconds, local midnight), as start/end pairs.
     *
     * Only a nap that BEGAN in the detector's daytime band, has ENDED (awake for longer than [JOIN_GAP_MIN],
     * so neither half a nap nor the start of the night is reported), and sits at least
     * [SleepStageTotals.GAP_BRIDGE_MAX_MIN] from every [recorded] sleep, which it would otherwise be joined to.
     * [gravity] must be in time order.
     */
    fun find(
        dayStart: Long,
        hr: List<HrSample>,
        gravity: List<GravitySample>,
        restingHr: Double,
        recorded: List<Pair<Long, Long>>,
    ): List<Pair<Long, Long>> {
        val bpm = MinuteMeans(dayStart)
        for (s in hr) bpm.add(s.ts, s.bpm.toDouble())
        val moved = MinuteMeans(dayStart)
        for (i in 1 until gravity.size) {
            val a = gravity[i - 1]
            val b = gravity[i]
            if (b.ts - a.ts > 5) continue   // across a hole the change says nothing about movement
            val x = b.x - a.x
            val y = b.y - a.y
            val z = b.z - a.z
            moved.add(b.ts, sqrt(x * x + y * y + z * z))
        }
        val asleep = BooleanArray(DAY_MIN) { m ->
            val h = bpm.around(m)
            val g = moved.around(m)
            h != null && g != null && h <= restingHr + HR_ABOVE_RESTING && g <= STILL_G
        }
        val newest = bpm.lastMinute()
        val margin = SleepStageTotals.GAP_BRIDGE_MAX_MIN * 60L
        val naps = ArrayList<Pair<Long, Long>>()
        var m = 0
        while (m < DAY_MIN) {
            if (!asleep[m]) { m++; continue }
            var last = m
            var i = m + 1
            while (i < DAY_MIN && i - last <= JOIN_GAP_MIN) {
                if (asleep[i]) last = i
                i++
            }
            val start = dayStart + m * 60L
            val end = dayStart + (last + 1) * 60L
            if (last - m + 1 >= MIN_NAP_MIN &&
                m / 60 in SleepStager.daytimeBandStartHour until SleepStager.daytimeBandEndHour &&
                newest - last > JOIN_GAP_MIN &&
                recorded.none { (s, e) -> start < e + margin && s - margin < end }
            ) naps.add(start to end)
            m = last + 1
        }
        return naps
    }

    /** Per-minute means over one day, read as a centred five-minute mean. */
    private class MinuteMeans(private val dayStart: Long) {
        private val sum = DoubleArray(DAY_MIN)
        private val n = IntArray(DAY_MIN)

        fun add(ts: Long, v: Double) {
            val m = Math.floorDiv(ts - dayStart, 60L)
            if (m in 0 until DAY_MIN) { sum[m.toInt()] += v; n[m.toInt()]++ }
        }

        fun around(m: Int): Double? {
            var total = 0.0
            var minutes = 0
            for (i in maxOf(0, m - 2)..minOf(DAY_MIN - 1, m + 2)) if (n[i] > 0) { total += sum[i] / n[i]; minutes++ }
            return if (minutes == 0) null else total / minutes
        }

        fun lastMinute(): Int = n.indexOfLast { it > 0 }
    }
}
