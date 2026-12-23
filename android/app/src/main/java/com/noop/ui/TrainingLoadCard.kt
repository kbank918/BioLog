package com.noop.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.material3.Text
import com.noop.R
import com.noop.analytics.TrainingLoadEngine
import com.noop.data.DailyMetric
import java.time.LocalDate
import java.time.temporal.ChronoUnit

/**
 * Training Load card (CTL / ATL / TSB) — the first UI surface for [TrainingLoadEngine], twin of the
 * Apple `TrainingLoadCard`. Overlays chronic load (CTL, 42-day fitness proxy) and acute load (ATL,
 * 7-day fatigue proxy) on ONE shared y-scale, so the vertical gap between the lines reads as the TSB /
 * "form" (CTL − ATL). The numbers above the chart double as its legend.
 *
 * Descriptive only: CTL/ATL/TSB never feed the Charge/Readiness score, and the load is NOOP's daily
 * Effort/strain — not TRIMP. Long-horizon by nature, so it models the full history (not the range
 * window) and shows an honest "needs N more days" state until 14+ contiguous days exist.
 */
@Composable
fun TrainingLoadCard(days: List<DailyMetric>, modifier: Modifier = Modifier) {
    // Model straight from the training-load engine — NOT the paired evaluateWithTrainingLoad, which
    // would also run the full Readiness synthesis this card never uses. DailyMetric.strain is the load.
    val (loads, estimatedDays) = remember(days) { trainingLoads(days) }
    val result = remember(loads) { TrainingLoadEngine.evaluate(loads) }
    val estimated = estimatedDays.count { it >= (result.startDay ?: "9999-12-31") }
    val latest = result.points.lastOrNull()

    val info = listOfNotNull(
        stringResource(R.string.trends_tl_established),
        if (estimated > 0) stringResource(R.string.trends_tl_estimated, estimated) else null,
    ).joinToString("\n\n")
    val subtitle = when (result.state) {
        TrainingLoadEngine.State.ESTABLISHED -> null
        TrainingLoadEngine.State.BUILDING ->
            stringResource(R.string.trends_tl_building, result.contiguousDays, TrainingLoadEngine.standard.establishedDays)
        TrainingLoadEngine.State.UNAVAILABLE -> stringResource(R.string.trends_tl_unavailable)
    }

    NoopCard(modifier = modifier) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space12)) {
            Column {
                TitleWithInfo(stringResource(R.string.trends_training_load), info, style = NoopType.headline)
                subtitle?.let { Text(it, style = NoopType.footnote, color = Palette.textTertiary) }
            }

            if (!result.isAvailable) {
                Text(
                    stringResource(
                        R.string.trends_tl_needs,
                        TrainingLoadEngine.standard.minimumDays,
                        result.contiguousDays,
                    ),
                    style = NoopType.body,
                    color = Palette.textTertiary,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.fillMaxWidth().padding(vertical = Metrics.space12),
                )
            } else {
                // The numbers are the legend.
                Row(Modifier.fillMaxWidth()) {
                    Stat(stringResource(R.string.trends_tl_legend_ctl), latest?.let { fmt(it.chronicLoad) } ?: "—", Palette.gold)
                    Stat(stringResource(R.string.trends_tl_legend_atl), latest?.let { fmt(it.acuteLoad) } ?: "—", Palette.titaniumLow)
                    Stat(stringResource(R.string.trends_tl_form), latest?.let { signed(it.balance) } ?: "—")
                }
                // One y-scale over BOTH series, so the gap between the lines is a faithful Form. It runs from
                // the lowest to the highest load: from zero, both lines squeeze into a strip at the top.
                val loads = result.points.flatMap { listOf(it.chronicLoad, it.acuteLoad) }
                Row(horizontalArrangement = Arrangement.spacedBy(Metrics.space4)) {
                    Column(Modifier.height(Metrics.compactChartHeight), verticalArrangement = Arrangement.SpaceBetween) {
                        Text(fmt(loads.max()), style = NoopType.footnote, color = Palette.textTertiary)
                        Text(fmt(loads.min()), style = NoopType.footnote, color = Palette.textTertiary)
                    }
                    TwoLineChart(
                        result.points, loads.min(), loads.max(),
                        Modifier.weight(1f).height(Metrics.compactChartHeight),
                    )
                }
            }
        }
    }
}

/** The longest run of days without a Strain that [trainingLoads] fills in. */
private const val MAX_FILLED_GAP_DAYS = 7L

/**
 * The daily loads the engine models, and which of them were estimated. Ends at the last day that has a
 * Strain, so today's still-empty row does not reset the count. A short hole (the days between a WHOOP export
 * and the first strap day) is filled with the average of the 7 days before it, which leaves the two loads
 * about where they were; a longer hole still starts a new run.
 */
internal fun trainingLoads(days: List<DailyMetric>): Pair<List<TrainingLoadEngine.DailyLoad>, List<String>> {
    val loads = ArrayList<TrainingLoadEngine.DailyLoad>()
    val estimated = ArrayList<String>()
    for (d in days.filter { it.strain != null }.sortedBy { it.day }) {
        val previous = loads.lastOrNull()?.let { LocalDate.parse(it.day) }
        val missing = previous?.let { ChronoUnit.DAYS.between(it, LocalDate.parse(d.day)) - 1 } ?: 0L
        if (previous != null && missing in 1..MAX_FILLED_GAP_DAYS) {
            val average = loads.takeLast(7).mapNotNull { it.load }.average()
            for (i in 1..missing) {
                val day = previous.plusDays(i).toString()
                loads += TrainingLoadEngine.DailyLoad(day, average)
                estimated += day
            }
        }
        loads += TrainingLoadEngine.DailyLoad(d.day, d.strain)
    }
    return loads to estimated
}

@Composable
private fun TwoLineChart(points: List<TrainingLoadEngine.Point>, minY: Double, maxY: Double, modifier: Modifier) {
    val ctl = Palette.gold
    val atl = Palette.titaniumLow
    val span = (maxY - minY).takeIf { it > 0.0 } ?: 1.0
    Canvas(modifier) {
        val n = points.size
        if (n < 2) return@Canvas
        val w = size.width
        val h = size.height
        fun path(value: (TrainingLoadEngine.Point) -> Double): Path {
            val p = Path()
            points.forEachIndexed { i, pt ->
                val x = w * i / (n - 1)
                val y = h - ((value(pt) - minY) / span).toFloat() * h
                if (i == 0) p.moveTo(x, y) else p.lineTo(x, y)
            }
            return p
        }
        drawPath(path { it.chronicLoad }, color = ctl, style = Stroke(width = 3f))
        drawPath(path { it.acuteLoad }, color = atl, style = Stroke(width = 3f))
    }
}

@Composable
private fun androidx.compose.foundation.layout.RowScope.Stat(label: String, value: String, dot: Color? = null) {
    Column(Modifier.weight(1f)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Metrics.space4)) {
            if (dot != null) Spacer(Modifier.size(8.dp).clip(CircleShape).background(dot))
            Text(label, style = NoopType.footnote, color = Palette.textSecondary)
        }
        Text(value, style = NoopType.bodyNumber, color = Palette.textPrimary)
    }
}

private fun fmt(v: Double): String = String.format(java.util.Locale.US, "%.1f", v)
private fun signed(v: Double): String = String.format(java.util.Locale.US, "%+.1f", v)
