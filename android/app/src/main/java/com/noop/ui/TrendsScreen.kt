package com.noop.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.layout.Box
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.IosShare
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalView
import kotlinx.coroutines.launch
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.noop.R
import com.noop.analytics.WeeklyDigestEngine
import com.noop.data.DailyMetric
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.roundToInt
import androidx.compose.foundation.layout.width

// MARK: - Trends
//
// The longitudinal view: the week in review, one range picker, Recovery and Strain in one chart, a small
// chart each for HRV and Resting HR, the long training load, and every scored day as a calendar.
//
// Windows are taken relative to the phone's actual local day, with the macOS auto-expand
// rule: if the selected window holds zero points for a metric, the smallest larger range
// that does is used and a caption under the range picker says so.
//
// Data: full history is loaded once via repo.days("my-whoop"); until it arrives the
// reactive recentDays flow backs the charts, so the screen is never empty when data exists.
//
@Composable
fun TrendsScreen(vm: AppViewModel) {
    // Reactive cache (oldest → newest) as the immediate backing.
    val reactiveDays by vm.recentDays.collectAsStateWithLifecycle()

    // Full history loaded once for the long (1Y / ALL) ranges; falls back to the flow
    // until it lands so the screen is populated on first frame when any data exists.
    var fullHistory by remember { mutableStateOf<List<DailyMetric>?>(null) }
    LaunchedEffect(Unit) {
        // Merged: imported WHOOP days win; on-device computed days gap-fill the trends. Reads the registry's
        // ACTIVE strap id so daysMerged resolves the active-id ∪ canonical "my-whoop" union (SPINE / #814) ,
        // a re-added strap's data and the canonical import both surface; a single-WHOOP install is unchanged.
        fullHistory = vm.repo.daysMerged(vm.activeStrapId)
    }
    val days = fullHistory ?: reactiveDays

    // Effort display scale (#268) , routes the Effort small-multiple's numbers + unit. Display-only.
    val effortScale = UnitPrefs.effortScale(LocalContext.current)

    // Day-cycle sky backdrop (#698). Default ON. When off, Trends drops the liquid sky and the scaffold
    // paints the plain dark surface canvas instead. SharedPreferences isn't reactive, so this is read once
    // into local state (mirrors Today's showDayCycleBackground gate).
    val trendsCtx = LocalContext.current
    val showDayCycleBackground = remember { NoopPrefs.showDayCycleBackground(trendsCtx) }
    // Sky-behind-cards (#434 family): when on, the sky fills the whole viewport so the transparent
    // cards reveal it the whole way down, exactly like Today and the metric-detail screens.
    val skyBehindCards = remember { NoopPrefs.skyBehindCards(trendsCtx) }

    var range by remember { mutableStateOf(ChartRange.MONTH) }

    // #710 , browse previous weeks in the Week-in-review digest. 0 = the week containing today; each step
    // back is one Mon–Sun week earlier, clamped so it never runs past the earliest day we hold. The Trends
    // RANGE control above scopes the long charts; this only moves the weekly digest at the top.
    var weekOffset by remember { mutableStateOf(0) }
    // Re-clamp the offset whenever the loaded history changes (e.g. an import lands more weeks), so a
    // stored offset can never point past the new earliest week. Mirrors the iOS minWeekOffset clamp.
    val minWeekOffset = remember(days) { minWeekOffset(days) }
    LaunchedEffect(minWeekOffset) { weekOffset = weekOffset.coerceIn(minWeekOffset, 0) }

    // Resolve each metric's window ONCE per composition and reuse below , mirrors the macOS resolve(_:)
    // so caption / widened / points aren't recomputed per use. HOISTED above the lazy scaffold: these
    // are @Composable `remember` hooks, which can't run inside the LazyListScope content lambda. They're
    // cheap memoized resolves (no-ops over an empty `days`), so the empty branch below simply ignores
    // them , same as Intelligence's hoisted range/filter. Mirrors the eager body's per-composition resolve.
    val recovery = remember(days, range) { resolveMetric(days, range) { it.recovery } }
    val hrv = remember(days, range) { resolveMetric(days, range) { it.avgHrv } }
    val rhr = remember(days, range) { resolveMetric(days, range) { it.restingHr?.toDouble() } }
    val scores = remember(days, range) { scoreSlots(range, recovery.latest, days) }

    LazyScreenScaffold(
        title = stringResource(R.string.nav_trends),
        // LIQUID SKY BACKDROP (the pilot pattern — LiquidScreenSky.kt): the time-of-day liquid sky settles
        // into the theme canvas behind the header + top rows, full-bleed via the scaffold's topBackground
        // plumbing. Static (LiquidSkyStatic, inside the helper) — never an animated sky behind a scrolling
        // list. Gated on the same day-cycle pref as Today; when off, the scaffold paints the flat canvas.
        topBackground = screenBackdropSlot(showDayCycleBackground, skyBehindCards),
        // Sky-behind-cards fills the viewport so the transparent cards reveal the sky the whole way down
        // (Today / metric-detail parity — the same two prefs drive the same two behaviours everywhere).
        fullBleedBackground = screenBackdropFullBleed(showDayCycleBackground, skyBehindCards),
    ) {
        if (days.isEmpty()) {
            item { EmptyTrends() }
            return@LazyScreenScaffold
        }

        // The main card list ripples in once on appear (Reduce-Motion safe), mirroring the iOS
        // staggeredAppear sequence , each top-level section is one staggered child.

        // --- Week-in-review digest (#208) with prev/next week browsing (#710). Past weeks render in the
        // same format; the chevrons stay visible on an empty PAST week so the user can step on. ---
        item {
            Column(modifier = Modifier.staggeredAppear(index = 0)) {
                WeeklyDigestNav(
                    days = days,
                    weekOffset = weekOffset,
                    minWeekOffset = minWeekOffset,
                    onStep = { delta -> weekOffset = (weekOffset + delta).coerceIn(minWeekOffset, 0) },
                )
            }
        }

        // --- Range control ---
        item {
            Column(
                modifier = Modifier.staggeredAppear(index = 1),
                verticalArrangement = Arrangement.spacedBy(Metrics.space8),
            ) {
                SegmentedPillControl(
                    items = ChartRange.entries.filter { it != ChartRange.HOURS },
                    selection = range,
                    label = { uiString(it.labelRes) },
                    onSelect = { range = it },
                    adaptsToAvailableWidth = true,
                )
                recovery.oldCaption?.let { Text(it, style = NoopType.footnote, color = Palette.statusWarning) }
            }
        }

        // --- Recovery and Strain together: the averages of the range picked above, and how they move ---
        item {
            ScoreLinesCard(scores, range, effortScale, modifier = Modifier.staggeredAppear(index = 2))
        }

        // --- HRV and Resting HR. Recovery and Strain are the chart above. ---
        item {
            Column(
                modifier = Modifier.staggeredAppear(index = 3),
                verticalArrangement = Arrangement.spacedBy(Metrics.gap),
            ) {
                MetricTrendCard(
                    title = stringResource(R.string.trends_hrv_full), unit = "ms",
                    color = Palette.metricPurple,
                    higherIsBetter = true,
                    resolved = hrv,
                    fmt = { "${it.roundToInt()}" },
                )
                MetricTrendCard(
                    title = stringResource(R.string.trends_resting_hr_full), unit = "bpm",
                    color = Palette.metricRose,
                    higherIsBetter = false,
                    resolved = rhr,
                    fmt = { "${it.roundToInt()}" },
                )
            }
        }

        // --- Long-horizon training load (CTL/ATL/TSB). Full history, not the range window — chronic
        // load is inherently a 42-day horizon. Shows an honest "needs N more days" state until enough
        // contiguous Effort history exists. Twin of the Apple TrainingLoadCard. ---
        item {
            TrainingLoadCard(days = days, modifier = Modifier.staggeredAppear(index = 4))
        }

        // --- Every scored day, a month at a time ---
        item {
            Column(
                modifier = Modifier.staggeredAppear(index = 5),
                verticalArrangement = Arrangement.spacedBy(Metrics.gap),
            ) {
                SectionHeader(
                    uiString(R.string.l10n_health_screen_recovery_ea924f72),
                    overline = stringResource(R.string.trends_calendar),
                )
                DayScoresCalendar(days, effortScale)
            }
        }

        // --- Export trends report (#436) , the shareable offline PDF exporter. Mirrors the iOS
        // TrendsView.exportReportRow footer; the same composable Settings hosts, so both surfaces
        // offer it. Routed through NoopButton like every other CTA (no gold). ---
        item {
            Column(modifier = Modifier.staggeredAppear(index = 6)) {
                TrendsReportExportSection(vm)
            }
        }
    }
}

