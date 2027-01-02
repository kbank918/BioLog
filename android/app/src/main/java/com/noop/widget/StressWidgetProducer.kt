package com.noop.widget

import com.noop.analytics.DaytimeStress
import com.noop.analytics.StressPoint
import com.noop.data.WhoopRepository
import com.noop.ui.stressLocalDayWindowContaining
import com.noop.ui.workoutsAllSources
import java.time.Instant
import java.time.ZoneId
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * The stress curve of the last 24 hours for every surface: the Stress page, the Today card and the home-screen
 * widget. It used to start at midnight, so just after midnight there was almost nothing to see.
 *
 * THE GATE IS THE POINT. Scoring a day reads today's heart rate and gravity, up to 200 000 rows each, and the
 * widget asks on a repeating tick. So nothing is read until [WhoopRepository.hrUnionFingerprint] or the day's
 * sleeps say something moved: a COUNT and a MAX per source plus a handful of sleep rows, and on an idle tick
 * the previous curve is the answer.
 */
internal object StressWidgetProducer {

    /** The half-hour [points] for drawing, the [hours] behind them for counting, and the local day they end on. */
    data class Curve(val points: List<StressPoint>, val hours: List<StressPoint>, val epochDay: Long)

    /** One caller at a time: four reach this producer, and the ones that wait take the first one's answer. */
    private val gate = Mutex()
    private var curveMemo: Pair<String, Curve>? = null
    private var earlierMemo: Pair<String, List<Double>>? = null

    /** How far back the curve reaches. A surface that shows less cuts it with `StressTrace.lastHours`. */
    private const val WINDOW_SECONDS: Long = 86_400L

    /** How far back "usual" looks. WHOOP says it compares with 14 days too. */
    private const val HISTORY_SECONDS: Long = 14L * 86_400L

    /** How soon a FAILED attempt may be retried. Short, because the widget is blank until it succeeds. */
    const val RESCORE_RETRY_MS: Long = 60L * 1000L

    /**
     * How often a live surface should ask for today's curve again.
     *
     * Lives here rather than in one caller because more than one surface has to keep step: the
     * connection service scores on it for the widget, and the Today card now refreshes on it too
     * (#2144). Before that the card scored once, when its LaunchedEffect keys last moved, and none
     * of those keys track incoming heart rate, so a card left open drifted hours behind the Stress
     * screen, which scores when you open it. Two surfaces, one producer, and the only difference
     * between them was when each last asked.
     *
     * Matched to the data rather than to the stream: the curve resolves to half-hours, so asking
     * more often than this buys nothing and costs a day of heart-rate rows every time, the memo
     * being no help while a strap is streaming into the window it fingerprints.
     */
    const val RESCORE_INTERVAL_MS: Long = 15L * 60L * 1000L

    /**
     * The stamp to keep after an attempt, given what that attempt actually produced (#2120).
     *
     * The caller stamps BEFORE it reads, deliberately: stamping inside the placement branch would leave
     * the gate open for everyone without the widget, so the placement check, which crosses into
     * GlanceAppWidgetManager, would run on every emission of a collector driven by live heart rate. The
     * cost of that choice was that an attempt producing NOTHING still spent the whole interval, so a
     * transient miss left a placed widget blank for fifteen minutes and the wearer fixed it by opening
     * the app. This decides what the stamp becomes once the outcome is known.
     *
     *  - produced a curve: keep [nowMs]. Nothing is wrong, take the full interval.
     *  - [widgetPlaced] FALSE, a settled no: also keep [nowMs]. Producing nothing is the RIGHT answer,
     *    and retrying sooner would re-run the placement check on a hot collector, which is precisely
     *    what the early stamp exists to prevent.
     *  - a placed widget whose read came back null: rewind so the next attempt is [retryMs] away rather
     *    than a full interval. Not zero, because the other half of the caller's reasoning is that a
     *    failing pass must not retry on the very next sample; a short floor honours both.
     *  - [widgetPlaced] NULL, the host did not answer: rewind as well, and this is the case the report is
     *    really about. The placement check fails closed, so a transient miss arrives as the same `false`
     *    a settled no does, and spending the interval on it leaves a placed widget blank.
     */
    fun stampAfterAttempt(
        nowMs: Long,
        producedCurve: Boolean,
        widgetPlaced: Boolean?,
        intervalMs: Long,
        retryMs: Long = RESCORE_RETRY_MS,
    ): Long {
        if (producedCurve || widgetPlaced == false) return nowMs
        // Rewind so `shouldRescore` turns true again after `retryMs`, never sooner than that floor.
        return nowMs - (intervalMs - retryMs).coerceAtLeast(0L)
    }

    /**
     * Whether a background tick should rescore, given when it last did.
     *
     * The service's collector runs on `ble.state`, which moves at the live heart-rate rate, while
     * scoring reads a day of heart-rate rows. The memo inside [todayCurve] cannot absorb that on its
     * own: its fingerprint is the day's heart rate, which is exactly what changes on every one of
     * those emissions, so a streaming strap misses the memo every time.
     *
     * [lastScoreAtMs] of 0 means "not yet this process", and any real wall clock is far past the
     * interval, so the first tick after a launch always scores rather than waiting out a window.
     */
    fun shouldRescore(nowMs: Long, lastScoreAtMs: Long, intervalMs: Long): Boolean =
        nowMs - lastScoreAtMs >= intervalMs

