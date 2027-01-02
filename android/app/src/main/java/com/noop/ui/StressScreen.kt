package com.noop.ui

import com.noop.R
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.noop.analytics.DaytimeStress
import com.noop.analytics.StressPoint
import com.noop.data.DailyMetric
import com.noop.widget.StressTrace
import com.noop.widget.StressWidgetProducer
import kotlin.math.exp
import kotlin.math.roundToInt
import kotlin.math.sqrt
import kotlinx.coroutines.delay

// MARK: - Stress Monitor (ported from Strand/Screens/StressView.swift)
//
// A Whoop-style "Stress Monitor": one number (stored 0–3, shown 1–10 by StressTrace.shown), a band
// (LOW/MEDIUM/HIGH), and a single plain-English line on *why*. The score is a transparent proxy for autonomic
// load, DERIVED from how today's resting HR / HRV sit against a personal 30-day
// baseline (a stored "stress" series, if present, takes priority):
//
//   zRHR = (todayRHR − meanRHR) / sdRHR        // positive when RHR is UP
//   zHRV = (meanHRV − todayHRV) / sdHRV        // positive when HRV is DOWN
//   raw  = zRHR + zHRV                          // combined autonomic load
//   stress = 3 / (1 + e^(−raw))                // 0 calm · 1.5 baseline · 3 high
//
// Bands: 0–1 LOW · 1–2 MEDIUM · 2–3 HIGH. Everything is computed live from
// `recentDays` (+ the stored series) so the math is fully inspectable — see the
// "How this is computed" card at the bottom.
//
// Source priority for today's value:
//   1. A persisted daily `stress` value from the metricSeries store ("my-whoop").
//   2. Otherwise the z-score derivation above.
// Both the hero number and the full trend line share ONE baseline so the line is
// internally comparable.

@Composable
fun StressScreen(vm: AppViewModel) {
    val days by vm.recentDays.collectAsStateWithLifecycle()

    // Stored daily "stress" values (0–3), keyed by day. Loaded once per device; the
    // metricSeries store is the Android analogue of the macOS `repo.series(key:source:)`.
    // We pull a wide range so the whole history is covered.
    var stored by remember { mutableStateOf<Map<String, Double>>(emptyMap()) }
    var storedLoaded by remember { mutableStateOf(false) }
    androidx.compose.runtime.LaunchedEffect(Unit) {
        val rows = StressLoadCancellation.read {
            vm.repo.metricSeries("my-whoop", "stress", "0000-01-01", "9999-12-31")
        }.orEmpty()
        stored = rows.associate { it.day to it.value.coerceIn(0.0, 3.0) }
        storedLoaded = true
    }

    // Today's hour-by-hour curve, from the SAME producer the Today card and the widget use, on the same
    // interval (#2144), so the three cannot disagree. Null until the first read completes. The producer
    // re-reads the day only when its heart rate or sleep has moved.
    var curve by remember { mutableStateOf<StressWidgetProducer.Curve?>(null) }
    val lifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    androidx.compose.runtime.LaunchedEffect(vm.activeStrapId, lifecycleOwner) {
        lifecycleOwner.lifecycle.repeatOnLifecycle(androidx.lifecycle.Lifecycle.State.STARTED) {
            while (true) {
                // A null is "nothing to read right now": keep the curve on screen, or say there is none yet.
                curve = StressWidgetProducer.todayCurve(vm.repo, vm.activeStrapId)
                    ?: curve
                    ?: StressWidgetProducer.Curve(emptyList(), emptyList(), epochDay = 0L)
                delay(StressWidgetProducer.RESCORE_INTERVAL_MS)
            }
        }
    }

    // Rebuild the model only when the inputs (days, stored) actually change — the
    // derivation is O(n) over the full history, so we memoize on the inputs.
    val model = remember(days, stored) { StressModel.build(days, stored) }

    LazyScreenScaffold(
        title = uiString(R.string.l10n_stress_screen_stress_bad33342),
        trailing = { InfoButton("How stress is worked out", uiString(R.string.l10n_stress_screen_we_compare_today_s_resting_heart_a9cd0955)) },
    ) {
        when {
            model == null && !storedLoaded && curve == null -> item { StressLoading() }
            else -> StressContent(model, curve)
        }
    }
}

// MARK: - Loaded content

// PERF (#scroll-jank): a [LazyListScope] extension so the 5 sections build lazily under
// [LazyScreenScaffold] (only the rows on screen are composed). Same order, the SAME
// `staggeredAppear(0..4)` indices, and the inter-section spacing is the scaffold's 20dp
// `Arrangement.spacedBy` — identical to the eager ColumnScope it replaced.
private fun androidx.compose.foundation.lazy.LazyListScope.StressContent(
    model: StressModel?,
    curve: StressWidgetProducer.Curve?,
) {
    if (model != null) {
        item { StressHeroCard(model, modifier = Modifier.staggeredAppear(0)) }
    }

    // 3 · Today's intraday timeline — when in the day stress ran high.
    // Today's HR is sufficient to render this section even before a nightly baseline exists.
    when (StressDaytimeState.resolve(curve?.hours, model != null)) {
        StressDaytimeState.Loading -> item { StressDaytimeLoading(modifier = Modifier.staggeredAppear(2)) }
        StressDaytimeState.Timeline -> item {
            StressDaytimeSection(
                requireNotNull(curve),
                modifier = Modifier.staggeredAppear(2),
            )
        }
        StressDaytimeState.Empty -> item { StressEmpty() }
        StressDaytimeState.Hidden -> Unit
    }

    if (model != null) {
        // Trend over the chosen window.
        item { StressTrendSection(model, modifier = Modifier.staggeredAppear(3)) }
    }
}

/** Intraday presentation is independent of the daily score's nightly baseline. */
internal enum class StressDaytimeState {
    Loading, Timeline, Empty, Hidden;

    companion object {
        fun resolve(hours: List<StressPoint>?, hasDailyModel: Boolean): StressDaytimeState =
            when {
                hours == null -> Loading
                hours.any { it.level != null } -> Timeline
                hasDailyModel -> Hidden
                else -> Empty
            }
    }
}

// MARK: - 1 · Hero