// MARK: - Week-in-review digest with prev/next week browsing (#710)

/**
 * The most-negative weekOffset allowed: the number of whole Mon–Sun weeks between the earliest day we
 * hold and this week. Beyond it there's no data to digest, so the back chevron disables. 0 when history
 * is empty or unparseable (so we stay on this week). `days` is oldest → newest. Mirrors iOS minWeekOffset.
 */
private fun minWeekOffset(days: List<DailyMetric>): Int {
    val earliest = days.firstOrNull()?.day ?: return 0
    val earliestMon = WeeklyDigestEngine.mondayOfWeek(earliest) ?: return 0
    val thisMon = WeeklyDigestEngine.mondayOfWeek(logicalDayKeyNow()) ?: return 0
    var off = 0
    var mon = thisMon
    // Walk weeks back until we pass the earliest week. Hard cap ~10 years so a bad date can't spin.
    while (mon > earliestMon && off > -520) {
        mon = WeeklyDigestEngine.addDays(mon, -7)
        off -= 1
    }
    return off
}

/**
 * The Week-in-review digest for the selected week, with prev/next chevrons in its header. The digest for
 * the offset week is built straight from the shared [buildWeeklyDigest] (the same builder
 * WeeklyDigestCard uses) so past weeks render in the identical format. The whole block self-hides only
 * when the WHOLE history is empty; an empty PAST week still shows the chevrons so the user can step on.
 * Mirrors iOS TrendsView.weeklyDigestNav.
 */
