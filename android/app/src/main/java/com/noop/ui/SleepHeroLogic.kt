package com.noop.ui

import com.noop.analytics.RestScorer
import com.noop.data.DailyMetric
import com.noop.data.SleepSession

/** A short Rest state word for the hero gauge — same banding the synthesis hero uses. */
internal fun sleepScoreWord(score: Double): String = when {
    score < 50.0 -> "Poor"
    score < 70.0 -> "Fair"
    score < 85.0 -> "Good"
    else -> "Optimal"
}

/**
 * The nav header's date/time line for the night at [offset].
 *
 * #2199: the hero's own [heroClockLabel] wins when the browsed night decoded. When it did not, this
 * used to fall back to the SleepModel's label, and that model is built with `selectedDay = null`, so
 * it resolves to the NEWEST night rather than the browsed one. The header then printed the latest
 * night's date under a relative label still counting correctly for the night being browsed, with
 * nothing on screen to say the two lines were about different nights. A confidently wrong date is
 * worse than none, so the fallback now reads the browsed night's OWN window out of [navDays] and
 * returns null when even that is unavailable, which the header renders as an em dash.
 *
 * The window is `SleepGroupEdit.groupWindow` — (min effectiveStartTs, max endTs) across the whole
 * group, the same pair the time editor commits against. It is deliberately NOT the hero's onset rule.
 * The hero dates from `heroGroup.first().effectiveStartTs`, i.e. after dropping a spurious pre-onset
 * awake stub, so the label matches where the hypnogram starts (#736). That drop is decided by
 * `isPreOnsetAwakeStub`, which weighs a fragment's DECODED asleep minutes against the group's largest
 * span — inputs a night arriving here does not have, since it is here precisely because it did not
 * resolve to a hero. With no hypnogram to align to and no decoded minutes to spot a stub with, the
 * full window is both the best available answer and, unlike the old fallback, unambiguously about the
 * night being browsed. Expect it to read a stub's onset where the hero would have skipped one.
 */
internal fun navHeaderClockLabel(
    heroClockLabel: String?,
    navDays: List<List<SleepSession>>,
    offset: Int,
    is24h: Boolean,
): String? = heroClockLabel
    ?: navDays.getOrNull(offset)
        ?.let { com.noop.analytics.SleepGroupEdit.groupWindow(it) }
        ?.let { (onset, wake) -> clockLabelFor(onset, wake, is24h) }

/**
 * The sleep-performance score (0–100) for a SPECIFIC navigated night: the imported WHOOP figure for
 * that night's wake-day when the export carried one, else the resolved Rest composite for that day.
 * Mirrors the per-day transform in [buildSleepModel]'s `performance` series (and iOS
 * SleepView.performanceScore), keyed by [HeroNight.dayKey], so a navigated past night reads ITS OWN
 * score rather than the full-history latest. Null when there is no navigated night or that day has
 * no score.
 */
internal fun heroPerformanceScore(
    night: HeroNight?, days: List<DailyMetric>, imported: ImportedSleepSeries,
    napSleepMinByDay: Map<String, Double> = emptyMap(),
): Double? {
    val wakeDay = night?.dayKey ?: return null
    imported.performance[wakeDay]?.let { return it }
    val daily = days.lastOrNull { it.day == wakeDay } ?: return null
    return com.noop.analytics.WhoopSleepModel.rest(daily, days, napSleepMinByDay, imported.consistency[wakeDay]?.div(100.0))
}

/**
 * Whether a SPECIFIC night's sleep-performance score is WHOOP's own imported figure, an Oura
 * ring-provided figure, or NOOP's on-device approximation — so the hero is honest about provenance, like
 * Today's badges. Keyed by the night's wake-day (matching [heroPerformanceScore]) so a navigated night's
 * badge tracks ITS OWN score's provenance, not last night's. WHOOP import wins first; only a night
 * surfaced under a live Oura strap reads "Oura". Mirrors the macOS SleepView.heroSource.
 */
internal fun restHeroSource(
    imported: ImportedSleepSeries, wakeDay: String?, activeIsOura: Boolean = false,
): String = when {
    wakeDay != null && imported.performance[wakeDay] != null -> "Whoop"
    activeIsOura -> "Oura"
    else -> "On-device"
}
