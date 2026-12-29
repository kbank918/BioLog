package com.noop.analytics

import com.noop.data.DailyMetric
import com.noop.data.SleepSession
import java.time.LocalDate

/**
 * WHOOP-style sleep need and sleep debt. This fork is personal, so the constants are fitted to the owner's
 * own WHOOP export rather than kept population-neutral like upstream's [RestScorer.personalizedNeedHours].
 *
 * One recurrence over the nights, oldest first (day = the morning the night ends):
 *   need(D)   = BASE + debt(D) + STRAIN_MIN × yesterday's strain (WHOOP 0–21) − naps taken yesterday
 *   debt(D+1) = CARRY × max(0, need(D) − asleep(D))
 * "Need" is WHOOP's meaning: tonight's target INCLUDING the carried debt.
 *
 * Fitted on the owner's 2026 export and replayed on its own outputs only (WHOOP's figures never fed back
 * in): on the held-out second half it tracked WHOOP's need within ~13 min and its debt within ~11 min,
 * against ~44 min for the old constant need. The same shape fitted the three other exports tested.
 * Imported WHOOP figures still win per day wherever an export carried them.
 */
object WhoopSleepModel {
    const val BASE_NEED_MIN: Double = 438.0
    /** Minutes of extra need per point of yesterday's strain on WHOOP's 0–21 scale. */
    const val NEED_MIN_PER_STRAIN: Double = 4.25
    const val DEBT_CARRY: Double = 0.53
    /** Floor so a long nap can never ask for an absurdly short night. */
    const val MIN_NEED_MIN: Double = 300.0

    data class Night(val needMin: Double, val debtMin: Double)

    /** Weights of the last four nights, newest first. */
    private val CONSISTENCY_WEIGHTS = doubleArrayOf(0.373, 0.282, 0.195, 0.150)

    /**
     * WHOOP-style sleep consistency (0-1) per wake day: how much of the clock each night shares, asleep or awake,
     * with the four nights before it. Naps are left out. A night with fewer than two of those four has none.
     *
     * Fitted on six WHOOP exports (~1,900 nights): within ~5 points of WHOOP on the owner's own nights, which
     * takes the Sleep score's error on them from 5.6 to 3.4 points against the old spread of sleep durations.
     */
    fun consistencyByDay(sleeps: List<SleepSession>, offsetSec: Long, habitualMidsleepSec: Long?): Map<String, Double> {
        val nights = sleeps.groupBy { AnalyticsEngine.dayString(it.endTs, offsetSec) }.mapValues { (_, blocks) ->
            val main = SleepStageTotals.mainNightGroupIndices(
                blocks.map { SleepStageTotals.NightBlock(it.effectiveStartTs, it.endTs) }, offsetSec, habitualMidsleepSec,
            ).orEmpty().map { blocks[it] }
            main.minOf { it.effectiveStartTs } to main.maxOf { it.endTs }
        }
        val out = LinkedHashMap<String, Double>(nights.size)
        for ((day, night) in nights) {
            val date = runCatching { LocalDate.parse(day) }.getOrNull() ?: continue
            var sum = 0.0
            var weight = 0.0
            var seen = 0
            for (back in 1..CONSISTENCY_WEIGHTS.size) {
                val prev = nights[date.minusDays(back.toLong()).toString()] ?: continue
                val shift = back * DAY_SEC
                val shared = (minOf(night.second, prev.second + shift) - maxOf(night.first, prev.first + shift)).coerceAtLeast(0)
                val apart = (night.second - night.first) + (prev.second - prev.first) - 2 * shared
                sum += CONSISTENCY_WEIGHTS[back - 1] * (1.0 - apart.toDouble() / DAY_SEC)
                weight += CONSISTENCY_WEIGHTS[back - 1]
                seen++
            }
            if (seen >= 2) out[day] = (-1.113 + 2.011 * sum / weight).coerceIn(0.0, 1.0)
        }
        return out
    }

    /** [consistencyByDay] of the stored nights, for the surfaces that hold only the daily rows (widget, recap,
     *  weekly digest). [com.noop.data.WhoopRepository.recentDaysMergedFlow] refreshes it before it hands them out. */
    @Volatile var storedConsistency: Map<String, Double> = emptyMap()

    /** [napMinutesByDay] of the last weeks, for the same surfaces and refreshed at the same place. */
    @Volatile var storedNapMinutes: Map<String, Double> = emptyMap()

    private const val DAY_SEC = 86_400L

