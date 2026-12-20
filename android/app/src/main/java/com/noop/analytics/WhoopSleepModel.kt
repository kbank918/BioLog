package com.noop.analytics

import com.noop.data.DailyMetric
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

    /**
     * Need and debt per day key. [napMinByDay] is keyed like [com.noop.ui.napSleepMinutesByDay] (the nap's
     * local day), so naps on day D lower the need of the night ending D+1. A missing strain uses the
     * series' mean, and a night with no sleep total carries its debt forward unchanged.
     */
    fun run(days: List<DailyMetric>, napMinByDay: Map<String, Double> = emptyMap()): Map<String, Night> {
        val sorted = days.filter { it.day.isNotEmpty() }.distinctBy { it.day }.sortedBy { it.day }
        val strainByDay = sorted.mapNotNull { d -> d.strain?.let { d.day to it * EFFORT_TO_WHOOP } }.toMap()
        val meanStrain = strainByDay.values.average().takeUnless { it.isNaN() } ?: 0.0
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

    /** Tonight's need (minutes): the newest night's, or the base when there is no history. */
    fun latestNeedMin(days: List<DailyMetric>, napMinByDay: Map<String, Double> = emptyMap()): Double =
        run(days, napMinByDay).values.lastOrNull()?.needMin ?: BASE_NEED_MIN

    /** Per-day need in HOURS for the Rest score, with [fallback] for a day [nights] does not cover. Its
     *  [toString] is the day-cache config signature, so any change to the needs invalidates cached days. */
    class NeedHours(private val nights: Map<String, Night>, private val fallback: Double) {
        fun at(day: String): Double = nights[day]?.needMin?.div(60.0) ?: fallback
        override fun toString(): String = "$fallback/${nights.hashCode()}"
    }

    /** Stored strain is NOOP's 0–100 Effort; WHOOP's need term was fitted on its 0–21 strain. */
    private const val EFFORT_TO_WHOOP = 21.0 / 100.0
}
