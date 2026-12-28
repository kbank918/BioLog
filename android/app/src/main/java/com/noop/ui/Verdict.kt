package com.noop.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.roundToInt

/**
 * What a reading says about you. Green, yellow and red are used for this and nothing else; a null verdict
 * (steps, calories, a Strain still below its target) stays the app's one blue.
 */
internal enum class Verdict { GOOD, WATCH, BAD }

/** For shapes: rings, bars, dots. */
internal val Verdict?.fill: Color
    get() = when (this) {
        Verdict.GOOD -> Palette.recoveryColor(100.0)
        Verdict.WATCH -> Palette.recoveryColor(50.0)
        Verdict.BAD -> Palette.recoveryColor(0.0)
        null -> Palette.effortColor
    }

/** For text and thin lines, where the plain yellow is too faint on white. */
internal val Verdict?.ink: Color
    get() = when (this) {
        Verdict.GOOD -> Palette.statusPositive
        Verdict.WATCH -> Palette.statusWarning
        Verdict.BAD -> Palette.statusCritical
        null -> Palette.effortColor
    }

/** A few words about a number, with the verdict as a dot and in the colour of the words. */
@Composable
internal fun VerdictNote(text: String, verdict: Verdict?, style: TextStyle = NoopType.caption) {
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        // Level with the first line, also when the words wrap.
        val dotTop = with(LocalDensity.current) { (style.fontSize * 0.63f).toDp() } - 4.dp
        if (verdict != null) Box(Modifier.padding(top = dotTop).size(8.dp).background(verdict.fill, CircleShape))
        Text(
            text, style = if (verdict != null) style.copy(fontWeight = FontWeight.SemiBold) else style,
            color = if (verdict != null) verdict.ink else Palette.textSecondary,
        )
    }
}

/** The verdict as a dot in a tile's corner; nothing when there is no verdict. */
@Composable
internal fun VerdictDot(verdict: Verdict?) {
    if (verdict != null) Box(Modifier.size(10.dp).background(verdict.fill, CircleShape))
}

/** Higher is better: GOOD from [good], WATCH from [watch], BAD below it. */
internal fun verdictAt(value: Double?, good: Double, watch: Double): Verdict? = when {
    value == null -> null
    value >= good -> Verdict.GOOD
    value >= watch -> Verdict.WATCH
    else -> Verdict.BAD
}

/** Same cuts as [recoveryBand]. */
internal fun recoveryVerdict(score: Double?): Verdict? = verdictAt(score, good = 67.0, watch = 34.0)

/** Same cuts as [sleepScoreWord]: Good and Optimal, Fair, Poor. */
internal fun sleepVerdict(score: Double?): Verdict? = verdictAt(score, good = 70.0, watch = 50.0)

internal fun stressVerdict(score: Double?): Verdict? = score?.let {
    when (StressBand.forScore(it)) {
        StressBand.Low -> Verdict.GOOD
        StressBand.Medium -> Verdict.WATCH
        StressBand.High -> Verdict.BAD
    }
}

/** Inside the day's target is good and past it needs care. Below it the day is not over, so no verdict. */
internal fun strainVerdict(strain: Double?, recovery: Double?): Verdict? {
    val band = optimalStrainRange(recovery) ?: return null
    return when (strain?.let { strainVsTarget(it, band) }) {
        0 -> Verdict.GOOD
        1 -> Verdict.WATCH
        else -> null
    }
}

/** A Fitness Age at or under your own age is good. [age] is 0 until the profile has one. */
internal fun fitnessAgeVerdict(fitnessAge: Double?, age: Int): Verdict? =
    if (fitnessAge == null || age <= 0) null
    else if (fitnessAge.roundToInt() <= age) Verdict.GOOD else Verdict.WATCH

/** Vitality is 50 when the body age equals your own age, and higher when younger. */
internal fun vitalityVerdict(vitality: Double?): Verdict? =
    vitality?.let { if (it.roundToInt() >= 50) Verdict.GOOD else Verdict.WATCH }

/** A page's main number: [notes] on the left, the number on the right, one bar under both. A null [value] shows a dash. */
@Composable
internal fun ScoreHero(
    value: Double?,
    frac: Double,
    tint: Color,
    modifier: Modifier = Modifier,
    unit: String? = null,
    format: (Double) -> String = { it.roundToInt().toString() },
    notes: @Composable ColumnScope.() -> Unit,
) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(Metrics.space12)) {
        Row(verticalAlignment = Alignment.Bottom) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(Metrics.space4), content = notes)
            val style = NoopType.display(60f).copy(lineHeight = 60.sp)
            if (value != null) CountUpText(value = value, format = format, style = style, color = Palette.textPrimary)
            else Text("–", style = style, color = Palette.textTertiary)
            if (unit != null) {
                Text(
                    unit, style = NoopType.subhead, color = Palette.textSecondary,
                    modifier = Modifier.padding(start = Metrics.space4, bottom = Metrics.space8),
                )
            }
        }
        BarGauge(frac, tint, Modifier.fillMaxWidth(), height = 12.dp)
    }
}
