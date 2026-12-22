package com.noop.ui

import android.content.Context
import com.noop.analytics.AutoWorkoutDetector
import com.noop.analytics.AutoWorkoutDetector.DetectedWorkout
import com.noop.analytics.AutoWorkoutDetectorTrace
import com.noop.analytics.ManualWorkoutRescore
import com.noop.analytics.WorkoutLabelSuggester
import com.noop.data.DismissedWorkout
import com.noop.data.SleepSession
import com.noop.data.WhoopRepository
import com.noop.data.WorkoutRow
import com.noop.testcentre.TestCentre
import com.noop.testcentre.TestDomain
import java.time.LocalDate
import java.time.ZoneId

/** Until this long after a workout, a stretch that is still building could turn out to be part of it. */
private const val SETTLE_S = AutoWorkoutDetector.mergeGapS + (AutoWorkoutDetector.minSustainedMin * 60).toLong()

/**
 * Which of the [found] workouts to save now, each with the auto-saved rows it replaces.
 *
 * One the wearer logged, imported or deleted is left alone. One saved earlier is replaced only by a longer one:
 * the strap hands its history over in pieces, so the first look at a workout can be cut short.
 */
internal fun autoWorkoutsToSave(
    found: List<DetectedWorkout>,
    newestHr: Long,
    stored: List<WorkoutRow>,
    dismissed: List<DismissedWorkout>,
    sleeps: List<SleepSession>,
): List<Pair<DetectedWorkout, List<WorkoutRow>>> = found.mapNotNull { w ->
    fun meets(start: Long, end: Long) = w.startSec < end && start < w.endSec
    val (auto, logged) = stored.filter { meets(it.startTs, it.endTs) }
        .partition { WorkoutEditing.classify(it.source) == WorkoutSource.DETECTED }
    val middle = (w.startSec + w.endSec) / 2
    val longer = auto.all { w.startSec <= it.startTs && it.endTs <= w.endSec } &&
        auto.none { it.startTs == w.startSec && it.endTs == w.endSec }
    (w to auto).takeIf {
        newestHr - w.endSec >= SETTLE_S && logged.isEmpty() && longer &&
            dismissed.none { meets(it.startTs, it.endTs) } &&
            sleeps.none { middle in it.effectiveStartTs..it.endTs }
    }
}

/**
 * Save the workouts the strap saw, without asking, the way WHOOP does. Runs after each scored strap sync.
 *
 * The bar is WHOOP's own as far as four exports show it: its unnamed "Activity" rows start at 12 minutes and
 * strain 4, and [AutoWorkoutDetector]'s rule, applied to their averages, keeps 80-96% of everything at that strain.
 */
internal suspend fun autoSaveWorkouts(context: Context, repo: WhoopRepository, deviceId: String, log: (String, TestDomain?) -> Unit) {
    if (!NoopPrefs.autoDetectWorkouts(context)) return
    val now = System.currentTimeMillis() / 1000L
    // shortcut: workouts older than this when the strap finally syncs are not saved, widen if that happens.
    val from = LocalDate.now().minusDays(2).atStartOfDay(ZoneId.systemDefault()).toEpochSecond()
    val hr = repo.hrSamplesUnion(deviceId, from, now, limit = 300_000)
    val newestHr = hr.maxOfOrNull { it.ts } ?: return
    val restingHr = repo.daysMerged(deviceId).lastOrNull { it.restingHr != null }?.restingHr
    val found = if (TestCentre.from(context).active(TestDomain.WORKOUTS)) {
        val (results, trace) = AutoWorkoutDetectorTrace.detectTrace(hr, restingHr)
        trace.forEach { log(it, TestDomain.WORKOUTS) }
        results
    } else {
        AutoWorkoutDetector.detect(hr, restingHr)
    }
    val dayBefore = from - 86_400L
    val toSave = autoWorkoutsToSave(
        found = found,
        newestHr = newestHr,
        stored = repo.workoutsAllSources(deviceId, dayBefore, now),
        dismissed = repo.dismissedDetectedUnion(deviceId),
        sleeps = repo.allSleepSessionsUnion(deviceId, dayBefore, now),
    )
    val profile = ProfileStore.from(context)
    val id = repo.computedDeviceId(deviceId)
    for ((w, replaces) in toSave) {
        // A raised heart rate in a still body is stress, a fever or a sauna.
        val motion = AutoWorkoutDetector.motionIntensityByTs(
            repo.gravitySamplesUnion(deviceId, w.startSec, w.endSec),
        ).values
        val still = motion.isNotEmpty() && motion.average() < AutoWorkoutDetector.motionConfirmMean
        log(
            "Auto workout: ${w.durationMin} min, avg ${w.avgBpm} bpm, " +
                "motion ${if (motion.isEmpty()) "unknown" else "%.3f".format(java.util.Locale.US, motion.average())}, " +
                if (still) "skipped (no movement)" else "saved",
            null,
        )
        if (still) continue
        val scored = ManualWorkoutRescore.scored(
            hr.filter { it.ts in w.startSec..w.endSec }, profile.toUserProfile(), profile.hrMax.toDouble(),
            restingHr?.toDouble(), NoopPrefs.effortMethod(context),
        )
        val history = repo.workoutsUnion(
            deviceId, w.startSec - WorkoutLabelSuggester.lookbackDays * 86_400L, w.startSec,
        )
        repo.saveDetectedWorkout(
            WorkoutRow(
                deviceId = id,
                startTs = w.startSec,
                endTs = w.endSec,
                sport = WorkoutLabelSuggester.suggest(w.startSec, w.avgBpm, w.durationMin, history) ?: "detected",
                source = id,
                durationS = (w.endSec - w.startSec).toDouble(),
                energyKcal = scored?.kcal,
                avgHr = w.avgBpm,
                maxHr = w.peakBpm,
                strain = scored?.strain,
            ),
            replaces,
        )
    }
}

/**
 * Workouts from the strap (logged and auto-saved) and both phone health stores, once each. The strap's rows are
 * read across every id it has had, and a session recorded twice keeps its richer copy (#814, #687).
 */
internal suspend fun WhoopRepository.workoutsAllSources(activeDeviceId: String, from: Long, to: Long): List<WorkoutRow> =
    WorkoutEditing.dedupCrossSource(
        workoutsUnion(activeDeviceId, from, to) +
            detectedWorkoutsUnion(activeDeviceId, from, to) +
            workouts("apple-health", from, to) +
            workouts("health-connect", from, to),
    )