@Composable
private fun WeeklyDigestNav(
    days: List<DailyMetric>,
    weekOffset: Int,
    minWeekOffset: Int,
    onStep: (Int) -> Unit,
) {
    if (days.isEmpty()) return
    // Anchor day for this offset = today shifted back by weekOffset whole weeks; the engine snaps it to
    // that week's Monday. Memoised so the (cheap but non-trivial) digest rebuild only runs on a real change.
    val anchorDay = remember(weekOffset) {
        WeeklyDigestEngine.addDays(logicalDayKeyNow(), weekOffset * 7)
    }
    // #268/#463: past weeks quote Effort on the user's display scale too, same as the live card.
    val context = LocalContext.current
    val factor = effortDisplayFactor(UnitPrefs.effortScale(context))
    val digest = remember(days, anchorDay, factor) {
        buildWeeklyDigest(days, anchorDay, effortDisplayFactor = factor)
    }
    // "Share recap" capture: track the card's on-screen bounds, then draw the Compose host view + crop
    // (RecapShare.captureCropped) — the Compose-1.7 GraphicsLayer capture API isn't in this 1.6.8 build.
    val scope = rememberCoroutineScope()
    val hostView = LocalView.current
    var cardBounds by remember { mutableStateOf<Rect?>(null) }

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        WeekNavBar(
            weekOffset = weekOffset,
            minWeekOffset = minWeekOffset,
            onStep = onStep,
            onShare = if (digest.isEmpty) null else {
                {
                    val bmp = cardBounds?.let { RecapShare.captureCropped(hostView, it) }
                    if (bmp != null) scope.launch { RecapShare.share(context, bmp, anchorDay) }
                }
            },
        )
        if (digest.isEmpty) {
            DataPendingNote(
                title = stringResource(R.string.trends_no_readings_this_week),
                body = stringResource(R.string.trends_no_readings_body),
            )
        } else {
            Box(modifier = Modifier.onGloballyPositioned { cardBounds = it.boundsInRoot() }) {
                NoopCard { WeeklyDigestContent(digest = digest, compact = true) }
            }
        }
    }
}

