package com.noop.analytics

import com.noop.data.GravitySample
import com.noop.data.HrSample
import kotlin.math.sqrt

/*
 * AutoWorkoutDetector.kt — MVP retroactive "did you just work out?" detector.
 *
 * The Swift twin (StrandAnalytics/AutoWorkoutDetector.swift) still has the older rule: raw samples, 90 s dips and
 * windows less than 5 minutes apart merged.
 *
 * [WorkoutDetector] separately computes daily analytics and missing-field enrichment. This lightweight path
 * finds the workouts that `autoSaveWorkouts` saves after a strap sync.
 *
 * The rule: the one-minute average stays at or above a floor for 12 minutes or longer, and a drop below it of up to
 * 3 minutes does not end the activity. An OPTIONAL continuous motion signal, when one is readily available, is
 * required as confirmation; with no motion series it runs HR-only.
 *
 * Pure / headless: no Android, no I/O, no clock. Inputs are the Room entities
 * com.noop.data.HrSample (ts:Long seconds, bpm:Int) and com.noop.data.GravitySample
 * (ts:Long seconds, x/y/z:Double). All ts/start/end are unix SECONDS as Long. NOT medical advice.
 */
object AutoWorkoutDetector {

    // ---- Constants ----

    /** Elevated gate: bpm must be at least restingHR + this margin to count as "working". */
    const val elevatedMarginBPM: Int = 30

    /** A candidate must hold the elevated gate for a contiguous span of at least this long. */
    const val minSustainedMin: Double = 12.0

    /** A drop below the gate no longer than this does NOT end the activity (a red light, a drink). */
    const val maxDipS: Long = 180L

    /** Heart rate is averaged over this long, so one quick beat above the gate cannot keep an activity open. */
    private const val SMOOTH_S: Long = 60L

    /**
     * When an OPTIONAL continuous motion series is supplied, a window must ALSO show elevated motion
     * to qualify (confirmation). "Elevated motion" = the window's mean per-second motion intensity
     * (L2 gravity-delta) is at least this. Mirrors the motion gate scale used by [WorkoutDetector].
     * Ignored entirely when no motion series is passed (HR-only mode).
     */
    const val motionConfirmMean: Double = 0.05

    /** Resting-HR fallback when the caller has no nightly RHR for the day. */
    const val defaultRestingHR: Int = 60

    /**
     * A detected workout window. All fields are derived purely from the HR samples inside the window.
     * `startSec`/`endSec` are unix seconds; `avgBpm`/`peakBpm` are rounded; `durationMin` is whole minutes.
     * Mirrors the Swift `DetectedWorkout` struct field-for-field.
     */
    data class DetectedWorkout(
        val startSec: Long,
        val endSec: Long,
        val avgBpm: Int,
        val peakBpm: Int,
        val durationMin: Int,
    )

    /** Sorted (ts, bpm) HR pairs, ascending by ts. */
    private fun cleanHR(hr: List<HrSample>): List<HrSample> = hr.sortedBy { it.ts }

    /**
     * Per-second motion intensity = L2 magnitude of the gravity change vs the previous record.
     * First row → 0. Returns a ts→intensity map for O(1) window lookups. Empty input → empty map.
     */
    internal fun motionIntensityByTs(gravity: List<GravitySample>): Map<Long, Double> {
        if (gravity.isEmpty()) return emptyMap()
        val rows = gravity.sortedBy { it.ts }
        val out = LinkedHashMap<Long, Double>(rows.size)
        var prev: GravitySample? = null
        for ((i, row) in rows.withIndex()) {
            val p = prev
            val intensity = if (i == 0 || p == null) {
                0.0
            } else {
                val dx = row.x - p.x
                val dy = row.y - p.y
                val dz = row.z - p.z
                sqrt(dx * dx + dy * dy + dz * dz)
            }
            out[row.ts] = intensity
            prev = row
        }
        return out
    }