@Composable
private fun StressHeroCard(model: StressModel, modifier: Modifier = Modifier) {
    val spoken = uiString(R.string.stress_score_accessibility, StressTrace.formatLevel(model.score), model.band.title)
    NoopCard(modifier = modifier, padding = Metrics.space18) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space14)) {
            ScoreHero(
                value = model.score, frac = model.score / 3.0, tint = stressVerdict(model.score).fill,
                unit = uiString(R.string.stress_of_ten),
                format = StressTrace::formatLevel,
                modifier = Modifier.clearAndSetSemantics { contentDescription = spoken },
            ) { VerdictNote(model.band.title, stressVerdict(model.score), NoopType.headline) }
            Text(model.explanation, style = NoopType.subhead, color = Palette.textSecondary)
        }
    }
}

// MARK: - 3 · Daytime timeline (intraday)

/**
 * How far behind the clock the newest scored hour has to be before the timeline says so (#2144).
 *
 * An awake hour is scored once it holds [DaytimeStress.minHourHrSamples] heart-rate samples, and
 * that is the ONLY test: there is no completeness rule, so the hour in progress scores as soon as it
 * has banked enough, which on a strap streaming at roughly 1 Hz is a few minutes in. What actually
 * decides how far back the curve ends is therefore sample DENSITY, not the clock, and a strap that
 * banks history in chunks rather than streaming leaves recent hours under the bar for a while.
 *
 * So a healthy curve can end anywhere from minutes to an hour or two back depending on how the day's
 * data arrived, and a threshold here has to clear all of that to avoid crying wolf. Two and a half
 * hours is past what any of it explains, which is about where a reader starts wondering whether
 * syncing has died rather than reading the chart.
 */
private const val staleTimelineSeconds: Long = 150L * 60L

@Composable
private fun StressDaytimeSection(
    curve: StressWidgetProducer.Curve,
    modifier: Modifier = Modifier,
) {
    var shownHours by rememberStressHours()
    val points = remember(curve, shownHours) { StressTrace.lastHours(curve.points, shownHours) }
    val hours = remember(curve, shownHours) { StressTrace.lastHours(curve.hours, shownHours) }
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        NoopCard(tint = Palette.stressColor) {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("Stress through the day", style = NoopType.headline, color = Palette.textPrimary)
                    InfoButton(
                        "Stress through the day",
                        uiString(R.string.stress_timeline_caption),
                    )
                    Spacer(Modifier.weight(1f))
                    // The peak of what is DRAWN, not of the whole hours (#2144): this caption describes the picture.
                    val peak = points.filter { it.level != null }.maxByOrNull { it.level!! }
                    val peakLevel = peak?.level
                    if (peak != null && peakLevel != null) {
                        Text(
                            uiString(
                                R.string.stress_peak_summary,
                                StressTrace.formatLevel(peakLevel),
                                pointTimeLabel(peak.ts),
                            ),
                            style = NoopType.captionNumber,
                            color = stressVerdict(peakLevel).ink,
                        )
                    }
                }

                // The half-hour points, not the bare hours (#2144). Only the totals bar counts hours.
                DaytimeStressLine(points)

                // start padding matches stressYAxisWidth so labels align with the chart area.
                StressTimeRuler(points, Modifier.padding(start = stressYAxisWidth))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) { StressGapLegend(points) }
                    StressHoursPicker(shownHours) { shownHours = it }
                }

                // Where the curve actually stops, said plainly, and only when it is far enough behind
                // the clock to look broken (#2144). Sleep and movement are explained by their grey, so only a
                // stretch with too little heart rate after them counts.
                val lastKnown = points.lastOrNull()?.ts
                if (lastKnown != null &&
                    System.currentTimeMillis() / 1000L - lastKnown >= staleTimelineSeconds
                ) {
                    Text(
                        uiString(
                            R.string.l10n_stress_screen_scored_through_1_s_later_hours_fbb7d6c7,
                            pointTimeLabel(lastKnown),
                        ),
                        style = NoopType.footnote,
                        color = Palette.textTertiary,
                    )
                }
            }
        }

        // Totals bar — how the scored hours split across Calm (blue) / Moderate (green) /
        // High (amber), mirroring the README screen-9 split.
        StressTotalsBar(hours)
    }
}

/** The 12 or 24 hours the curve shows, kept across the Stress page and the Today card. */
@Composable
private fun rememberStressHours(): androidx.compose.runtime.MutableState<Int> {
    val context = LocalContext.current
    return remember { mutableStateOf(NoopPrefs.stressHours(context)) }
}

@Composable
private fun StressHoursPicker(hours: Int, onSelect: (Int) -> Unit) {
    val context = LocalContext.current
    SegmentedPillControl(
        items = listOf(12, 24),
        selection = hours,
        label = { "${it}h" },
        onSelect = {
            NoopPrefs.setStressHours(context, it)
            onSelect(it)
        },
        accessibilityLabel = "Hours shown",
    )
}

// MARK: - Today host: the intraday curve as a compact card (#2040 follow-up)

/**
 * The stress curve as a card for the Today screen, mirroring the home-screen widget.
 *
 * READ-ONLY on purpose. The Stress tab's own timeline is the interactive one, with scrubbing, a
 * crosshair and per-hour tooltips; hosting that here would put two live charts on two screens fighting
 * over the same gestures. This is the same rule the Sleep tab's hosted "Stages" card follows, where the
 * Today host mirrors only the display. The 12 or 24 hour switch is its one control, and not a chart gesture.
 *
 * Geometry comes from [StressTrace], the same pure helper the widget draws through, so the card and the
 * widget cannot disagree about where an hour sits, where the line breaks or which hours are high. Only
 * the drawing differs, because Glance has to render to a Bitmap and Compose does not.
 */
