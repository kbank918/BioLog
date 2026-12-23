package com.noop.ui

import android.content.Context
import com.noop.analytics.AutoWorkoutDetector
import com.noop.analytics.AutoWorkoutDetector.DetectedWorkout
import com.noop.analytics.AutoWorkoutDetectorTrace
import com.noop.analytics.ManualWorkoutRescore
import com.noop.analytics.StrainScorer
import com.noop.analytics.WorkoutLabelSuggester
import com.noop.data.DismissedWorkout
import com.noop.data.SleepSession
import com.noop.data.WhoopRepository
import com.noop.data.WorkoutRow
import com.noop.testcentre.TestCentre
import com.noop.testcentre.TestDomain
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale
import kotlin.math.roundToInt

/** Until this long after a workout, a stretch that is still building could turn out to be part of it. */
private const val SETTLE_S = AutoWorkoutDetector.mergeGapS + (AutoWorkoutDetector.minSustainedMin * 60).toLong()

/** WHOOP's unnamed "Activity" rows start at strain 4 on the 0-21 scale. */
private val MIN_STRAIN = StrainScorer.effortValueFromWhoopStrain(4.0)

/** Share of heart-rate reserve that counts as working: most of the user's WHOOP activities average more. */
private const val MIN_RESERVE = 0.30

/** Above a busy evening's heart rate. Four in five of the user's WHOOP activities average more. */
private const val HARD_RESERVE = 0.35

/** Raise this when the saving rule changes: what the old rule saved in the last days is then judged again. */
private const val RULE = 3

/** Why a found workout is not saved, or null to save it. [motion] is null when the strap sent none. */
internal fun autoWorkoutSkipReason(strain: Double?, motion: Double?): String? = when {
    // A raised heart rate in a still body is stress, a fever or a sauna.
    motion != null && motion < AutoWorkoutDetector.motionConfirmMean -> "no movement"
    strain == null || strain < MIN_STRAIN -> "too light"
    else -> null
}

/** The [hard] stretches, and the [light] ones without any: an easy hour after a walk is not part of the walk. */
internal fun trimmedToHard(light: List<DetectedWorkout>, hard: List<DetectedWorkout>): List<DetectedWorkout> =
    hard + light.filter { l -> hard.none { it.startSec < l.endSec && l.startSec < it.endSec } }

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
 * strain 4. Resting + 30 bpm alone saved too many light stretches.
 */
internal suspend fun autoSaveWorkouts(context: Context, repo: WhoopRepository, deviceId: String, log: (String, TestDomain?) -> Unit) {
    if (!NoopPrefs.autoDetectWorkouts(context)) return
    val now = System.currentTimeMillis() / 1000L
    // shortcut: workouts older than this when the strap finally syncs are not saved, widen if that happens.
    val from = LocalDate.now().minusDays(2).atStartOfDay(ZoneId.systemDefault()).toEpochSecond()
    val hr = repo.hrSamplesUnion(deviceId, from, now, limit = 300_000)
    val newestHr = hr.maxOfOrNull { it.ts } ?: return
    val restingHr = repo.daysMerged(deviceId).lastOrNull { it.restingHr != null }?.restingHr
    val profile = ProfileStore.from(context)
    fun detect(reserve: Double): List<DetectedWorkout> {
        val margin = (reserve * (profile.hrMax - (restingHr ?: AutoWorkoutDetector.defaultRestingHR))).roundToInt()
            .coerceAtLeast(AutoWorkoutDetector.elevatedMarginBPM)
        if (!TestCentre.from(context).active(TestDomain.WORKOUTS)) {
            return AutoWorkoutDetector.detect(hr, restingHr, elevatedMargin = margin)
        }
        val (results, trace) = AutoWorkoutDetectorTrace.detectTrace(hr, restingHr, elevatedMargin = margin)
        trace.forEach { log(it, TestDomain.WORKOUTS) }
        return results
    }
    fun score(w: DetectedWorkout) = ManualWorkoutRescore.scored(
        hr.filter { it.ts in w.startSec..w.endSec }, profile.toUserProfile(), profile.hrMax.toDouble(),
        restingHr?.toDouble(), NoopPrefs.effortMethod,
    )
    // A hard stretch too short to be saved by itself must not cost the longer activity around it.
    val found = trimmedToHard(
        light = detect(MIN_RESERVE),
        hard = detect(HARD_RESERVE).filter { autoWorkoutSkipReason(score(it)?.strain, motion = null) == null },
    )
    val dayBefore = from - 86_400L
    var stored = repo.workoutsAllSources(deviceId, dayBefore, now)
    if (NoopPrefs.autoWorkoutRule(context) < RULE) {
        // Renamed or logged ones have another source, so these are only rows nobody touched.
        val old = stored.filter { it.startTs >= from && WorkoutEditing.classify(it.source) == WorkoutSource.DETECTED }
        repo.forgetDetectedWorkouts(old)
        stored = stored - old.toSet()
        log("Auto workout: new rule, judging ${old.size} saved activities again", null)
    }
    val toSave = autoWorkoutsToSave(
        found = found,
        newestHr = newestHr,
        stored = stored,
        dismissed = repo.dismissedDetectedUnion(deviceId),
        sleeps = repo.allSleepSessionsUnion(deviceId, dayBefore, now),
    )
    val id = repo.computedDeviceId(deviceId)
    for ((w, replaces) in toSave) {
        val motion = AutoWorkoutDetector.motionIntensityByTs(
            repo.gravitySamplesUnion(deviceId, w.startSec, w.endSec),
        ).values.takeIf { it.isNotEmpty() }?.average()
        val scored = score(w)
        val skip = autoWorkoutSkipReason(scored?.strain, motion)
        log(
            "Auto workout: ${w.durationMin} min, avg ${w.avgBpm} bpm, " +
                "motion ${motion?.let { "%.3f".format(Locale.US, it) } ?: "unknown"}, " +
                "strain ${scored?.strain?.let { "%.0f/100".format(Locale.US, it) } ?: "unknown"}, " +
                if (skip == null) "saved" else "skipped ($skip)",
            null,
        )
        if (skip != null) continue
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
    NoopPrefs.setAutoWorkoutRule(context, RULE)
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
