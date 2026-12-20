package com.noop.analytics

import com.noop.data.WorkoutRow
import java.time.Instant
import java.time.ZoneId
import kotlin.math.abs
import kotlin.math.ln
import kotlin.math.min

/**
 * Suggests a sport name for an auto-detected workout from the wearer's OWN past workouts (the WHOOP
 * approach: history, time of day, weekday and effort), so a detected bout can be offered as "Badminton"
 * or "Yoga" instead of a generic "Workout". The strap's ~1 Hz motion cannot tell court sports apart
 * (see [WorkoutTypeClassifier]); habits can.
 *
 * Nearest past workouts by a distance over start time-of-day (circular, 1.5 h scale), avg HR (12 bpm),
 * duration (log ratio, 0.5) and a weekday mismatch penalty; weighted vote among the [k] nearest within
 * [maxDistance]. Suggests only when the winner holds >= [minShare] of the vote from >= 2 rows, else null.
 *
 * Constants were checked on four WHOOP CSV exports (1,111 labelled workouts, history-only replay):
 * 58% of workouts got a suggestion and 78% of those were right (yoga 100%, badminton 91%, running ~90%).
 * Rarely played sports (tennis, pickleball) are mostly left unsuggested rather than guessed.
 * Advisory only: the user still taps Save and can edit the sport afterwards.
 */
object WorkoutLabelSuggester {
    const val k: Int = 7
    const val maxDistance: Double = 3.0
    const val minShare: Double = 0.6
    const val lookbackDays: Long = 180

    /** Labels that carry no sport and must never be suggested or vote. */
    val genericNames: Set<String> = setOf("workout", "activity", "other")

    fun suggest(
        startSec: Long,
        avgBpm: Int,
        durationMin: Int,
        history: List<WorkoutRow>,
        zone: ZoneId = ZoneId.systemDefault(),
    ): String? {
        val cand = Point(startSec, avgBpm.toDouble(), durationMin.coerceAtLeast(1).toDouble(), zone)
        val near = history.asSequence()
            .filter { it.startTs < startSec && startSec - it.startTs <= lookbackDays * 86_400L }
            .filter { it.sport.trim().lowercase() !in genericNames }
            .mapNotNull { row ->
                val hr = row.avgHr ?: return@mapNotNull null
                val durMin = (row.durationS ?: (row.endTs - row.startTs).toDouble()) / 60.0
                if (durMin <= 0) return@mapNotNull null
                distance(cand, Point(row.startTs, hr.toDouble(), durMin, zone)) to row.sport.trim()
            }
            .filter { it.first <= maxDistance }
            .sortedBy { it.first }
            .take(k)
            .toList()
        if (near.size < 2) return null
        val votes = near.groupBy({ it.second }, { 1.0 / (1.0 + it.first) }).mapValues { it.value.sum() }
        val best = votes.maxBy { it.value }
        return if (best.value / votes.values.sum() >= minShare) best.key else null
    }

    private class Point(ts: Long, val hr: Double, val durMin: Double, zone: ZoneId) {
        private val local = Instant.ofEpochSecond(ts).atZone(zone)
        val hour: Double = local.hour + local.minute / 60.0
        val dow: Int = local.dayOfWeek.value
    }

    private fun distance(a: Point, b: Point): Double {
        val dh = abs(a.hour - b.hour).let { min(it, 24 - it) } / 1.5
        val dhr = (a.hr - b.hr) / 12.0
        val ddur = ln(a.durMin / b.durMin) / 0.5
        return dh * dh + dhr * dhr + ddur * ddur + if (a.dow != b.dow) 0.5 else 0.0
    }
}
