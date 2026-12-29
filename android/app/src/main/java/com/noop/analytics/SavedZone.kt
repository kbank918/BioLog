package com.noop.analytics

import com.noop.data.DailyMetric
import kotlin.math.abs

/**
 * Keeps the days that were saved before a time-zone change. A pass puts all its days on the phone's current
 * zone, so after a flight west a night that ended in the morning ends on the day before, and saved days would
 * be replaced by days with two nights or none. A change of up to an hour is the clocks changing, not a trip.
 *
 * shortcut: a phone that shows a wrong zone for one pass counts as a trip and back, tell the two apart by how long
 * the zone lasts if that is ever reported.
 */
internal data class SavedZone(
    val offsetSeconds: Long,
    /** Day of the newest heart rate at the last pass: later data may still belong to it, not to the days before. */
    val lastDay: String,
    /** Saved nights before this day stay as they are; on the day itself only a longer one does. */
    val keepBefore: String = "",
    /** Days whose night the user has edited since the change. They are scored again, in the current zone. */
    val editedDays: Set<String> = emptySet(),
) {
    fun next(offsetSeconds: Long, today: String, newestDay: String?, editedDays: Set<String>): SavedZone {
        val moved = abs(offsetSeconds - this.offsetSeconds) > 3_600L
        val before = if (moved) minOf(maxOf(keepBefore, lastDay), today) else keepBefore
        val edited = if (moved) editedDays else this.editedDays + editedDays
        return SavedZone(offsetSeconds, newestDay ?: lastDay, before, edited.filterTo(HashSet()) { it <= before })
    }

    fun keeps(day: String): Boolean = day < keepBefore && day !in editedDays

    /** The naps among [minutes] slept outside the main night, by day. After a flight west two nights can end on one
     *  saved day, and the second is no nap. */
    fun napsOnly(minutes: Map<String, Double>): Map<String, Double> = minutes.filter { (day, min) ->
        day >= keepBefore || min * 60 < PhysiologicalSteps.MIN_MAIN_SLEEP_SECONDS
    }

    /**
     * Puts the [saved] night back on the days to keep, and on the change day when it is the longer one. What was
     * counted over a saved cycle ([savedCycleDays]) is written, so an activity added later or another maximum heart
     * rate still reaches those days; the other kept days are taken out of [dailies] and stay as they are. A day
     * without a saved row is written as usual. Returns the days whose night was put back.
     */
    fun keepSaved(
        dailies: MutableList<DailyMetric>, saved: Map<String, DailyMetric>, savedCycleDays: Set<String>,
    ): Set<String> {
        dailies.removeAll { keeps(it.day) && it.day in saved && it.day !in savedCycleDays }
        val putBack = HashSet<String>()
        dailies.replaceAll { fresh ->
            val old = saved[fresh.day] ?: return@replaceAll fresh
            val longerNight = fresh.day == keepBefore && fresh.day !in editedDays &&
                (old.totalSleepMin ?: 0.0) > (fresh.totalSleepMin ?: 0.0)
            if (!keeps(fresh.day) && !longerNight) return@replaceAll fresh
            putBack += fresh.day
            old.copy(
                deviceId = fresh.deviceId,
                strain = fresh.strain ?: old.strain,
                steps = fresh.steps ?: old.steps,
                activeKcalEst = fresh.activeKcalEst ?: old.activeKcalEst,
                exerciseCount = fresh.exerciseCount ?: old.exerciseCount,
            )
        }
        return putBack
    }

    fun serialize(): String = "$offsetSeconds|$lastDay|$keepBefore|${editedDays.joinToString(",")}"

    companion object {
        /** Null for a first run or an unreadable text: nothing is known about an earlier zone, so nothing is kept. */
        fun parse(text: String?): SavedZone? {
            val parts = text?.split('|')?.takeIf { it.size == 4 } ?: return null
            val offset = parts[0].toLongOrNull() ?: return null
            return SavedZone(offset, parts[1], parts[2], parts[3].split(',').filterTo(HashSet()) { it.isNotEmpty() })
        }
    }
}
