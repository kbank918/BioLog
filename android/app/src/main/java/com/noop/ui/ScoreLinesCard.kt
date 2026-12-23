package com.noop.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.data.DailyMetric
import java.time.LocalDate
import kotlin.math.roundToInt

/** One date on [ScoreLinesCard]: a day, or the average of the week or month that starts on [day]. All 0-100. */
internal data class ScoreSlot(val day: String, val recovery: Double?, val sleep: Double?, val strain: Double?)

/** Every date of the [range] that ends on [latest], so the three lines share one time axis even where one of
 *  them has no reading. Empty dates at either end are left off. */
internal fun scoreSlots(
    range: ChartRange,
    latest: LocalDate,
    days: List<DailyMetric>,
    sleepByDay: Map<String, Double>,
): List<ScoreSlot> {
    val from = range.start(latest)
    val shown = days.filter { it.day >= from.toString() && it.day <= latest.toString() }
    fun line(value: (DailyMetric) -> Double?) =
        range.points(shown.mapNotNull { d -> value(d)?.let { d.day to it } }).toMap()
    val recovery = line { it.recovery }
    val sleep = line { sleepByDay[it.day] }
    val strain = line { it.strain }
    return generateSequence(from) {
        when (range) {
            ChartRange.WEEK -> it.plusWeeks(1)
            ChartRange.YEAR -> it.plusMonths(1)
            else -> it.plusDays(1)
        }
    }.takeWhile { !it.isAfter(latest) }
        .map { it.toString() }
        .map { ScoreSlot(it, recovery[it], sleep[it], strain[it]) }
        .toList()
        .dropWhile { it.isEmpty }.dropLastWhile { it.isEmpty }
}

private val ScoreSlot.isEmpty get() = recovery == null && sleep == null && strain == null

/**
 * Recovery, Strain and Sleep on one 0-100 axis, to see how they move together. The numbers above the chart are
 * the averages until a date is touched, then that date's. The lines differ by dash and dots as well as colour;
 * only Recovery's dots are green, yellow or red.
 */
@Composable
internal fun ScoreLinesCard(
    slots: List<ScoreSlot>,
    range: ChartRange,
    effortScale: EffortScale,
    modifier: Modifier = Modifier,
) {
    if (slots.size < 2) return
    var picked by remember(slots) { mutableStateOf<Int?>(null) }
    val at = picked?.let { slots[it] }
    fun shown(value: (ScoreSlot) -> Double?): Double? =
        if (at != null) value(at) else slots.mapNotNull(value).takeIf { it.isNotEmpty() }?.average()
    val recovery = shown { it.recovery }
    val strain = shown { it.strain }
    val sleep = shown { it.sleep }
    val title = stringResource(R.string.trends_charge_effort_rest)
    val period = at?.let { range.axisLabel(it.day) }
        ?: "${stringResource(R.string.explore_average)} · ${stringResource(range.longRes)}"

    NoopCard(modifier = modifier, padding = Metrics.cardPadding) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Column {
                Overline(title)
                Text(period, style = NoopType.footnote, color = Palette.textSecondary)
            }
            Row(Modifier.fillMaxWidth()) {
                ScoreKey(Score.RECOVERY, stringResource(R.string.trends_charge), whole(recovery), recovery, Modifier.weight(1f))
                ScoreKey(
                    Score.STRAIN, stringResource(R.string.trends_effort),
                    if (effortScale == EffortScale.WHOOP) strain?.let { UnitFormatter.effortDisplay(it, effortScale) } ?: "—"
                    else whole(strain),
                    strain, Modifier.weight(1f),
                )
                ScoreKey(Score.SLEEP, stringResource(R.string.trends_rest), whole(sleep), sleep, Modifier.weight(1f))
            }
            Row(horizontalArrangement = Arrangement.spacedBy(Metrics.space8)) {
                Column(Modifier.height(PLOT_HEIGHT), verticalArrangement = Arrangement.SpaceBetween, horizontalAlignment = Alignment.End) {
                    listOf("100", "50", "0").forEach { Text(it, style = NoopType.footnote, color = Palette.textTertiary) }
                }
                Canvas(
                    Modifier
                        .weight(1f)
                        .height(PLOT_HEIGHT)
                        .semantics {
                            contentDescription = "$title, $period: ${whole(recovery)}, ${whole(strain)}, ${whole(sleep)}"
                        }
                        .pointerInput(slots) {
                            // Tapping the marked date again goes back to the averages.
                            detectTapGestures { o -> slotAt(o.x, size.width, slots.size).let { picked = if (picked == it) null else it } }
                        }
                        .pointerInput(slots) {
                            detectHorizontalDragGestures(
                                onDragStart = { picked = slotAt(it.x, size.width, slots.size) },
                                onHorizontalDrag = { change, _ ->
                                    picked = slotAt(change.position.x, size.width, slots.size)
                                    change.consume()
                                },
                            )
                        },
                ) {
                    val pad = 8.dp.toPx()
                    fun x(i: Int) = pad + (size.width - 2 * pad) * i / (slots.size - 1)
                    fun y(v: Double) = pad + (size.height - 2 * pad) * (1f - (v / 100.0).coerceIn(0.0, 1.0).toFloat())
                    for (v in listOf(0.0, 50.0, 100.0)) {
                        drawLine(Palette.hairline, Offset(0f, y(v)), Offset(size.width, y(v)), 1.dp.toPx())
                    }
                    picked?.let {
                        drawLine(Palette.hairlineStrong, Offset(x(it), 0f), Offset(x(it), size.height), 2.dp.toPx())
                    }
                    fun points(value: (ScoreSlot) -> Double?) =
                        slots.mapIndexedNotNull { i, s -> value(s)?.let { Offset(x(i), y(it)) to it } }
                    scoreLine(Score.SLEEP, points { it.sleep }, everyDot = slots.size <= 12)
                    scoreLine(Score.STRAIN, points { it.strain }, everyDot = slots.size <= 12)
                    scoreLine(Score.RECOVERY, points { it.recovery }, everyDot = true)
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                listOf(slots.first(), slots[slots.lastIndex / 2], slots.last()).distinct().forEach {
                    Text(range.axisLabel(it.day), style = NoopType.footnote, color = Palette.textTertiary)
                }
            }
        }
    }
}