@Composable
internal fun StressTodayCard(
    curve: List<StressPoint>,
    modifier: Modifier = Modifier,
) {
    var shownHours by rememberStressHours()
    val points = remember(curve, shownHours) { StressTrace.lastHours(curve, shownHours) }
    val stats = remember(points) { StressTrace.stats(points) }
    val textTertiary = Palette.textTertiary
    val gapTone = Palette.textSecondary

    NoopCard(tint = Palette.stressColor, modifier = modifier) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                // The SAME title the Customise list offers, so what you added and what appears are
                // recognisably one thing. "Stress" alone collided with the pinned Your Cards tile,
                // which shows a number rather than this curve.
                Overline(uiString(R.string.hosted_card_stress_title), modifier = Modifier.weight(1f))
                if (stats != null) {
                    Text(
                        uiString(R.string.trends_complete_04771532, StressTrace.formatLevel(stats.peak.level ?: 0.0), pointTimeLabel(stats.peak.ts)),
                        style = NoopType.footnote,
                        color = Palette.textSecondary,
                    )
                }
            }

            if (stats == null) {
                // Honest blank until the day has an hour to score, never a flat line at zero.
                Text(
                    uiString(R.string.l10n_today_screen_calibrating_37c2c9bd),
                    style = NoopType.footnote,
                    color = textTertiary,
                )
            } else {
                Row(modifier = Modifier.fillMaxWidth()) {
                    // The FIXED 1-10 scale down the left, as the screen and the widget both draw it. An
                    // axis that moved with the day would make two days impossible to compare.
                    Column(
                        // Marked decorative: read aloud, "10 7 4 1" is four bare numbers with nothing to
                        // say what they measure. The peak and average beside the chart carry the reading,
                        // and the axis is only meaningful to someone who can see what it annotates.
                        // Glance could not do this for the widget; Compose can.
                        modifier = Modifier
                            .height(Metrics.chartHeight)
                            .clearAndSetSemantics { },
                        horizontalAlignment = Alignment.End,
                        verticalArrangement = Arrangement.SpaceBetween,
                    ) {
                        StressTrace.levelTicks().forEach {
                            Text(it.toString(), style = NoopType.footnote, color = textTertiary)
                        }
                    }
                    Spacer(Modifier.width(6.dp))
                    // The chart and its hour labels share ONE column, so the labels line up with the
                    // ink they name. As siblings of the whole row they started at the card's edge
                    // instead, shifted left of the chart by the width of the level scale (#2106).
                    // The 10.dp is the gap the labels had as a direct child of the card's column,
                    // carried over so moving them only changes WHERE they start, not how they sit.
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Canvas(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(Metrics.chartHeight),
                        ) {
                            val w = size.width
                            val h = size.height
                            if (w <= 0f || h <= 0f) return@Canvas
                            val strokeW = 2.dp.toPx()
                            drawStressGaps(points, left = 0f, top = 0f, height = h, tone = gapTone)
                            // Red at the top, yellow, then green: because the domain is fixed, vertical
                            // position IS the level, so one shader colours every run by its own score.
                            val gradient = Brush.verticalGradient(
                                *StressRamp.stops.map { (at, color) -> (1f - at) to color }.reversed().toTypedArray(),
                                startY = 0f, endY = h,
                            )

                            StressTrace.segments(points, w, h).forEach { run ->
                                if (run.isEmpty()) return@forEach
                                if (run.size == 1) {
                                    // Brushed, not a flat colour: the dot has to carry the level the same way
                                    // the line does, or a lone HIGH hour would draw the calm-day green.
                                    drawCircle(brush = gradient, radius = strokeW,
                                               center = Offset(run[0].x.coerceAtLeast(strokeW), run[0].y))
                                    return@forEach
                                }
                                val line = Path().apply {
                                    moveTo(run[0].x, run[0].y)
                                    run.drop(1).forEach { lineTo(it.x, it.y) }
                                }
                                // Closed PER RUN, so the fill cannot spread under an hour that was never
                                // scored and undo the gap the broken line exists to draw.
                                val fill = Path().apply {
                                    addPath(line)
                                    lineTo(run.last().x, h)
                                    lineTo(run[0].x, h)
                                    close()
                                }
                                drawPath(fill, brush = gradient, alpha = StrandAlpha.chartFillSoft)
                                drawPath(line, brush = gradient,
                                         style = Stroke(width = strokeW, cap = StrokeCap.Round,
                                                        join = StrokeJoin.Round))
                            }
                            // Hours in the HIGH band, dotted above the line exactly as the screen marks them.
                            StressTrace.highPoints(points, w, h).forEach {
                                drawCircle(color = StressRamp.TENSE, radius = strokeW,
                                           center = Offset(it.x, (it.y - strokeW * 2f).coerceAtLeast(strokeW)))
                            }
                        }
                        StressTimeRuler(points)
                        StressGapLegend(points)
                    }
                }

                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        uiString(R.string.l10n_stress_screen_avg_complete_9c906427, StressTrace.formatLevel(stats.mean)),
                        style = NoopType.footnote,
                        color = textTertiary,
                        modifier = Modifier.weight(1f),
                    )
                    StressHoursPicker(shownHours) { shownHours = it }
                }
            }
        }
    }
}

/**
 * First, middle and last instant under a stress chart. Evenly spread, which is only honest because the ticks
 * span the same series the chart does (#2106).
 */
@Composable
private fun StressTimeRuler(points: List<StressPoint>, modifier: Modifier = Modifier) {
    val ticks = remember(points) { StressTrace.timeTicks(points) }
    if (ticks.size < 2) return
    Row(modifier = modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        ticks.forEach { Text(pointTimeLabel(it), style = NoopType.footnote, color = Palette.textTertiary) }
    }
}

/** Shade behind the hours asleep or on the move, which lower or raise the line by themselves. [StressGapLegend] names it. */
private fun DrawScope.drawStressGaps(points: List<StressPoint>, left: Float, top: Float, height: Float, tone: Color) {
    fun band(alpha: Float, pick: (StressPoint) -> Boolean) =
        StressTrace.spans(points, size.width - left, pick).forEach { span ->
            drawRect(
                color = tone.copy(alpha = alpha),
                topLeft = Offset(left + span.start, top),
                size = Size(span.endInclusive - span.start, height),
            )
        }
    band(StrandAlpha.gapAsleep) { it.asleep }
    band(StrandAlpha.gapMoving) { it.moving }
}

