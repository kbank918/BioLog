package com.noop.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Chat
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.analytics.VitalBands
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt

/** One box: the number, its verdict dot, and at most one short [note]. A null [value] draws a dash. */
internal data class HealthTile(
    val card: DashboardCard,
    val value: String?,
    val verdict: Verdict? = null,
    val note: String? = null,
)

/** The boxes that hold one reading per day, so a past day can show its own. The rest are only ever "now". */
internal val PAST_DAY_CARDS = setOf(DashboardCard.STEPS, DashboardCard.CALORIES)

/** What the number alone would hide, or null for an ordinary reading of [day]. */
internal fun vitalNote(vital: Vital, day: String?): String? = listOfNotNull(
    vital.baseCaption.takeIf { vital.isEstimate || vital.banding.band == VitalBands.Band.OUT_OF_RANGE },
    vital.asOfLabel.takeIf { vital.readingDay != day },
).joinToString(" · ").ifEmpty { null }

/** Stress names its band once it leaves Low, so the yellow or red dot is never the only sign. */
internal fun stressTile(stress: Double?, calibrating: String): HealthTile = HealthTile(
    DashboardCard.STRESS,
    stress?.let { String.format(Locale.US, "%.1f", it) },
    stressVerdict(stress),
    when {
        stress == null -> calibrating
        stressVerdict(stress) == Verdict.GOOD -> null
        else -> StressBand.forScore(stress).name
    },
)

/** Fitness Age with its verdict and the gap to the wearer's own age. */
internal fun fitnessAgeTile(fitnessAge: Double?, chronoAge: Int): HealthTile = HealthTile(
    DashboardCard.FITNESS_AGE,
    fitnessAge?.let { "${fitnessAgeBoundSymbol(it)}${it.roundToInt()} ${DashboardCard.FITNESS_AGE.unit}" },
    fitnessAgeVerdict(fitnessAge, chronoAge),
    fitnessAge?.let { ageGapNote(it, chronoAge) },
)

/** "5 years younger" than [chronoAge]. On a bound of the scale the gap is only a minimum, and a gap pointing
 *  the other way is not known at all (#2173). */
internal fun ageGapNote(fitnessAge: Double, chronoAge: Int): String? {
    val years = (chronoAge - fitnessAge).roundToInt()
    val bound = fitnessAgeBoundSymbol(fitnessAge)
    if ((bound == "≤" && years <= 0) || (bound == "≥" && years >= 0)) return null
    if (years == 0) return "About your age"
    val plus = if (bound.isEmpty()) "" else "+"
    return "${abs(years)}$plus ${yearWord(years)} ${if (years > 0) "younger" else "older"}"
}

/** The `vital_detail/<key>` page a box opens, or null when it has a screen of its own, or none (Weight). */
internal fun dashboardCardMetricKey(card: DashboardCard): String? = when (card) {
    DashboardCard.FITNESS_AGE -> "fitness_age"
    DashboardCard.VO2MAX -> "vo2max_est"
    DashboardCard.VITALITY -> "vitality"
    DashboardCard.STEPS, DashboardCard.STEPS_AVERAGE_30 -> "steps_est"
    DashboardCard.CALORIES -> "active_kcal"
    DashboardCard.STRESS, DashboardCard.HYDRATION, DashboardCard.WEIGHT,
    DashboardCard.COACH -> null
}

/**
 * Today's small numbers. A box opens its own page and the title opens Vitals. "5/6 Normal" counts every reading
 * that carries a verdict: the [picked] boxes and the [vitals], whose numbers are on the Vitals page only.
 */
@Composable
internal fun HealthMonitorCard(
    picked: List<HealthTile>,
    vitals: List<Verdict>,
    onOpenAll: () -> Unit,
    onEdit: () -> Unit,
    onOpen: (DashboardCard) -> Unit,
) {
    val judged = picked.mapNotNull { it.verdict } + vitals
    val normal = judged.count { it == Verdict.GOOD }
    NoopCard(padding = Metrics.space16) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space8)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Row(
                    modifier = Modifier.weight(1f).heightIn(min = 48.dp).clickable(onClick = onOpenAll),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        uiString(R.string.today_section_recovery_vitals),
                        style = NoopType.title2, color = Palette.textPrimary,
                        maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false),
                    )
                    Icon(
                        Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null,
                        tint = Palette.textTertiary, modifier = Modifier.size(20.dp),
                    )
                }
                if (judged.isNotEmpty()) {
                    StatePill(
                        title = uiString(R.string.today_vitals_normal, normal, judged.size),
                        tone = when {
                            normal == judged.size -> StrandTone.Positive
                            Verdict.BAD in judged -> StrandTone.Critical
                            else -> StrandTone.Warning
                        },
                    )
                }
                IconButton(onClick = onEdit) {
                    Icon(
                        Icons.Filled.Tune, tint = Palette.textSecondary, modifier = Modifier.size(20.dp),
                        contentDescription = uiString(R.string.l10n_today_screen_customise_your_cards_2428d761),
                    )
                }
            }
            HealthTileRows(picked, onOpen)
        }
    }
}

/** Boxes three to a row, or two with large text, so names are not cut. Fewer boxes than that share the width. */
@Composable
internal fun HealthTileRows(tiles: List<HealthTile>, onOpen: (DashboardCard) -> Unit) {
    val perRow = (if (LocalDensity.current.fontScale > 1.1f) 2 else 3).coerceAtMost(tiles.size.coerceAtLeast(1))
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.space8)) {
        tiles.chunked(perRow).forEach { row ->
            Row(
                modifier = Modifier.height(IntrinsicSize.Min),
                horizontalArrangement = Arrangement.spacedBy(Metrics.space8),
            ) {
                row.forEach { HealthTileBox(it, onOpen, Modifier.weight(1f).fillMaxHeight()) }
                repeat(perRow - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

@Composable
private fun HealthTileBox(tile: HealthTile, onOpen: (DashboardCard) -> Unit, modifier: Modifier) {
    val label = uiString(tile.card.titleRes)
    val isCoach = tile.card == DashboardCard.COACH
    val spoken = listOfNotNull(
        label,
        if (isCoach) null else tile.value ?: uiString(R.string.today_no_data),
        tile.note,
    ).joinToString(", ")
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(14.dp))
            .background(Palette.surfaceInset)
            // Weight has no page of its own, so it does not pretend to be a button.
            .then(if (tile.card == DashboardCard.WEIGHT) Modifier else Modifier.clickable { onOpen(tile.card) })
            .semantics(mergeDescendants = true) { contentDescription = spoken }
            .heightIn(min = 60.dp)
            .padding(horizontal = 10.dp, vertical = 9.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                label, style = NoopType.caption, color = Palette.textSecondary,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f),
            )
            VerdictDot(tile.verdict)
        }
        if (isCoach) {
            Icon(Icons.AutoMirrored.Filled.Chat, contentDescription = null, tint = Palette.accent, modifier = Modifier.size(22.dp))
        } else {
            AutoSizeValue(
                text = tile.value ?: "—",
                style = NoopType.number(18f),
                color = if (tile.value != null) Palette.textPrimary else Palette.textTertiary,
            )
        }
        tile.note?.let {
            Text(it, style = NoopType.caption, color = Palette.textSecondary, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}