    /**
     * Stretches of at least [minimumMin] minutes where the one-minute average of [sorted] holds [floor], from its
     * first to its last sample at the floor. A drop, or a hole in the data, longer than [maxDipS] ends a stretch.
     */
    internal fun sustainedSpans(sorted: List<HrSample>, floor: Int, minimumMin: Double): List<Pair<Long, Long>> {
        val spans = ArrayList<Pair<Long, Long>>()
        var start: Long? = null
        var end = 0L
        fun close() {
            start?.let { if (end - it >= minimumMin * 60.0) spans.add(it to end) }
            start = null
        }
        var from = 0
        var until = 0
        var sum = 0L
        for (sample in sorted) {
            while (until < sorted.size && sorted[until].ts <= sample.ts + SMOOTH_S / 2) sum += sorted[until++].bpm
            while (sorted[from].ts < sample.ts - SMOOTH_S / 2) sum -= sorted[from++].bpm
            if (sample.ts - end > maxDipS) close()
            if (sum >= floor.toLong() * (until - from)) {
                if (start == null) start = sample.ts
                end = sample.ts
            }
        }
        close()
        return spans
    }

    /**
     * Detect candidate sustained-elevated-HR workout windows.
     *
     *  1-4. [sustainedSpans] over the sorted HR, with floor = restingHR + [elevatedMarginBPM].
     *  5. If a motion series is supplied, drop a window unless its mean motion intensity over the window
     *     is >= [motionConfirmMean] (confirmation). With no motion series, HR-only — keep it.
     *  6. Drop a window that OVERLAPS any [savedWorkouts] [start, end] span (never re-suggest a logged one).
     *  7. Emit a [DetectedWorkout] per surviving window (avg/peak bpm + whole-minute duration).
     *
     * @param hr the day's (or last day or two's) HR samples; any order; empty → [].
     * @param restingHR the nightly resting HR for the day; null → [defaultRestingHR] (60).
     * @param gravity OPTIONAL continuous motion series for confirmation; empty/omitted → HR-only.
     * @param savedWorkouts already-saved workout windows as (startSec, endSec) pairs to exclude by overlap.
     * @param minimumSustainedMinutes qualification duration. The default preserves the published
     *   12-minute suggestion behavior; other values are for explicit shadow evaluation only.
     * @param elevatedMargin bpm above resting that counts as working.
     */
    fun detect(
        hr: List<HrSample>,
        restingHR: Int? = null,
        gravity: List<GravitySample> = emptyList(),
        savedWorkouts: List<Pair<Long, Long>> = emptyList(),
        minimumSustainedMinutes: Double = minSustainedMin,
        elevatedMargin: Int = elevatedMarginBPM,
    ): List<DetectedWorkout> {
        val seg = cleanHR(hr)
        if (seg.isEmpty()) return emptyList()

        val floor = (restingHR ?: defaultRestingHR) + elevatedMargin

        val spans = sustainedSpans(seg, floor, minimumSustainedMinutes)

        // --- 5+6+7 ---
        val motion = if (gravity.isEmpty()) emptyMap() else motionIntensityByTs(gravity)
        val results = ArrayList<DetectedWorkout>()
        for ((start, end) in spans) {
            // 6: never re-suggest a window overlapping an already-saved workout.
            if (savedWorkouts.any { overlaps(start, end, it.first, it.second) }) continue

            val window = seg.filter { it.ts in start..end }
            if (window.isEmpty()) continue

            // 5: motion confirmation, only when a continuous motion series was supplied.
            if (motion.isNotEmpty()) {
                val inWin = motion.entries.filter { it.key in start..end }.map { it.value }
                val meanMotion = if (inWin.isEmpty()) 0.0 else inWin.sum() / inWin.size.toDouble()
                if (meanMotion < motionConfirmMean) continue
            }

            val bpms = window.map { it.bpm }
            val avg = Math.round(bpms.sum().toDouble() / bpms.size.toDouble()).toInt()
            // window is non-empty so max() always exists; `?: avg` mirrors the Swift twin's fallback exactly.
            val peak = bpms.maxOrNull() ?: avg
            val durMin = ((end - start) / 60L).toInt()
            results.add(DetectedWorkout(startSec = start, endSec = end, avgBpm = avg, peakBpm = peak, durationMin = durMin))
        }
        return results
    }

    /** Two closed [aStart, aEnd] / [bStart, bEnd] intervals overlap (touching endpoints count). */
    internal fun overlaps(aStart: Long, aEnd: Long, bStart: Long, bEnd: Long): Boolean =
        aStart <= bEnd && bStart <= aEnd
}