@Composable
private fun StressGapLegend(points: List<StressPoint>) {
    val asleep = points.any { it.asleep }
    val moving = points.any { it.moving }
    if (!asleep && !moving) return
    Row(horizontalArrangement = Arrangement.spacedBy(Metrics.space14)) {
        if (asleep) StressGapKey(StrandAlpha.gapAsleep, uiString(R.string.l10n_sleep_screen_asleep_b9692bbe))
        if (moving) StressGapKey(StrandAlpha.gapMoving, uiString(R.string.timeline_metric_movement))
    }
}

@Composable
private fun StressGapKey(alpha: Float, label: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Metrics.space6)) {
        Box(Modifier.size(Metrics.legendSwatch).background(Palette.textSecondary.copy(alpha = alpha)))
        Text(label, style = NoopType.footnote, color = Palette.textTertiary)
    }
}

/**
 * A point's clock time, in the device's own short format: the MIDDLE of the hour it averages, never later than
 * now. The chart centres an hour on its point, so its start would put every label half an hour early.
 */
internal fun pointTimeLabel(ts: Long): String =
    java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT)
        .format(java.util.Date(minOf((ts + DaytimeStress.bucketSeconds / 2) * 1_000L, System.currentTimeMillis())))

// MARK: - Daytime autonomic-load line (gradient, same scale as the gauge)
//
// Interactive Canvas line over the scored waking hours. Tap or drag to scrub across hours
// and see the stress level at a specific time in a tooltip pill. The Y-axis shows the 1–10
// scale with hairline grid lines. Unscored hours break the line (honest gap, no interpolation).

// Width reserved for the Y-axis labels. Matches the start padding on the X-axis ruler row.
private val stressYAxisWidth = 32.dp