    /**
     * The curve up to now, recomputed only when its heart rate, sleep or activities have moved since the last call.
     *
     * Returns null when there is no device to read, which is the one case a caller must not treat as
     * "today scored nothing": a null means "say nothing about stress in this push", and the widget
     * keeps whatever it already had.
     */
    suspend fun todayCurve(
        repo: WhoopRepository,
        deviceId: String?,
        nowSeconds: Long = System.currentTimeMillis() / 1000L,
        zone: ZoneId = ZoneId.systemDefault(),
    ): Curve? = withContext(Dispatchers.Default) {
        // OFF the caller's dispatcher: one caller is a LaunchedEffect body, and Room moves the queries off the
        // main thread but not the merge and the scoring.
        if (deviceId.isNullOrBlank()) return@withContext null
        runCatching {
            gate.withLock {
                val window = stressLocalDayWindowContaining(nowSeconds, zone)
                // "Usual" still ends at midnight, so it is worked out once a day and not with every step.
                val dayStart = window.fromEpochSecond
                // Stepped by the hour, so the memo below holds between two steps.
                val from = Math.floorDiv(nowSeconds - WINDOW_SECONDS, DaytimeStress.bucketSeconds) *
                    DaytimeStress.bucketSeconds
                val sleep = sleeps(repo, deviceId, dayStart, nowSeconds)
                // shortcut: the widget worker's stored gate does not look at activities, so one added by hand reaches
                // the home-screen widget with the next heart rate. Add them to `storedFingerprint` if that is too late.
                val workouts = repo.workoutsAllSources(deviceId, from, nowSeconds).map { it.startTs..it.endTs }
                // The source ids are part of the fingerprint, so switching straps cannot replay the other's curve.
                val key = "$from|$sleep|$workouts|" + repo.hrUnionFingerprint(deviceId, from, nowSeconds)
                curveMemo?.let { (seen, curve) -> if (seen == key) return@withLock curve }

                // A stored 0 means "no pulse found" (strap off the wrist). The history below leaves those out too.
                val hr = repo.hrSamplesUnion(deviceId, from, nowSeconds, limit = 200_000).filter { it.bpm > 0 }
                // Too little to score is an EMPTY curve, not a null: it is a real answer about today, and the
                // widget should drop yesterday's line rather than keep it.
                val day = if (hr.size < DaytimeStress.minHourHrSamples) {
                    DaytimeStress.Result.EMPTY
                } else {
                    DaytimeStress.analyze(
                        hr = hr,
                        gravity = repo.gravitySamplesUnion(deviceId, from, nowSeconds, limit = 200_000),
                        sleep = sleep.filter { it.last >= from },
                        workouts = workouts,
                        earlierHours = earlierHours(repo, deviceId, dayStart, sleep.filter { it.first < dayStart }),
                        tzOffsetSeconds =
                            zone.rules.getOffset(Instant.ofEpochSecond(nowSeconds)).totalSeconds.toLong(),
                    )
                }
                Curve(day.timeline, day.hours, window.day.toEpochDay()).also { curveMemo = key to it }
            }
        }.getOrNull()
    }

    /**
     * Every sleep that can matter to today's curve: today's own, and those of the days behind "usual". One day
     * further back than that history, for the sleep that began the evening before it.
     */
    suspend fun sleeps(repo: WhoopRepository, deviceId: String, dayStart: Long, nowSeconds: Long): List<LongRange> {
        val from = dayStart - HISTORY_SECONDS - 86_400L
        return (
            repo.sleepSessionsUnion(deviceId, from, nowSeconds) +
                repo.computedSleepSessionsUnion(deviceId, from, nowSeconds)
            ).map { it.effectiveStartTs..it.endTs }
    }

    /**
     * Mean awake heart rate of each hour on the 14 days before [dayStart].
     *
     * shortcut: kept for the day unless a sleep before today changes, so heart rate that syncs in late for an
     * earlier day counts from the next day on. Add its fingerprint to the key if that ever matters.
     */
    private suspend fun earlierHours(
        repo: WhoopRepository,
        deviceId: String,
        dayStart: Long,
        sleep: List<LongRange>,
    ): List<Double> {
        val key = "$deviceId|$dayStart|$sleep"
        earlierMemo?.let { (seen, hours) -> if (seen == key) return hours }
        // Five-minute means, averaged by the database: fourteen days of raw rows would be over a million.
        return repo.hrBucketsUnion(deviceId, dayStart - HISTORY_SECONDS, dayStart - 1L)
            .filter { five -> sleep.none { five.bucket in it } }
            .groupBy { Math.floorDiv(it.bucket, DaytimeStress.bucketSeconds) }
            .map { (_, hour) -> hour.map { it.avgBpm }.average() }
            .also { earlierMemo = key to it }
    }

    /** Drops the memos so a test starts from a known state. */
    fun resetForTest() {
        curveMemo = null
        earlierMemo = null
    }
}
