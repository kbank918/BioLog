package com.noop.analytics

import com.noop.data.GravitySample
import com.noop.data.HrSample
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.sqrt

/**
 * One point of a day's stress curve: the hour that starts at [ts] (unix seconds).
 *
 * [level] is on the stored 0-3 scale (people see it as 1-10, see `StressTrace.shown`), null only when the hour
 * has too little heart rate. [asleep] and [moving] say what the wearer was doing, because sleep lowers heart rate
 * and exertion raises it on their own: the chart shades those hours, it does not hide them.
 */
data class StressPoint(
    val ts: Long,
    val level: Double?,
    val moving: Boolean = false,
    val asleep: Boolean = false,
)

/**
 * Stress hour by hour: the mean heart rate of each hour against the wearer's OWN usual awake hour.
 *
 * Heart rate only. Awake R-R off the wrist loses too many beats to movement and talking to say anything about
 * HRV, so it stays out until it is shown to help. The 0-3 curve is the daily score's: 1.5 is usual, 2 is high.
 *
 * No longer the twin of `StrandAnalytics/DaytimeStress.swift`, which scores 06:00-22:00 against the day's own
 * calm hours. A wearer who sleeps until noon had sleep taken as calm there, so every awake hour read high.
 *
 * APPROXIMATE and non-clinical.
 */
object DaytimeStress {

    /** Minimum awake HR samples in an hour before its mean is trusted (~5 min at 1 Hz). */
    const val minHourHrSamples: Int = 300
    /** The scored unit, in seconds. */
    const val bucketSeconds: Long = 3_600L
    /** The drawn curve re-reads that hour every half hour, so it moves smoothly without thinner data. */
    const val timelineStepSeconds: Long = 1_800L
    /** Band floor for "high" on the 0-3 scale (matches StressBand.High). */
    const val highBandFloor: Double = 2.0
    /** An hour with at least this share of its awake records above the walking floor is marked as movement. */
    const val activityMaskFraction: Double = 0.30
    /** The one hour after exertion is marked too, while its mean HR is still this far (bpm) above usual. */
    const val postActivityShadowBpm: Double = 8.0
    /** Awake hours of earlier days needed before today stops counting towards "usual" (about three days). */
    const val minUsualHours: Int = 36
    /** Floor for the hour-to-hour spread (bpm), so a very even week does not turn small moves into high stress. */
    const val minSpreadBpm: Double = 5.0

    /** [hours] do not overlap, so they can be counted. [timeline] is the same day every half hour, for drawing. */
    data class Result(val hours: List<StressPoint>, val timeline: List<StressPoint>) {
        val scored: List<StressPoint> get() = hours.filter { it.level != null }

        companion object {
            val EMPTY = Result(emptyList(), emptyList())
        }
    }