@Composable
private fun DaytimeStressLine(hours: List<StressPoint>) {
    val levels = remember(hours) { hours.map { it.level } }
    if (levels.size < 2) return

    var scrubFrac by remember { mutableStateOf<Float?>(null) }

    // Capture Compose colors at composition time — DrawScope lambdas run on the render thread.
    val hairline = Palette.hairline
    val textTertiary = Palette.textTertiary
    val textPrimary = Palette.textPrimary
    val gapTone = Palette.textSecondary
    val stressColor = Palette.stressColor
    val yAxisPx = with(LocalDensity.current) { stressYAxisWidth.toPx() }

    // PERF (#scroll-jank — drawing-bound): this chart is scrubbable, so a finger drag re-records the
    // whole Canvas at ~60fps. Previously every frame rebuilt the gradient line + fill Paths and the
    // axis Paint from scratch, even though only the crosshair moves. Split the chart into two layers:
    //   • a STATIC base — the axis grid/labels and the gradient line+fill — drawn via `drawWithCache`,
    //     which rebuilds the Paths + label Paint ONLY when `levels`/size change (NOT per scrub frame);
    //   • a thin DYNAMIC overlay Canvas — just the crosshair, dot and tooltip — that reads `scrubFrac`.
    // The geometry (yAxisPx, 8dp top/bot pad, yFor, stepX) is byte-identical to the old single Canvas,
    // and the two layers share the same Box bounds, so the rendered pixels are unchanged. Hoisted Paints.
    val plainFace = canvasTypeface()
    val boldFace = canvasTypeface(FontWeight.SemiBold)
    val labelPaint = remember(textTertiary) {
        android.graphics.Paint().apply {
            isAntiAlias = true
            textSize = 22f
            textAlign = android.graphics.Paint.Align.RIGHT
            color = textTertiary.toArgb()
            typeface = plainFace
        }
    }
    val tooltipPaint = remember(textPrimary) {
        android.graphics.Paint().apply {
            isAntiAlias = true
            textSize = 26f
            color = textPrimary.toArgb()
            typeface = boldFace
            textAlign = android.graphics.Paint.Align.CENTER
        }
    }

    fun DrawScope.yFor(level: Double, topPad: Float, usable: Float): Float =
        topPad + (1f - (level / 3.0).coerceIn(0.0, 1.0).toFloat()) * usable

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(100.dp)
            .clip(RoundedCornerShape(Metrics.cornerSm))
            .semantics { contentDescription = daytimeLineDescription(hours) }
            .pointerInput(hours) {
                // Touching shows the crosshair and lifting clears it.
                detectTapGestures(onPress = {
                    scrubFrac = ((it.x - yAxisPx) / (size.width - yAxisPx).coerceAtLeast(1f)).coerceIn(0f, 1f)
                    tryAwaitRelease()
                    scrubFrac = null
                })
            }
            .pointerInput(hours) {
                // Dragging sideways scrubs the hours; an up/down swipe is left for the page to scroll.
                detectHorizontalDragGestures(
                    onDragEnd = { scrubFrac = null },
                    onDragCancel = { scrubFrac = null },
                ) { change, _ ->
                    change.consume()
                    scrubFrac = ((change.position.x - yAxisPx) / (size.width - yAxisPx).coerceAtLeast(1f)).coerceIn(0f, 1f)
                }
            },
    ) {
        // STATIC base layer — axis + gradient line/fill. `drawWithCache` rebuilds the cached Paths only
        // when the chart's size or `levels` change (the cache block reads neither `scrubFrac`), so a
        // scrub drag never re-walks the run-builder or re-allocates Paths. Same draw order as before.
        Box(
            modifier = Modifier
                .matchParentSize()
                .drawWithCache {
                    val w = size.width
                    val h = size.height
                    val topPad = 8.dp.toPx()
                    val botPad = 8.dp.toPx()
                    val usable = (h - topPad - botPad).coerceAtLeast(1f)

                    // The ramp runs DOWN the chart, not across the day (#2431).
                    //
                    // This was `Brush.horizontalGradient`, the same blue/green/amber ramp the hero
                    // PipBar and the totals bar use. Those are horizontal BARS, where length carries the
                    // value, so a ramp along x is right for them. Here the value is on y, so along x it
                    // coloured by time of day instead: a calm 9pm hour drew amber and a tense 7am one
                    // drew blue. The colour said nothing about the score while looking exactly as though
                    // it did, and it contradicted the 0-1 LOW / 1-2 MEDIUM / 2-3 HIGH legend this screen
                    // prints under the chart. The iOS side moved to a vertical ramp in #2053; this one
                    // never followed.
                    //
                    // `yForC` already maps the 0-3 level onto y, so a vertical ramp over the same band
                    // makes vertical position the level. Amber at the top, blue at the bottom, matching
                    // the gauge higher up this file.
                    //
                    // The bounds are `yForC`'s own, not the whole canvas and not `h - botPad`: the
                    // canvas would sit a pad out from the level it claims at both ends, and `h - botPad`
                    // parts company with `yForC` once `usable` hits its 1px floor on a very short chart.
                    //
                    // The stops are mirrored about the midpoint (`1f - at`), which both flips the ramp
                    // and keeps the fractions. A bare colour list would be spaced EVENLY, tracking
                    // `StressRamp.color` only while the stops sit at 0/0.5/1. That matters because the
                    // lone-hour dot below is coloured by `StressRamp.color(level)` while the line is
                    // coloured by position: mirroring makes the two sample the same ramp at the same
                    // place for any spacing, so reweighting the stops later cannot quietly put the dot
                    // and the line back into disagreement.
                    val levelStops = StressRamp.stops
                        .map { (at, color) -> (1f - at) to color }
                        .reversed()
                        .toTypedArray()
                    val gradient = Brush.verticalGradient(
                        *levelStops,
                        startY = topPad,
                        endY = topPad + usable,
                    )
                    val chartLeft = yAxisPx
                    val chartW = (w - chartLeft).coerceAtLeast(1f)
                    val stepX = if (levels.size > 1) chartW / (levels.size - 1) else chartW
                    fun yForC(level: Double): Float =
                        topPad + (1f - (level / 3.0).coerceIn(0.0, 1.0).toFloat()) * usable

                    // Pre-build the gradient line + fill Paths for each contiguous run (null breaks).
                    data class Run(val fill: Path?, val line: Path?, val dot: Offset?, val dotColor: Color?)
                    val runs = ArrayList<Run>()
                    var i = 0
                    while (i < levels.size) {
                        if (levels[i] == null) { i++; continue }
                        var j = i
                        val pts = ArrayList<Offset>()
                        while (j < levels.size && levels[j] != null) {
                            pts.add(Offset(chartLeft + j * stepX, yForC(levels[j]!!)))
                            j++
                        }
                        if (pts.size >= 2) {
                            val fill = Path().apply {
                                moveTo(pts.first().x, h - botPad)
                                pts.forEach { lineTo(it.x, it.y) }
                                lineTo(pts.last().x, h - botPad)
                                close()
                            }
                            val line = Path().apply {
                                moveTo(pts.first().x, pts.first().y)
                                for (k in 1 until pts.size) lineTo(pts[k].x, pts[k].y)
                            }
                            runs.add(Run(fill, line, null, null))
                        } else if (pts.size == 1) {
                            runs.add(Run(null, null, pts.first(), StressRamp.color(levels[i]!!)))
                        }
                        i = j
                    }
                    val strokeW = 3.dp.toPx()
                    val dotR = 2.5.dp.toPx()

                    onDrawBehind {
                        if (w <= 0f || h <= 0f) return@onDrawBehind
                        drawStressGaps(hours, chartLeft, topPad, usable, gapTone)
                        // Y-axis: hairline grid lines at the band edges + their labels on the shown scale.
                        StressTrace.levelTicks().forEachIndexed { i, tick ->
                            val y = yForC(StressTrace.DOMAIN_MAX - i)
                            drawLine(color = hairline, start = Offset(chartLeft, y), end = Offset(w, y), strokeWidth = 1f)
                            drawContext.canvas.nativeCanvas.drawText(tick.toString(), chartLeft - 6f, y + 8f, labelPaint)
                        }
                        // Gradient line + fill — contiguous runs (null levels break the line).
                        runs.forEach { r ->
                            if (r.fill != null) drawPath(r.fill, brush = gradient, alpha = StrandAlpha.chartFillSoft + 0.10f)
                            if (r.line != null) drawPath(r.line, brush = gradient, style = Stroke(width = strokeW, cap = StrokeCap.Round, join = StrokeJoin.Round))
                            if (r.dot != null && r.dotColor != null) drawCircle(color = r.dotColor, radius = dotR, center = r.dot)
                        }
                    }
                },
        )

        // DYNAMIC overlay — crosshair + dot + tooltip pill, drawn only while the finger is down. A thin
        // Canvas that re-records on each scrub frame; the heavy static Paths above are untouched.
        Canvas(modifier = Modifier.matchParentSize()) {
            val w = size.width
            val h = size.height
            if (w <= 0f || h <= 0f) return@Canvas
            val frac = scrubFrac ?: return@Canvas

            val topPad = 8.dp.toPx()
            val botPad = 8.dp.toPx()
            val usable = (h - topPad - botPad).coerceAtLeast(1f)
            val chartLeft = yAxisPx
            val chartW = (w - chartLeft).coerceAtLeast(1f)
            val stepX = if (levels.size > 1) chartW / (levels.size - 1) else chartW

            val scrubIdx = (frac * (levels.size - 1)).roundToInt().coerceIn(0, levels.size - 1)
            val scrubX = chartLeft + scrubIdx * stepX
            val pt = hours[scrubIdx]

            // Dashed vertical crosshair at the selected hour.
            drawLine(
                color = textTertiary,
                start = Offset(scrubX, topPad),
                end = Offset(scrubX, h - botPad),
                strokeWidth = 1.5.dp.toPx(),
                pathEffect = PathEffect.dashPathEffect(floatArrayOf(6f, 4f)),
            )

            // Over a shaded stretch the pill also says what the wearer was doing.
            val lvl = pt.level
            val dotY = lvl?.let { yFor(it, topPad, usable) }
            if (dotY != null) {
                // Ring dot at the scrubbed point.
                drawCircle(color = stressColor, radius = 5.dp.toPx(), center = Offset(scrubX, dotY))
                drawCircle(color = Palette.tipCore, radius = 2.5.dp.toPx(), center = Offset(scrubX, dotY))
            }
            val state = when {
                pt.asleep -> uiString(R.string.l10n_sleep_screen_asleep_b9692bbe)
                pt.moving -> uiString(R.string.timeline_metric_movement)
                lvl == null -> uiString(R.string.today_no_data)
                else -> null
            }
            val label = listOfNotNull(pointTimeLabel(pt.ts), lvl?.let(StressTrace::formatLevel), state).joinToString(" · ")
            val textW = tooltipPaint.measureText(label)
            val pillPad = 10f
            val pillW = textW + pillPad * 2
            val pillH = 34f
            val pillX = (scrubX - pillW / 2f).coerceIn(chartLeft, (w - pillW).coerceAtLeast(chartLeft))
            val pillY = ((dotY ?: topPad) - pillH - 10.dp.toPx()).coerceAtLeast(topPad)
            drawRoundRect(
                color = stressColor.copy(alpha = 0.18f),
                topLeft = Offset(pillX, pillY),
                size = Size(pillW, pillH),
                cornerRadius = CornerRadius(pillH / 2),
            )
            drawContext.canvas.nativeCanvas.drawText(label, pillX + pillW / 2f, pillY + pillH * 0.68f, tooltipPaint)
        }
    }
}