/**
 * Prev/next week stepper. Back is clamped at the earliest week we hold; forward at this week (no future
 * weeks). Flat accent chevrons, mirroring the iOS FullDayChart day stepper (#597). [onShare] sends the week's
 * card as a picture; null when the week has nothing to share.
 */
@Composable
private fun WeekNavBar(weekOffset: Int, minWeekOffset: Int, onStep: (Int) -> Unit, onShare: (() -> Unit)?) {
    val atOldest = weekOffset <= minWeekOffset
    val atNewest = weekOffset >= 0
    val label = when {
        weekOffset == 0 -> stringResource(R.string.trends_this_week)
        weekOffset == -1 -> stringResource(R.string.trends_last_week)
        else -> pluralStringResource(R.plurals.trends_weeks_ago, -weekOffset, -weekOffset)
    }
    // liquidPress on the two week-step chevrons (the screen's tappable controls): each settles inward on
    // press, wired to the SAME interactionSource the IconButton uses for its own ripple, matching the pilot.
    val prevInteraction = remember { MutableInteractionSource() }
    val nextInteraction = remember { MutableInteractionSource() }
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // As wide as the share button at the other end, so the week stays centred.
        Spacer(Modifier.width(48.dp))
        IconButton(
            onClick = { onStep(-1) },
            enabled = !atOldest,
            interactionSource = prevInteraction,
            modifier = Modifier.liquidPress(prevInteraction),
        ) {
            Icon(
                Icons.Filled.ChevronLeft,
                contentDescription = stringResource(R.string.trends_previous_week),
                tint = if (atOldest) Palette.textTertiary else Palette.accent,
            )
        }
        Text(
            label,
            style = NoopType.headline,
            color = Palette.textPrimary,
            textAlign = TextAlign.Center,
            modifier = Modifier.weight(1f),
        )
        IconButton(
            onClick = { onStep(1) },
            enabled = !atNewest,
            interactionSource = nextInteraction,
            modifier = Modifier.liquidPress(nextInteraction),
        ) {
            Icon(
                Icons.Filled.ChevronRight,
                contentDescription = stringResource(R.string.trends_next_week),
                tint = if (atNewest) Palette.textTertiary else Palette.accent,
            )
        }
        if (onShare == null) Spacer(Modifier.width(48.dp))
        else IconButton(onClick = onShare) {
            Icon(Icons.Filled.IosShare, contentDescription = "Share recap", tint = Palette.accent, modifier = Modifier.size(20.dp))
        }
    }
}

/** One metric's window: its chart points with their axis labels. [oldCaption] is set when nothing is recent
 *  and the window ends on the newest reading instead of today. */
private data class ResolvedMetric(
    val values: List<Double>,
    val dates: List<String>,
    val latest: LocalDate,
    val oldCaption: String?,
)

/** Window on the phone's date, so an old import cannot pass for this month (#23). When that window is empty
 *  the same span is shown ending at the newest reading, and the caption says so. */
private fun resolveMetric(
    days: List<DailyMetric>,
    range: ChartRange,
    value: (DailyMetric) -> Double?,
): ResolvedMetric {
    val all = days.mapNotNull { d -> value(d)?.let { d.day to it } }
    fun window(latest: LocalDate) = range.start(latest).toString().let { from -> all.filter { it.first >= from } }
    val recent = window(LocalDate.now())
    val newest = all.lastOrNull()?.first?.let(::parseDay)
    val widened = recent.isEmpty() && newest != null
    val shown = if (widened) window(newest!!) else recent
    val points = range.points(shown)
    return ResolvedMetric(
        values = points.map { it.second },
        dates = points.map { range.axisLabel(it.first) },
        latest = if (widened) newest!! else LocalDate.now(),
        oldCaption = if (widened) {
            uiString(R.string.chart_range_caption_old, shown.size, ChartRange.DAY.axisLabel(newest.toString()))
        } else null,
    )
}

