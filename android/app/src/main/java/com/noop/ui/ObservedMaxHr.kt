package com.noop.ui

import com.noop.analytics.StrainScorer
import com.noop.analytics.Zones
import com.noop.data.WhoopRepository
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import kotlin.math.roundToInt

/** Another day must come this close to a peak before the peak counts. */
private const val AGREE_BPM = 5

/** A peak this far above the age estimate is a wrong reading, however often it comes back. */
private const val MAX_OVER_AGE_BPM = 20

/** The strap must hold a peak this long, so a jump of a few seconds is not one. */
private const val HELD_S = 20

/** Max heart rate falls about this much a year (Tanaka 2001). */
private const val FADE_PER_YEAR = 0.7

/** Fewer nights than this say too little about a month. */
private const val MIN_NIGHTS = 7

/** What a peak from [day] is worth by [now]: about 1 bpm less for each full year, so an old best can go down. */
internal fun fadedPeak(bpm: Int, day: LocalDate, now: LocalDate): Int =
    bpm - (FADE_PER_YEAR * ChronoUnit.YEARS.between(day, now)).roundToInt()

/**
 * The highest heart rate really reached, from the best of each day, or 0 when no two days agree.
 *
 * Wrist sensors misread hard movement, so one day alone never sets it.
 */
internal fun confirmedMaxHr(bestOfEachDay: Collection<Int>, ageMax: Int): Int =
    bestOfEachDay.filter { it <= ageMax + MAX_OVER_AGE_BPM }.sortedDescending()
        .zipWithNext().firstOrNull { (high, next) -> high - next <= AGREE_BPM }?.first ?: 0

/**
 * Learn the heart-rate range the zones are built on, from finished months only, so it can change on the 1st only:
 * [ProfileStore.hrMaxSeen] from the activities, [ProfileStore.hrRestMonth] from the 30 nights before.
 *
 * WHOOP staff describe the same idea: it follows the heart rate reached in an activity, after quality checks they
 * do not publish. The checks and the monthly step here are BioLog's own.
 */
internal suspend fun refreshHeartRange(
    repo: WhoopRepository, profile: ProfileStore, deviceId: String, today: LocalDate = LocalDate.now(),
) {
    val zone = ZoneId.systemDefault()
    val ageMax = Zones.hrMaxTanaka(profile.age)
    val month = today.withDayOfMonth(1)
    val monthStart = month.atStartOfDay(zone).toEpochSecond()
    val best = HashMap<LocalDate, Int>()
    for (w in repo.workoutsAllSources(deviceId, 0, monthStart - 1)) {
        val stored = w.maxHr?.takeIf { it > ageMax - AGREE_BPM } ?: continue
        val hr = repo.hrSamplesUnion(deviceId, w.startTs, w.endTs)
        // An imported workout has only its peak, which its own app already cleaned.
        val peak = if (hr.isEmpty()) stored
        else StrainScorer.sustainedPeak(hr, samples = HELD_S, windowS = HELD_S + 10L)?.toInt() ?: continue
        val day = Instant.ofEpochSecond(w.startTs).atZone(zone).toLocalDate()
        best.merge(day, fadedPeak(peak, day, month), ::maxOf)
    }
    profile.hrMaxSeen = confirmedMaxHr(best.values, ageMax)

    val nights = month.minusDays(30).toString()..month.minusDays(1).toString()
    val resting = repo.daysMerged(deviceId).filter { it.day in nights }.mapNotNull { it.restingHr }
    if (resting.size >= MIN_NIGHTS) profile.hrRestMonth = resting.average().roundToInt()
}