private fun daytimeLineDescription(hours: List<StressPoint>): String {
    val scored = hours.mapNotNull { p -> p.level?.let { "${pointTimeLabel(p.ts)} ${StressTrace.formatLevel(it)}" } }
    if (scored.isEmpty()) return "No intraday stress data yet today."
    return "Stress: " + scored.joinToString(", ")
}

// MARK: - Time-in-band — Calm / Moderate / High split of the scored waking hours (liquid tubes)
//
// The liquid restyle of the README screen-9 totals split: instead of one stacked proportional bar, each
// band gets its OWN [LiquidTube] row filled to that band's SHARE of the day's scored hours (a genuine
// single-value 0..1 fraction per row — Calm hours / total, Moderate / total, High / total), tinted by the
// SAME StressRamp band colour (green → yellow → red). `animated = false` so the three tubes pose once and
// cost nothing per frame. The swatch + label sit on the left, the hour count on the right; the shares still
// sum to the day.

@Composable
private fun StressTotalsBar(hours: List<StressPoint>) {
    val scored = hours.filter { it.level != null }
    if (scored.isEmpty()) return

    val calm = scored.count { (it.level ?: 0.0) < 1.0 }
    val high = scored.count { (it.level ?: 0.0) >= 2.0 }
    val moderate = scored.size - calm - high
    val total = scored.size.toDouble()

    NoopCard(tint = Palette.stressColor) {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Overline("Time in band")

            TimeInBandRow(StressTotalsBand.Calm, calm, total)
            TimeInBandRow(StressTotalsBand.Moderate, moderate, total)
            TimeInBandRow(StressTotalsBand.High, high, total)
        }
    }
}

private enum class StressTotalsBand(val title: String) {
    Calm("Calm"), Moderate("Moderate"), High("High");

    /** Read on every draw: a stored colour would keep the old theme after a light/dark switch. */
    val color: Color
        get() = when (this) {
            Calm -> StressRamp.CALM
            Moderate -> StressRamp.STEADY
            High -> StressRamp.TENSE
        }
}

/** One band's share of the scored waking hours as a liquid tube row: a swatch + label on the left, the
 *  band-tinted [LiquidTube] filled to hours/total, and the hour count on the right. Posed (animated=false). */
@Composable
private fun TimeInBandRow(band: StressTotalsBand, hours: Int, total: Double) {
    val frac = if (total > 0) hours / total else 0.0
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .semantics { contentDescription = uiString(R.string.l10n_stress_screen_band_title_hours_hours_f9779fd3, band.title, hours) },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier
                .size(Metrics.legendSwatch)
                .clip(CircleShape)
                .background(if (hours > 0) band.color else Palette.surfaceInset),
        )
        Text(
            band.title,
            style = NoopType.captionNumber,
            color = if (hours > 0) band.color else Palette.textTertiary,
            modifier = Modifier.width(72.dp),
        )
        BarGauge(
            frac = frac,
            tint = band.color,
            height = Metrics.progressHeight,
            modifier = Modifier.weight(1f),
        )
        Text(
            uiString(R.string.l10n_stress_screen_hours_h_7610ac7c, hours),
            style = NoopType.captionNumber,
            color = if (hours > 0) Palette.textSecondary else Palette.textTertiary,
            textAlign = TextAlign.End,
            modifier = Modifier.width(32.dp),
        )
    }
}

// MARK: - 2 · Today's tiles (uniform grid)

// MARK: - 3 · Trend (range-controlled)

@Composable
private fun StressTrendSection(model: StressModel, modifier: Modifier = Modifier) {
    var range by remember { mutableStateOf(StressRange.Month) }
    val points = remember(model, range) { model.windowedTrend(range) }
    // #1600: derived ONCE per window, not per recomposition. `windowedTrend` now returns points rather
    // than bare values, so the two projections the card needs are mapped here beside the memo they come
    // from — otherwise each recomposition of a scrubbing chart rebuilds both lists.
    val values = remember(points) { points.map { it.value } }
    val dayLabels = remember(points) { points.map { shortDayLabel(it.day) } }

    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        if (points.size >= 2) {
            val avg = values.average()
            NoopCard(tint = Palette.stressColor) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("Stress trend", style = NoopType.headline, color = Palette.textPrimary, modifier = Modifier.weight(1f))
                        Text(
                            uiString(R.string.l10n_stress_screen_avg_complete_9c906427, StressTrace.formatLevel(avg)),
                            style = NoopType.captionNumber,
                            color = Palette.textSecondary,
                        )
                    }
                    LineChart(
                        values = values,
                        modifier = Modifier.height(Metrics.chartHeight),
                        color = Palette.accent,
                        fill = true,
                        selectionEnabled = true,
                        // #1600: the same omission the Vital Signs detail chart had — a dated daily
                        // trend that opted into selection and then had nothing to say but the number.
                        // Both lists map from the one windowed `points`, so they cannot desynchronise.
                        selectionLabels = dayLabels,
                        // #1662: one decimal, matching the average above. The default
                        // formatter collapses a value within 0.05 of an integer, so a 2.0 stress day
                        // scrubbed as "2" beside an average of "2.0".
                        formatValue = StressTrace::formatLevel,
                    )
                }
            }
            SegmentedPillControl(
                items = StressRange.entries,
                selection = range,
                label = { it.label },
                onSelect = { range = it },
            )
        } else {
            NoopCard(tint = Palette.stressColor) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(120.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        uiString(R.string.l10n_stress_screen_not_enough_recent_days_to_chart_c072bade),
                        style = NoopType.subhead,
                        color = Palette.textTertiary,
                        textAlign = TextAlign.Center,
                    )
                }
            }
        }
    }
}