    /**
     * Need and debt per day key. [napMinByDay] is keyed like [com.noop.ui.napSleepMinutesByDay] (the nap's
     * local day), so naps on day D lower the need of the night ending D+1. A missing strain uses the
     * series' mean (without the newest day, whose strain is still climbing), and a night with no sleep total carries its debt forward unchanged.
     */
    fun run(days: List<DailyMetric>, napMinByDay: Map<String, Double> = storedNapMinutes): Map<String, Night> {
        val sorted = days.filter { it.day.isNotEmpty() }.distinctBy { it.day }.sortedBy { it.day }
        val strainByDay = sorted.mapNotNull { d -> d.strain?.let { d.day to it * EFFORT_TO_WHOOP } }.toMap()
        val meanStrain = sorted.dropLast(1).mapNotNull { strainByDay[it.day] }.average().takeUnless { it.isNaN() } ?: 0.0
        val out = LinkedHashMap<String, Night>(sorted.size)
        var debt = 0.0
        for (d in sorted) {
            val prev = runCatching { LocalDate.parse(d.day).minusDays(1).toString() }.getOrNull()
            val strain = prev?.let { strainByDay[it] } ?: meanStrain
            val nap = (prev?.let { napMinByDay[it] } ?: 0.0).coerceAtLeast(0.0)
            val need = (BASE_NEED_MIN + debt + NEED_MIN_PER_STRAIN * strain - nap).coerceAtLeast(MIN_NEED_MIN)
            out[d.day] = Night(need, debt)
            val slept = d.totalSleepMin?.takeIf { it > 0.0 }
            if (slept != null) debt = DEBT_CARRY * (need - slept).coerceAtLeast(0.0)
        }
        return out
    }

    /**
     * The night still to come: the one after the newest day, so it carries the debt that day's sleep left and
     * that day's own strain and naps. A newest day with no sleep yet (a row opened after midnight) IS it.
     */
    fun tonight(days: List<DailyMetric>, napMinByDay: Map<String, Double> = storedNapMinutes): Night {
        val upcoming = upcomingDay(days) ?: return Night(BASE_NEED_MIN, 0.0)
        return run(days + DailyMetric(deviceId = "", day = upcoming), napMinByDay).getValue(upcoming)
    }

    private fun upcomingDay(days: List<DailyMetric>): String? {
        val newest = days.filter { it.day.isNotEmpty() }.maxByOrNull { it.day } ?: return null
        if ((newest.totalSleepMin ?: 0.0) <= 0.0) return newest.day
        return runCatching { LocalDate.parse(newest.day).plusDays(1).toString() }.getOrDefault(newest.day)
    }

    /** The Rest score of [day] against its own night's need. [days] is the history the need is built from. */
    fun rest(
        day: DailyMetric, days: List<DailyMetric>, napMinByDay: Map<String, Double> = storedNapMinutes,
        consistency: Double? = storedConsistency[day.day],
    ): Double? = RestScorer.restFromDaily(day, consistency, run(days, napMinByDay)[day.day]?.needMin?.div(60.0))

    /** Minutes asleep outside each day's main night, keyed by the local day the nap ends. The analytics twin
     *  of [com.noop.ui.napSleepMinutesByDay], so the saved scores and the Sleep tab subtract the same naps. */
    fun napMinutesByDay(sleeps: List<SleepSession>, offsetSec: Long, habitualMidsleepSec: Long?): Map<String, Double> =
        sleeps.groupBy { AnalyticsEngine.dayString(it.endTs, offsetSec) }.mapValues { (_, blocks) ->
            val main = SleepStageTotals.mainNightGroupIndices(
                blocks.map { SleepStageTotals.NightBlock(it.effectiveStartTs, it.endTs) }, offsetSec, habitualMidsleepSec,
            ).orEmpty()
            blocks.filterIndexed { i, _ -> i !in main }.sumOf {
                SleepStageTotals.minutes(SleepStageTotals.clampStagesToOnset(it.stagesJSON, it.effectiveStartTs))?.asleep ?: 0.0
            }
        }.let { IntelligencePersistence.savedZone?.napsOnly(it) ?: it }

    /** Per-day need in HOURS for the Rest score, with [fallback] for a day the history does not reach. Its
     *  [toString] is the day-cache config signature, so any change to the needs invalidates cached days. The
     *  upcoming night is left out of it: that one follows today's strain and would drop the cache every pass.
     *  So is [consistency], which only enters the Rest score, and that is worked out again on every pass. */
    class NeedHours(
        val days: List<DailyMetric>, napMinByDay: Map<String, Double>, private val fallback: Double,
        val consistency: Map<String, Double> = emptyMap(),
    ) {
        private val nights = run(days, napMinByDay)
        private val upcoming = upcomingDay(days)?.let { it to tonight(days, napMinByDay) }
        fun at(day: String): Double =
            (nights[day] ?: upcoming?.takeIf { it.first == day }?.second)?.needMin?.div(60.0) ?: fallback
        /** Left out of [toString]: only a day without its own resting heart rate uses it, and that day's cache
         *  entry carries it. */
        fun lastRestingHr(day: String): Double? = StrainScorer.lastRestingHr(days, day)
        override fun toString(): String = "$fallback/${nights.hashCode()}"
    }

    /** Stored strain is NOOP's 0–100 Effort; WHOOP's need term was fitted on its 0–21 strain. */
    private const val EFFORT_TO_WHOOP = 21.0 / 100.0
}