    /**
     * @param hr the day's heart rate, any order.
     * @param gravity the day's wrist accelerometer. Empty means nothing is marked as movement.
     * @param sleep the wearer's sleeps as inclusive unix-second ranges. Overlaps are fine.
     * @param workouts the wearer's recorded activities, the same way: exertion even when the wrist is still.
     * @param earlierHours mean heart rate of each awake hour on the days before this one.
     * @param tzOffsetSeconds seconds east of UTC, so hours start on the local clock.
     */
    fun analyze(
        hr: List<HrSample>,
        gravity: List<GravitySample> = emptyList(),
        sleep: List<LongRange> = emptyList(),
        workouts: List<LongRange> = emptyList(),
        earlierHours: List<Double> = emptyList(),
        tzOffsetSeconds: Long = 0L,
    ): Result {
        if (hr.isEmpty()) return Result.EMPTY
        fun hourOf(ts: Long, phase: Long): Long =
            Math.floorDiv(ts + tzOffsetSeconds - phase, bucketSeconds) * bucketSeconds + phase - tzOffsetSeconds

        val (asleepHr, awakeHr) = hr.partition { s -> sleep.any { s.ts in it } }
        fun awakeHours(phase: Long): Map<Long, List<HrSample>> = awakeHr.groupBy { hourOf(it.ts, phase) }
        fun means(hours: Map<Long, List<HrSample>>): Map<Long, Double> = hours
            .filterValues { it.size >= minHourHrSamples }
            .mapValues { (_, samples) -> samples.sumOf { it.bpm }.toDouble() / samples.size }

        // A new wearer has no earlier days yet, so today stands in until there are enough.
        val usual = usualOf(
            if (earlierHours.size >= minUsualHours) earlierHours
            else earlierHours + means(awakeHours(0L)).values,
        )
        // Awake records only, like the heart rate: still sleep in the same hour would hide a walk after waking.
        val activity = WorkoutDetector.activitySeries(gravity).filter { a -> sleep.none { a.ts in it } }
        val first = hourOf(hr.minOf { it.ts }, 0L)
        val last = hr.maxOf { it.ts }
        // A stair climber or a bike keeps the wrist still, so a recorded activity counts by the same share of the hour.
        fun inWorkout(ts: Long): Boolean = workouts.sumOf {
            maxOf(0L, minOf(it.last, ts + bucketSeconds - 1) - maxOf(it.first, ts) + 1)
        } >= activityMaskFraction * bucketSeconds

        fun points(phase: Long): List<StressPoint> {
            val awake = awakeHours(phase)
            val meanHr = means(awake)
            val asleep = asleepHr.groupBy { hourOf(it.ts, phase) }
            val asleepMeanHr = means(asleep)
            // Only hours with enough awake heart rate, so two minutes up at night do not count as exercise.
            val ambulatory = activity.groupBy { hourOf(it.ts, phase) }.filter { (hour, records) ->
                hour in meanHr &&
                    records.count { it.intensity > WorkoutDetector.motionThreshold } >= activityMaskFraction * records.size
            }.keys
            // Every hour of the span, also the ones without heart rate: the chart keeps true time that way.
            fun exertion(ts: Long) = ts in ambulatory || inWorkout(ts)
            return (first + phase..last step bucketSeconds).map { ts ->
                val sleeping = (asleep[ts]?.size ?: 0) > (awake[ts]?.size ?: 0)
                // A mixed hour is scored from its larger part, so sleep and waking do not water each other down.
                val mean = if (sleeping) asleepMeanHr[ts] else meanHr[ts]
                val coolingDown = mean != null && usual != null && exertion(ts - bucketSeconds) &&
                    mean > usual.hr + postActivityShadowBpm
                StressPoint(
                    ts,
                    level = if (mean == null || usual == null) null else squash((mean - usual.hr) / usual.spread),
                    moving = !sleeping && (exertion(ts) || coolingDown),
                    asleep = sleeping,
                )
            }
        }
        val hours = points(0L)
        return Result(hours, (hours + points(timelineStepSeconds)).sortedBy { it.ts }.trimmed())
    }

    /** Without the unexplained ends: the hour that has only just begun is not a hole in the day. */
    private fun List<StressPoint>.trimmed(): List<StressPoint> {
        fun StressPoint.says() = level != null || moving || asleep
        return dropWhile { !it.says() }.dropLastWhile { !it.says() }
    }

    private class Usual(val hr: Double, val spread: Double)

    /** The middle hour and the spread around it. The median, so a few workouts do not move "usual". */
    private fun usualOf(hours: List<Double>): Usual? {
        if (hours.isEmpty()) return null
        val sorted = hours.sorted()
        val mean = hours.average()
        return Usual(
            hr = (sorted[(sorted.size - 1) / 2] + sorted[sorted.size / 2]) / 2.0,
            spread = max(sqrt(hours.sumOf { (it - mean) * (it - mean) } / hours.size), minSpreadBpm),
        )
    }

    /** The daily score's curve onto 0-3 (usual 0 -> 1.5). */
    internal fun squash(raw: Double): Double = 3.0 / (1.0 + exp(-raw))
}