// MARK: - 4 · Methodology (transparency)

// MARK: - Empty / loading states

/**
 * The intraday timeline while its read is still running (#2535).
 *
 * Unlike [StressEmpty], this says the answer is still being computed rather than already unavailable.
 * A caller waiting on the thirty-day fold needs to see which state the read is in.
 *
 * Keeps the header and the tint [StressDaytimeSection] uses, so the section does not appear out of nowhere
 * when the read lands. The height is approximate, not equal: the real card carries a chart and is taller.
 * Twin of the Swift `daytimeLoading`.
 */
@Composable
private fun StressDaytimeLoading(modifier: Modifier = Modifier) {
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        NoopCard(tint = Palette.stressColor) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(160.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    uiString(R.string.l10n_stress_screen_reading_today_s_heart_rate_7491835a),
                    style = NoopType.subhead,
                    color = Palette.textTertiary,
                    textAlign = TextAlign.Center,
                )
            }
        }
    }
}

@Composable
private fun StressLoading() {
    NoopCard {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(160.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                uiString(R.string.l10n_stress_screen_reading_your_heart_rate_variability_and_c0249246),
                style = NoopType.subhead,
                color = Palette.textTertiary,
                textAlign = TextAlign.Center,
            )
        }
    }
}

@Composable
private fun StressEmpty() {
    DataPendingNote(
        title = uiString(R.string.l10n_stress_screen_no_stress_history_yet_ec962e3c),
        body = uiString(R.string.stress_no_intraday_data),
    )
}

// MARK: - Stress band

internal enum class StressBand(val title: String, val tone: StrandTone) {
    Low("Low", StrandTone.Positive),
    Medium("Medium", StrandTone.Warning),
    High("High", StrandTone.Critical);

    companion object {
        fun forScore(score: Double): StressBand = when {
            score < 1.0 -> Low
            score < 2.0 -> Medium
            else -> High
        }
    }
}

// MARK: - Stress ramp: the same three bands as [StressBand], green, yellow and red

private object StressRamp {
    val CALM get() = Verdict.GOOD.fill
    val STEADY get() = Verdict.WATCH.fill
    val TENSE get() = Verdict.BAD.fill

    /** Flat bands cut at 1 and 2 on the 0–3 scale, so a colour never sits between two verdicts. */
    val stops: List<Pair<Float, Color>>
        get() = listOf(
            0f to CALM, 0.3333f to CALM, 0.3333f to STEADY,
            0.6666f to STEADY, 0.6666f to TENSE, 1f to TENSE,
        )

    /** Sample the ramp at a 0–3 stress score. */
    fun color(score: Double): Color = Palette.sample(stops, (score / 3.0).toFloat())
}

// MARK: - Trend range (the W/M/3M/6M/1Y/ALL window, mirroring ExploreRange)

internal enum class StressRange(val label: String, val days: Int?) {
    Week("W", 7),
    Month("M", 30),
    Quarter("3M", 90),
    Half("6M", 180),
    Year("1Y", 365),
    All("ALL", null),
}

// MARK: - Stress model (transparent: stored value OR z-score derivation)