/** A TrendChip for a window's period change , green/red by whether the move is good for THIS metric. */
@Composable
private fun ChangeChip(change: Double?, higherIsBetter: Boolean?, fmt: (Double) -> String) {
    // A move that rounds to zero has no direction to colour.
    if (change == null || fmt(kotlin.math.abs(change)).toDoubleOrNull() == 0.0) return
    val sign = if (change >= 0) "+" else "−"
    val deltaText = uiString(R.string.l10n_trends_screen_sign_fmt_kotlin_math_abs_change_9ad2f71e, sign, fmt(kotlin.math.abs(change)))
    val color = when (higherIsBetter) {
        null -> Palette.textTertiary
        else -> if ((change > 0) == higherIsBetter) Palette.statusPositive else Palette.statusCritical
    }
    // Parity with iOS #967 (fix(trends): label change indicators): a "Trend" overline above the delta chip
    // so it reads as a labeled statistic beside the ChartFooter columns instead of an unlabeled pill at the
    // card edge. Overline stack + merged a11y
    // announcement ("Trend: +5") so TalkBack reads it as one statistic, not two.
    val trendLabel = stringResource(R.string.trends_trend)
    // A11y announces the label + delta as ONE statistic ("Trend: +5"), in natural case (not the visible
    // all-caps, which readers may spell out). Routed through a format resource so the label + locale-correct
    // separator (e.g. French thin space, Chinese full-width colon) are localized — a bare "$label: $delta"
    // template is both un-localizable and flagged by the i18n regression gate.
    val trendA11y = stringResource(R.string.trends_trend_a11y, deltaText)
    Column(
        modifier = Modifier.clearAndSetSemantics { contentDescription = trendA11y },
        horizontalAlignment = Alignment.Start,
    ) {
        Overline(trendLabel, color = Palette.textTertiary)
        TrendChip(text = deltaText, color = color)
    }
}

/**
 * A [LineChart] with a max/avg/min Y-axis label column and a first/mid/last date X-axis row.
 * Date strings (ISO yyyy-MM-dd) are reformatted to "d MMM"; an unparseable string falls back to
 * its raw value so a non-ISO key never blanks a label.
 */