private val PLOT_HEIGHT = 180.dp

private enum class Score { RECOVERY, STRAIN, SLEEP }

private val Score.color: Color
    get() = when (this) {
        Score.RECOVERY -> Palette.textPrimary
        Score.STRAIN -> Palette.effortColor
        Score.SLEEP -> Palette.textTertiary
    }

private fun whole(v: Double?): String = v?.let { "${it.roundToInt()}" } ?: "—"

private fun slotAt(x: Float, width: Int, count: Int): Int =
    (x / width.coerceAtLeast(1) * (count - 1)).roundToInt().coerceIn(0, count - 1)

/** A name with its number, under a short piece of the line it belongs to. */
@Composable
private fun ScoreKey(score: Score, label: String, text: String, value: Double?, modifier: Modifier) {
    Column(modifier) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Metrics.space6)) {
            Canvas(Modifier.width(22.dp).height(10.dp)) {
                val y = size.height / 2
                scoreLine(score, listOf(Offset(0f, y) to null, Offset(size.width, y) to null), everyDot = false)
                if (score == Score.RECOVERY) drawCircle(recoveryVerdict(value).fill, 4.dp.toPx(), Offset(size.width / 2, y))
            }
            Text(label, style = NoopType.footnote, color = Palette.textSecondary, maxLines = 1)
        }
        Text(text, style = NoopType.chartValue, color = Palette.textPrimary, maxLines = 1)
    }
}

private fun DrawScope.scoreLine(score: Score, points: List<Pair<Offset, Double?>>, everyDot: Boolean) {
    val path = Path()
    points.forEachIndexed { i, (p, _) -> if (i == 0) path.moveTo(p.x, p.y) else path.lineTo(p.x, p.y) }
    val dash = if (score == Score.SLEEP) PathEffect.dashPathEffect(floatArrayOf(5.dp.toPx(), 4.dp.toPx())) else null
    drawPath(path, score.color, style = Stroke(2.dp.toPx(), cap = if (dash == null) StrokeCap.Round else StrokeCap.Butt, join = StrokeJoin.Round, pathEffect = dash))
    for ((p, value) in points) {
        if (value == null || (!everyDot && points.size > 1)) continue
        if (score == Score.RECOVERY) drawCircle(recoveryVerdict(value).fill, 4.dp.toPx(), p)
        else drawCircle(score.color, 3.dp.toPx(), p)
    }
}