// #753: `internal` (was file-private) so Today's pinned Stress card can build the SAME model the detail
// screen shows and read `model.score`, instead of taking the stress series' last banked row. The pinned card
// and the detail page then derive today's score identically (stored row preferred, else live RHR/HRV
// baseline) and refresh on the same data, so the pinned card never lags the detail page (e.g. a stale "2").
// The constructor stays private; only the companion `build` factory is exposed.
internal class StressModel private constructor(
    val score: Double,            // 0–3 (today)
    val band: StressBand,
    val explanation: String,
    val rhrToday: Int?,
    val hrvToday: Double?,
    val rhrDelta: Double?,        // today − baseline mean (bpm)
    val hrvDelta: Double?,        // today − baseline mean (ms)
    val fullTrend: List<TrendPoint>, // entire daily proxy history, oldest → newest
    val calmTimeValue: String,
    val calmTimeCaption: String,
    val usingStored: Boolean,     // true when today's value came from the stored series
) {
    data class TrendPoint(val day: String, val value: Double)

    /** The full daily proxy trend, sliced to the selected trailing window (count-based,
     *  matching the day budget). Falls back to ALL when the trailing slice has < 2 points.
     *
     *  #1600: returns the POINTS, not bare values. The chart needs the day beside each value to name
     *  it on the scrub read-out, and deriving the labels from a second call that re-applied this
     *  windowing — including the `size >= 2` fallback — would risk the two lists disagreeing. Charts
     *  drop mismatched selection labels SILENTLY, so that divergence would present as the read-out
     *  simply not working. One list, mapped twice at the call site, cannot desynchronise. */
    fun windowedTrend(range: StressRange): List<TrendPoint> {
        val days = range.days ?: return fullTrend
        val slice = fullTrend.takeLast(days)
        return if (slice.size >= 2) slice else fullTrend
    }

    companion object {
        /** Build from oldest→newest daily metrics plus any stored "stress" series.
         *  Returns null only when there is no usable signal at all. */
        fun build(days: List<DailyMetric>, stored: Map<String, Double>): StressModel? {
            // Carry (#543): today's own row is often vitals-less until the overnight is analyzed —
            // especially right after an app update relaunches and re-runs the pass — so score the NEWEST
            // day that actually carries usable signal (RHR/HRV, or a stored/imported stress value) instead
            // of calibrating, the same last-night carry every other Today vital uses. The predicate mirrors
            // the storedToday||derived gate below, so an imported stress-only latest day is still honored
            // (not skipped). Falls back to the last row when no day has any signal (cold start).
            val idx = days.indexOfLast {
                it.restingHr != null || it.avgHrv != null || stored.containsKey(it.day)
            }.let { if (it >= 0) it else days.size - 1 }
            if (idx < 0) return null   // no days at all
            val today = days[idx]

            // Baseline window: up to 30 days ending the day BEFORE the scored day, so it's measured
            // against its own recent past rather than itself.
            val baseline = if (idx > 0) days.subList(0, idx).takeLast(30) else emptyList()

            val rhrBase = baseline.mapNotNull { it.restingHr?.toDouble() }
            val hrvBase = baseline.mapNotNull { it.avgHrv }

            val meanRHR = mean(rhrBase)
            val sdRHR = std(rhrBase, meanRHR)
            val meanHRV = mean(hrvBase)
            val sdHRV = std(hrvBase, meanHRV)

            val rhrT = today.restingHr?.toDouble()
            val hrvT = today.avgHrv

            val derivedAvailable = (rhrT != null && meanRHR != null) || (hrvT != null && meanHRV != null)
            val storedToday = stored[today.day]
            if (storedToday == null && !derivedAvailable) return null

            val derivedToday: Double? = if (derivedAvailable) {
                squash(rawScore(rhrT, meanRHR, sdRHR, hrvT, meanHRV, sdHRV))
            } else {
                null
            }

            val s = storedToday ?: derivedToday ?: 1.5
            val usingStored = storedToday != null
            val band = StressBand.forScore(s)
            val rhrDelta = if (rhrT != null && meanRHR != null) rhrT - meanRHR else null
            val hrvDelta = if (hrvT != null && meanHRV != null) hrvT - meanHRV else null
            val explanation = explanation(band, rhrDelta, hrvDelta)

            // Full daily proxy history: stored value if present for the day, else the
            // z-score derivation against the SAME baseline so the line is comparable.
            val pts = ArrayList<TrendPoint>()
            for (d in days) {
                val v = stored[d.day]
                if (v != null) {
                    pts.add(TrendPoint(d.day, v.coerceIn(0.0, 3.0)))
                    continue
                }
                val dRHR = d.restingHr?.toDouble()
                val dHRV = d.avgHrv
                if ((dRHR == null || meanRHR == null) && (dHRV == null || meanHRV == null)) continue
                pts.add(TrendPoint(d.day, squash(rawScore(dRHR, meanRHR, sdRHR, dHRV, meanHRV, sdHRV))))
            }

            // "Calm time": share of the last 30 charted days that sat in the LOW band.
            val recent = pts.takeLast(30)
            val calmValue: String
            val calmCaption: String
            if (recent.isEmpty()) {
                calmValue = "—"
                calmCaption = "needs history"
            } else {
                val calm = recent.count { it.value < 1.0 }
                val pct = (calm.toDouble() / recent.size * 100).roundToInt()
                calmValue = "$pct%"
                calmCaption = "low-stress days · ${recent.size}d"
            }

            return StressModel(
                score = s,
                band = band,
                explanation = explanation,
                rhrToday = today.restingHr,
                hrvToday = hrvT,
                rhrDelta = rhrDelta,
                hrvDelta = hrvDelta,
                fullTrend = pts,
                calmTimeValue = calmValue,
                calmTimeCaption = calmCaption,
                usingStored = usingStored,
            )
        }

        // MARK: Stress math (pure helpers, ported from StressMath)

        private fun mean(xs: List<Double>): Double? =
            if (xs.isEmpty()) null else xs.sum() / xs.size

        /** Population standard deviation; 0 when there's no spread. */
        private fun std(xs: List<Double>, m: Double?): Double {
            if (m == null || xs.size <= 1) return 0.0
            val v = xs.sumOf { (it - m) * (it - m) } / xs.size
            return sqrt(v)
        }

        /** Combined autonomic z-score. RHR-up and HRV-down both push it positive. */
        private fun rawScore(
            rhrToday: Double?, meanRHR: Double?, sdRHR: Double,
            hrvToday: Double?, meanHRV: Double?, sdHRV: Double,
        ): Double {
            var sum = 0.0
            if (rhrToday != null && meanRHR != null && sdRHR > 0.0001) {
                sum += (rhrToday - meanRHR) / sdRHR        // up = stress
            }
            if (hrvToday != null && meanHRV != null && sdHRV > 0.0001) {
                sum += (meanHRV - hrvToday) / sdHRV        // down = stress
            }
            return sum
        }

        /** Logistic squash of the raw z-sum onto 0–3 (baseline 0 → 1.5). */
        private fun squash(raw: Double): Double =
            (3.0 / (1.0 + exp(-raw))).coerceIn(0.0, 3.0)

        private fun explanation(band: StressBand, rhrDelta: Double?, hrvDelta: Double?): String {
            val rhrUp = (rhrDelta ?: 0.0) > 1.0
            val hrvDn = (hrvDelta ?: 0.0) < -1.0
            val hrvUp = (hrvDelta ?: 0.0) > 1.0
            val rhrDn = (rhrDelta ?: 0.0) < -1.0
            return when (band) {
                StressBand.High -> when {
                    rhrUp && hrvDn -> "Resting HR is elevated and HRV is below your baseline, both classic signs of high activation. Prioritise rest, hydration and an easy day."
                    hrvDn -> "HRV has dropped well below your baseline, pointing to elevated stress or fatigue. Ease off and give your body time to recover."
                    rhrUp -> "Resting heart rate is running high versus your norm. Your body is under load today. Keep effort light."
                    else -> "Your autonomic markers are skewed toward stress today. Treat it as a recovery-focused day."
                }
                StressBand.Medium -> when {
                    rhrUp || hrvDn -> "Slightly off baseline (${if (rhrUp) "resting HR is a touch high" else "HRV is a little low"}), so you're moderately activated. Nothing alarming; just don't overreach."
                    else -> "You're sitting around your typical autonomic baseline: moderate stress, a normal, balanced day."
                }
                StressBand.Low -> when {
                    rhrDn && hrvUp -> "Resting heart rate is low and HRV is up. Your nervous system looks well-recovered and calm. A great day to push if you want to."
                    hrvUp -> "HRV is above baseline, a sign of a relaxed, well-recovered nervous system. Stress is low."
                    else -> "Resting heart rate and HRV are sitting at or below baseline: low physiological stress. You're in a calm, recovered state."
                }
            }
        }
    }
}