@Composable
private fun ChartWithAxes(
    values: List<Double>,
    dates: List<String>,
    color: Color,
    formatY: (Double) -> String,
    tipColor: Color = color,
) {
    val maxV = values.max()
    val avgV = values.average()
    val minV = values.min()
    // Trend chart style (line vs bar). Read here at the single chart choke point (every trend card routes
    // through ChartWithAxes); SharedPreferences isn't reactive, but returning from Settings recomposes the
    // Trends screen, which re-reads it — the same read-on-recompose the Effort scale toggle relies on.
    val chartStyle = UnitPrefs.trendChartStyle(LocalContext.current)
    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        Column(
            modifier = Modifier.height(Metrics.compactChartHeight),
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(formatY(maxV), style = NoopType.footnote, color = Palette.textTertiary, maxLines = 1)
            Text(formatY(avgV), style = NoopType.footnote, color = Palette.textTertiary, maxLines = 1)
            Text(formatY(minV), style = NoopType.footnote, color = Palette.textTertiary, maxLines = 1)
        }
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            // The shared LineChart with a glowing "now" end-cap drawn on top , the Bevel idiom from
            // Today's OverviewHRChart. The cap reproduces LineChart's own point geometry (same
            // strokePx/topPad/bottomPad) so the dot lands exactly on the line's final sample.
            Box(modifier = Modifier.fillMaxWidth().height(Metrics.compactChartHeight)) {
                if (chartStyle == TrendChartStyle.BAR) {
                    // Bar mode: value-ramp bars from the baseline. No GlowEndCap (the "now" halo is a
                    // line idiom). selectionEnabled is OFF so BarChart mean-bins a dense window (the
                    // multi-year "ALL" span) down to the pixel width — a clean silhouette instead of a
                    // 1000-bar sub-pixel smear. The max/avg/min axis column + footer carry the numbers.
                    BarChart(
                        values = values,
                        modifier = Modifier.fillMaxSize(),
                        color = color,
                        selectionEnabled = false,
                    )
                } else {
                    LineChart(
                        values = values,
                        modifier = Modifier.fillMaxSize(),
                        color = color,
                        fill = true,
                        selectionEnabled = true,
                        // #463: the pinpoint label goes through the SAME formatter as the axis column,
                        // so a tapped Effort day can't print the stored 0-100 value beside a 0-21 axis.
                        formatValue = formatY,
                        selectionLabels = dates.map(::prettyAxisDate),
                    )
                    GlowEndCap(values = values, tipColor = tipColor)
                }
            }
            val axisLabels = trendAxisLabels(dates)
            if (axisLabels.isNotEmpty()) {
                Row(modifier = Modifier.fillMaxWidth()) {
                    axisLabels.forEach { label ->
                        Text(
                            prettyAxisDate(label.day),
                            style = NoopType.footnote,
                            color = Palette.textTertiary,
                            modifier = Modifier.weight(1f),
                            textAlign = when (label.anchor) {
                                TrendAxisAnchor.START -> TextAlign.Start
                                TrendAxisAnchor.CENTER -> TextAlign.Center
                                TrendAxisAnchor.END -> TextAlign.End
                            },
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
}

internal enum class TrendAxisAnchor { START, CENTER, END }

internal data class TrendAxisLabel(val day: String, val anchor: TrendAxisAnchor)

/** Selects date labels and pins them to the corresponding start, middle, and end of the plot. */
internal fun trendAxisLabels(dates: List<String>): List<TrendAxisLabel> = when {
    dates.size < 2 -> emptyList()
    dates.size == 2 -> listOf(
        TrendAxisLabel(dates.first(), TrendAxisAnchor.START),
        TrendAxisLabel(dates.last(), TrendAxisAnchor.END),
    )
    else -> listOf(
        TrendAxisLabel(dates.first(), TrendAxisAnchor.START),
        TrendAxisLabel(dates[dates.lastIndex / 2], TrendAxisAnchor.CENTER),
        TrendAxisLabel(dates.last(), TrendAxisAnchor.END),
    )
}

/** ISO "yyyy-MM-dd" → "d MMM"; falls back to the raw string (or "" when null) if it doesn't parse. */
private fun prettyAxisDate(day: String?): String =
    day?.let {
        runCatching { LocalDate.parse(it).format(DateTimeFormatter.ofPattern("d MMM", Locale.US)) }
            .getOrDefault(it)
    }.orEmpty()

/**
 * One Trends metric trend, rendered as a Today host card (#today-hosted-cards).
 *
 * Renders the SAME [MetricTrendCard] the Trends tab draws, so the hosted copy cannot drift into a
 * second chart of the same numbers. What it does NOT carry is the range selector: a home-screen card
 * has nowhere to put one and no obvious place to persist a per-card choice, so it takes a fixed
 * trailing month and keeps the tab's widening fallback for a wearer whose history is shorter than
 * that. The Trends tab remains where you change the window.
 *
 * Costs nothing to host. [resolveMetric] is a pure walk over the `days` list Today already holds, so
 * unlike the sleep model or the stress curve there is no read behind this and nothing to gate.
 */
@Composable
internal fun TrendHostCard(card: HostedCard, days: List<DailyMetric>, effortScale: EffortScale) {
    val range = ChartRange.MONTH
    when (card) {
        HostedCard.TREND_HRV -> MetricTrendCard(
            title = stringResource(R.string.trends_hrv_full), unit = "ms",
            color = Palette.metricPurple,
            higherIsBetter = true,
            resolved = remember(days) { resolveMetric(days, range) { it.avgHrv } },
            fmt = { "${it.roundToInt()}" },
        )
        HostedCard.TREND_RESTING_HR -> MetricTrendCard(
            title = stringResource(R.string.trends_resting_hr_full), unit = "bpm",
            color = Palette.metricRose,
            higherIsBetter = false,
            resolved = remember(days) { resolveMetric(days, range) { it.restingHr?.toDouble() } },
            fmt = { "${it.roundToInt()}" },
        )
        HostedCard.TREND_EFFORT -> MetricTrendCard(
            // Plotted values stay on the stored 0-100 scale (line shape unchanged); only the displayed
            // numbers and unit follow the Effort-scale toggle, converted inside `fmt`, exactly as the
            // Trends tab does it (#268).
            title = stringResource(R.string.trends_effort),
            unit = "/ ${UnitFormatter.effortScaleMax(effortScale)}",
            color = Palette.effortColor,
            tint = Palette.effortColor,
            tipColor = Palette.effortBright,
            higherIsBetter = null,
            resolved = remember(days) { resolveMetric(days, range) { it.strain } },
            fmt = { UnitFormatter.effortDisplay(it, effortScale) },
        )
        else -> Unit
    }
}

/** One metric over the window: its average, which way it moved, and the line. The high and low are on the axis. */
@Composable
private fun MetricTrendCard(
    title: String,
    unit: String,
    color: Color,
    resolved: ResolvedMetric,
    fmt: (Double) -> String,
    tint: Color? = null,
    tipColor: Color = color,
    higherIsBetter: Boolean? = null,
) {
    NoopCard(padding = Metrics.cardPadding, tint = tint) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.Top) {
                Column(modifier = Modifier.weight(1f)) {
                    Overline(title)
                    resolved.values.averageOrNull()?.let {
                        Text(
                            "${stringResource(R.string.trends_avg)} ${fmt(it)} $unit",
                            style = NoopType.bodyNumber,
                            color = Palette.textPrimary,
                        )
                    }
                }
                ChangeChip(periodChange(resolved.values), higherIsBetter, fmt)
            }
            if (resolved.values.size >= 2) {
                ChartWithAxes(resolved.values, resolved.dates, color, fmt, tipColor)
            } else {
                SparsePlaceholder(Metrics.compactChartHeight)
            }
        }
    }
}

/**
 * The window's trend as a signed mean-of-recent-half minus mean-of-earlier-half , drives the card's
 * TrendChip so a glance reads the direction, like Today's deltas. null for a window too short to split.
 */
private fun periodChange(values: List<Double>): Double? {
    if (values.size < 4) return null
    val mid = values.size / 2
    val earlier = values.take(mid)
    val recent = values.drop(mid)
    if (earlier.isEmpty() || recent.isEmpty()) return null
    return recent.average() - earlier.average()
}

// MARK: - Shared bits

/**
 * A glowing dot pinned to a LineChart's latest sample , the Bevel "now" end-cap (a soft halo + bright
 * core + white centre), matching Today's OverviewHRChart. Drawn as a sibling overlay so the shared
 * LineChart stays untouched; it reproduces that chart's point geometry exactly (strokePx 2.5, top/
 * bottom pad strokePx+4, finite-value min/max) so the cap sits on the curve's final point.
 */
@Composable
private fun GlowEndCap(values: List<Double>, tipColor: Color) {
    val clean = remember(values) { values.filter { it.isFinite() } }
    if (clean.size < 2) return
    Canvas(modifier = Modifier.fillMaxSize()) {
        val strokePx = 2.5f
        val topPad = strokePx + 4f
        val bottomPad = strokePx + 4f
        val minV = clean.min()
        val maxV = clean.max()
        val span = (maxV - minV).takeIf { it > 0.0 } ?: 1.0
        val usableH = (size.height - topPad - bottomPad).coerceAtLeast(1f)
        val x = size.width  // the latest point sits at the right edge
        val norm = ((clean.last() - minV) / span).toFloat().coerceIn(0f, 1f)
        val y = topPad + (1f - norm) * usableH
        val center = Offset(x, y)
        drawCircle(color = tipColor.copy(alpha = 0.30f), radius = 9f, center = center)
        drawCircle(color = tipColor.copy(alpha = 0.65f), radius = 5.5f, center = center)
        drawCircle(color = Palette.tipCore, radius = 2.4f, center = center)
    }
}

/** Inset well shown when a window has too few points to plot, mirroring sparsePlaceholder. */
@Composable
private fun SparsePlaceholder(height: Dp) {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(height)
            .clip(RoundedCornerShape(Metrics.cornerSm))
            .background(Palette.surfaceInset),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            stringResource(R.string.trends_not_enough_data),
            style = NoopType.subhead,
            color = Palette.textTertiary,
            textAlign = TextAlign.Center,
        )
    }
}

@Composable
private fun EmptyTrends() {
    DataPendingNote(
        title = stringResource(R.string.trends_empty_title),
        body = stringResource(R.string.trends_empty_body),
    )
}

// MARK: - Small numeric helpers

private fun List<Double>.averageOrNull(): Double? =
    if (isEmpty()) null else sum() / size
