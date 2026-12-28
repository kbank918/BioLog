package com.noop.ui

import androidx.compose.foundation.layout.aspectRatio
import com.noop.R
import androidx.compose.animation.core.RepeatMode
import androidx.compose.foundation.Canvas
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoGraph
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.TextButton
import androidx.compose.ui.platform.LocalContext
import android.content.ClipData
import android.content.ClipboardManager
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import android.content.Context
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin

// MARK: - Locked component system (ported from StrandDesign/Components.swift + StrandCard.swift)
//
// Every screen composes ONLY these. Fixed dimensions + one spacing scale guarantee
// the uniform, instrument-grade look from the reference.

// MARK: - Card surface + NoopCard: a flat fill with round corners, no border and no shadow.

fun Modifier.frostedCardSurface(
    // shortcut: ignored since cards went plain white/slate, remove it with the callers that still pass one.
    @Suppress("UNUSED_PARAMETER") tint: Color? = null,
    cornerRadius: Dp = Metrics.cardRadius,
): Modifier = drawBehind {
    drawRoundRect(Palette.surfaceRaised, cornerRadius = androidx.compose.ui.geometry.CornerRadius(cornerRadius.toPx()))
}

@Composable
fun NoopCard(
    modifier: Modifier = Modifier,
    padding: Dp = Metrics.cardPadding,
    tint: Color? = null,
    content: @Composable () -> Unit,
) {
    val shape = RoundedCornerShape(Metrics.cardRadius)
    Box(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .frostedCardSurface(tint = tint, cornerRadius = Metrics.cardRadius)
            .padding(padding),
    ) {
        content()
    }
}

// MARK: - DataPendingNote — the shared "what shows now vs what needs an import" banner
//
// A NoopCard with a leading AutoGraph glyph, a bold title and a body line. Every data
// screen drops one of these in its empty/partial state so the user always knows what is
// live now and what an import will backfill. Copy is passed verbatim by the call site.

@Composable
fun DataPendingNote(title: String, body: String, modifier: Modifier = Modifier) {
    NoopCard(modifier = modifier, padding = 18.dp) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.Top,
        ) {
            Icon(
                Icons.Filled.AutoGraph,
                contentDescription = null,
                tint = Palette.accent,
                modifier = Modifier.size(20.dp),
            )
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(title, style = NoopType.headline, color = Palette.textPrimary)
                Text(body, style = NoopType.subhead, color = Palette.textSecondary)
            }
        }
    }
}

// MARK: - SyncingHistoryNote — pulsing "history sync in progress" line (#77)
//
// Shown above a screen's empty state while the strap's historical offload runs, so a half-loaded
// screen ("No nights here yet") reads as in-progress rather than final. Shows the honest live
// signal — chunks pulled so far — never a percent (total pending is unknowable from the protocol,
// so a determinate bar would lie).

@Composable
fun SyncingHistoryNote(chunks: Int, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier,
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        StatePill("Syncing strap history…", tone = StrandTone.Accent, pulsing = true)
        if (chunks > 0) {
            Text(
                uiString(R.string.l10n_components_chunks_chunks_pulled_cec186cf, chunks),
                style = NoopType.footnote,
                color = Palette.textSecondary,
            )
        }
    }
}

// MARK: - Overline: a small label over a value or a group

@Composable
fun Overline(text: String, modifier: Modifier = Modifier, color: Color = Palette.textSecondary) {
    Text(
        text = text,
        style = NoopType.overline,
        color = color,
        modifier = modifier,
    )
}

// MARK: - Section header

@Composable
fun SectionHeader(
    title: String,
    overline: String? = null,
    trailing: String? = null,
    modifier: Modifier = Modifier,
    /** What the section means, behind an "i" beside the title. */
    info: String? = null,
) {
    Column(
        modifier = modifier.fillMaxWidth(),
    ) {
        val trailingText: @Composable () -> Unit = {
            if (trailing != null) Text(trailing, style = NoopType.footnote, color = Palette.textSecondary)
        }
        if (overline != null) {
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
                Overline(overline, modifier = Modifier.weight(1f))
                trailingText()
            }
        }
        Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            TitleWithInfo(title, info, modifier = Modifier.weight(1f), style = NoopType.title2)
            if (overline == null) trailingText()
        }
    }
}

// MARK: - StrandTone (ported from StrandDesign/StatePill.swift)

enum class StrandTone {
    Neutral, Accent, Positive, Warning, Critical;

    /** Read on every use, so a light/dark switch reaches it. */
    val color: Color
        get() = when (this) {
            Neutral -> Palette.textSecondary
            Accent -> Palette.accent
            Positive -> Palette.statusPositive
            Warning -> Palette.statusWarning
            Critical -> Palette.statusCritical
        }

    /** For dots and tints, where [color]'s text step of yellow would look brown. */
    val fill: Color get() = if (this == Warning) Verdict.WATCH.fill else color
}

// MARK: - ConnectionDot — tiny status dot with optional breathing pulse halo

@Composable
fun ConnectionDot(
    tone: StrandTone = StrandTone.Positive,
    pulsing: Boolean = false,
    size: Dp = 9.dp,
    modifier: Modifier = Modifier,
) {
    Box(
        modifier = modifier.size(size),
        contentAlignment = Alignment.Center,
    ) {
        // PERF (#scroll-jank): only spin up the infinite breathing transition when the dot ACTUALLY pulses.
        // The transition lived unconditionally here, so every static (non-pulsing) ConnectionDot — and there
        // are several on Today (each StatePill, source pill, etc.) — kept a running animation-clock
        // subscription invalidating the frame, for a halo that wasn't even drawn. Hoisting it into a child
        // that's composed only when `pulsing` means a still dot does zero per-frame work. Identical visuals.
        // ...and not at all under Reduce Motion or battery saver: the halo is decoration, and an
        // infinite transition per live dot is exactly the idle per-frame work battery saver asks an app
        // to stop. A still dot still reads as live — the colour carries that. (#909)
        val renderStill = rememberPoseStill()
        if (pulsing && !renderStill) {
            PulsingDotHalo(tone = tone, size = size)
        }
        Box(
            modifier = Modifier
                .size(size)
                .clip(CircleShape)
                .background(tone.fill),
        )
    }
}

/** The breathing halo behind a LIVE [ConnectionDot]. Isolated so the infinite transition only exists while
 *  the dot is actually pulsing (a still dot creates no animation subscription — the scroll-jank fix). */
@Composable
private fun PulsingDotHalo(tone: StrandTone, size: Dp) {
    val transition = rememberInfiniteTransition(label = "dot")
    val scale by transition.animateFloat(
        initialValue = 1.0f,
        targetValue = 2.4f,
        animationSpec = infiniteRepeatable(
            animation = tween(Motion.breathPeriodMs, easing = Motion.easeInOut),
            repeatMode = RepeatMode.Reverse,
        ),
        label = uiString(R.string.l10n_components_dotscale_5bc02101),
    )
    val haloAlpha by transition.animateFloat(
        initialValue = 0.5f,
        targetValue = 0.0f,
        animationSpec = infiniteRepeatable(
            animation = tween(Motion.breathPeriodMs, easing = Motion.easeInOut),
            repeatMode = RepeatMode.Reverse,
        ),
        label = uiString(R.string.l10n_components_dothalo_3332546c),
    )
    Box(
        modifier = Modifier
            .size(size)
            .drawBehind {
                drawCircleScaled(tone.fill, scale, haloAlpha)
            },
    )
}

private fun DrawScope.drawCircleScaled(
    color: Color,
    scale: Float,
    alpha: Float,
) {
    drawCircle(color = color, radius = (size.minDimension / 2f) * scale, alpha = alpha)
}

// MARK: - StatePill — rounded pill with optional leading dot + tinted label
//
// The status chip behind SOLID / BUILDING / CALIBRATING / LIVE. The tone owns the hue:
//   • SOLID       → StrandTone.Accent/Positive — gold dot + gold@.12 fill + gold@.32 border + gold text
//   • BUILDING    → StrandTone.Warning re-valued to blue #4A90E2 by the theme lane
//   • CALIBRATING → StrandTone.Neutral — slate #8A94A4 (textTertiary world)
//   • LIVE        → gold tone + pulsing=true → the ConnectionDot grows a breathing gold halo

@Composable
fun StatePill(
    title: String,
    tone: StrandTone = StrandTone.Neutral,
    showsDot: Boolean = true,
    pulsing: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val shape = RoundedCornerShape(50)
    Row(
        modifier = modifier
            .clip(shape)
            .background(tone.fill.copy(alpha = 0.12f))
            .padding(horizontal = 10.dp, vertical = 5.dp)
            .semantics { contentDescription = title },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (showsDot) ConnectionDot(tone = tone, pulsing = pulsing, size = 7.dp)
        // A pill is a single line: ellipsize a long title (e.g. a long custom model id) instead of
        // wrapping it, so it can't eat a whole Row and squeeze a sibling control to nothing (#1074).
        Text(
            title, style = NoopType.overline.copy(letterSpacing = 0.4.sp), color = tone.color,
            maxLines = 1, overflow = TextOverflow.Ellipsis,
        )
    }
}

// MARK: - SourceBadge

@Composable
fun SourceBadge(text: String, tint: Color = Palette.accent, modifier: Modifier = Modifier) {
    val shape = RoundedCornerShape(50)
    Box(
        // The pill itself. The label used to BE this node, with `heightIn` pinning it to 18.dp — and a
        // 10.sp line box is ~13.dp, so the ~5.dp of slack all fell below the text and pushed it upward.
        // SwiftUI's twin uses `.frame(height:)`, which centres by default, so the two platforms drew the
        // same badge differently. A Box that owns the height and centres its content matches iOS and
        // keeps the label centred at any font scale.
        modifier = modifier
            // Preserve the canonical compact height at the default font scale, but grow instead of clipping
            // when Android's font scaling makes the single-line label taller.
            .heightIn(min = Metrics.sourceBadgeHeight)
            .clip(shape)
            .background(tint.copy(alpha = 0.14f))
            .padding(horizontal = Metrics.space8),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = text,
            style = NoopType.overline.copy(fontSize = 10.sp, letterSpacing = 0.5.sp),
            color = tint,
            maxLines = 1,                      // #74: e.g. "ON-DEVICE" stays on one line, never wraps the hero
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** Where a score came from. WHOOP history and this phone's own scoring are the normal sources, so only the
 *  exceptions (Oura, Apple Health, a manual entry) get a badge. */
@Composable
fun ScoreSourceBadge(text: String, tint: Color, modifier: Modifier = Modifier) {
    if (text.lowercase() !in setOf("whoop", "on-device")) SourceBadge(text, tint, modifier)
}

// MARK: - TrendChip — a small tinted delta pill with a direction arrow.
//
// A compact trend pill: an up/down/flat arrow + the delta text, tinted to [color].
// Inferred direction comes from a leading +/− in the text (else flat). Sits in the
// corner of a StatTile or beside a metric value. Mirrors StrandDesign's TrendChip.

@Composable
fun TrendChip(text: String, color: Color = Palette.textTertiary, modifier: Modifier = Modifier) {
    val t = text.trim()
    val symbol = when {
        t.startsWith("+") || t.startsWith("▲") || t.lowercase().startsWith("up") -> "▲"
        t.startsWith("-") || t.startsWith("−") || t.startsWith("▼") || t.lowercase().startsWith("down") -> "▼"
        // No sign → a plain magnitude (e.g. a workout's "874 kcal"), not a trend: show NO direction
        // glyph. Previously this fell to "–", whose leading dash read as a negative ("-874 kcal" — #41).
        else -> null
    }
    Row(
        modifier = modifier
            .clip(RoundedCornerShape(50))
            .background(color.copy(alpha = 0.14f))
            .padding(horizontal = 6.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        if (symbol != null) Text(symbol, style = NoopType.captionNumber.copy(fontSize = 8.sp, fontWeight = FontWeight.Bold), color = color)
        // Ellipsize rather than overflow if a caller constrains the chip's width (e.g. the workout
        // tiles' compactDelta path) — keeps the pill inside its share of the row (#332).
        Text(text, style = NoopType.captionNumber, color = color, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

// MARK: - StatTile — uniform fixed-height metric tile
//
// PUBLIC API unchanged (label, value, caption, accent, delta, deltaColor); an optional
// [tint] was ADDED (defaulted to the accent) so each tile reads as part of its colour
// world via a faint card wash. The delta now renders as a TrendChip.

// MARK: - AutoSizeValue — a single-line value that SHRINKS to fit instead of truncating
//
// Compose (BOM 2024.06) has no `TextAutoSize`, and the metric/workout tiles are narrow with a
// trailing sparkline or kcal chip — so a value like "1h 52m" or a tile number was ellipsizing to
// "1…" (#319/#332). This steps the font down (to a 0.6× floor, matching the Swift tile's
// minimumScaleFactor) until the text fits one line, then holds. Resets when the text/style changes.
@Composable
internal fun AutoSizeValue(
    text: String,
    style: TextStyle,
    color: Color,
    modifier: Modifier = Modifier,
    minScale: Float = 0.6f,
    textAlign: TextAlign = TextAlign.Start,
) {
    var scale by remember(text, style) { mutableStateOf(1f) }
    Text(
        text = text,
        color = color,
        style = style,
        fontSize = style.fontSize * scale,
        maxLines = 1,
        softWrap = false,
        overflow = TextOverflow.Ellipsis,
        textAlign = textAlign,
        modifier = modifier,
        onTextLayout = { result ->
            // `lineCount > 0` before asking: isLineEllipsized carries a range precondition, and this
            // composable is reached from every StatTile on every screen with a computed value, so the
            // cost of a layout that reports no lines would be an app-wide crash rather than a wrong font
            // size. One comparison buys the question away.
            val ellipsized = result.lineCount > 0 && result.isLineEllipsized(0)
            if (shouldShrinkValue(result.didOverflowWidth, ellipsized, scale, minScale)) {
                scale = maxOf(minScale, scale - 0.08f)
            }
        },
    )
}

/**
 * Whether a value laid out like this should take another step down. Pure, so the rule is testable
 * away from Compose: the composable above cannot be laid out by the plain-JVM suite, and the source
 * grep that stood here instead would have passed just as happily with the condition inverted.
 *
 * Either signal means the value did not fit. [didOverflowWidth] is what the loop originally keyed on
 * alone, and it goes false under `TextOverflow.Ellipsis` because Compose constrains the laid-out
 * paragraph to the width it was given: the ellipsis removes the evidence of the overflow it is
 * reporting. [lineEllipsized] carries that case. Keeping both means the overflow modes that DO report
 * an unconstrained width still drive the loop. (#2171, @kavemang)
 *
 * The floor is strict on purpose. At exactly [minScale] the answer is no, so a value that still does
 * not fit at 0.6x truncates rather than stepping below the size the Swift tile's minimumScaleFactor
 * pins, and the loop terminates instead of resizing on every layout pass.
 */
internal fun shouldShrinkValue(
    didOverflowWidth: Boolean,
    lineEllipsized: Boolean,
    scale: Float,
    minScale: Float,
): Boolean = (didOverflowWidth || lineEllipsized) && scale > minScale

@Composable
fun StatTile(
    label: String,
    value: String,
    modifier: Modifier = Modifier,
    caption: String? = null,
    accent: Color = Palette.textPrimary,
    delta: String? = null,
    deltaColor: Color = Palette.textTertiary,
    tint: Color? = null,
    // When true, the trailing delta chip yields width to the value instead of taking its full
    // intrinsic size. Used by narrow two-column tiles where a wide chip (e.g. "1234 kcal" or
    // "+10 vs base") would otherwise starve the reading column and clip its value. The default
    // keeps callers that have enough width exactly as they were.
    //
    // NO CALLER PASSES TRUE ANY MORE, and reach for a shorter chip before reaching for this (#2145).
    // It splits the row evenly, which starves BOTH sides once the chip is wide: the value is weighted
    // with fill = true, so it is held to exactly its share however little the chip turns out to need.
    // The stress marker tiles clipped their reading AND their chip this way. The workouts feed went
    // full width, the stress tiles shortened the chip; both then wanted the natural-width path.
    compactDelta: Boolean = false,
) {
    // Each tile borrows its accent as a faint card wash, so a metric reads as part of its
    // colour world while staying legible on the deep blue-black. Falls back to the accent.
    NoopCard(modifier = modifier.height(Metrics.tileHeight), padding = 14.dp, tint = tint ?: accent) {
        Column {
            Overline(label)
            Spacer(Modifier.weight(1f))
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                // Value takes priority width and SHRINKS to fit (down to 0.6×) rather than
                // truncating to "1…", matching the Swift tile's minimumScaleFactor (#319/#332).
                // The chip keeps its intrinsic size at the end.
                AutoSizeValue(
                    value,
                    style = NoopType.number(26f),
                    color = accent,
                    modifier = Modifier.weight(1f),
                )
                if (delta != null) {
                    Spacer(Modifier.width(8.dp))
                    // In compact mode the chip shares the row's remaining space (fill = false, so it
                    // never grows past its content) — this guarantees the weighted value column keeps
                    // its half and the primary reading remains intact beside a wide chip (#332/#492).
                    TrendChip(
                        text = delta,
                        color = deltaColor,
                        modifier = if (compactDelta) Modifier.weight(1f, fill = false) else Modifier,
                    )
                }
            }
            if (caption != null) {
                Text(
                    caption, style = NoopType.footnote, color = Palette.textTertiary,
                    maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 2.dp),
                )
            }
        }
    }
}

// MARK: - InsightCard
//
// PUBLIC API unchanged; an optional [tint] was ADDED (defaulted to the status colour)
// so the coaching card sits in the same colour world as the score it summarises.

@Composable
fun InsightCard(
    category: String,
    status: String,
    detail: String,
    modifier: Modifier = Modifier,
    statusColor: Color = Palette.accent,
    tint: Color? = null,
) {
    NoopCard(modifier = modifier, padding = 18.dp, tint = tint ?: statusColor) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Overline(category)
            Text(status, style = NoopType.title1, color = statusColor)
            Text(detail, style = NoopType.subhead, color = Palette.textSecondary)
        }
    }
}

// MARK: - SegmentedPillControl — the ONE segmented control

@Composable
fun <T> SegmentedPillControl(
    items: List<T>,
    selection: T,
    label: (T) -> String,
    onSelect: (T) -> Unit,
    modifier: Modifier = Modifier,
    // Opt-in compact mode for long option sets. The track fills its parent and gives each segment an
    // equal share instead of letting intrinsic label padding widen the surrounding card past the screen.
    // Defaulted so the shorter controls keep their existing sizing.
    adaptsToAvailableWidth: Boolean = false,
    // Per-segment availability (#943): a disabled segment stays VISIBLE (dimmed, not clickable) so the
    // control can teach that an option exists before it is usable, e.g. trend ranges that unlock as
    // history builds. Defaulted so every existing call site is untouched.
    enabled: (T) -> Boolean = { true },
    accessibilityLabel: String? = null,
) {
    val outerShape = RoundedCornerShape(14.dp)
    val scrollsForLargeText = adaptsToAvailableWidth && LocalDensity.current.fontScale > 1f
    val usesEqualWidth = adaptsToAvailableWidth && !scrollsForLargeText
    val rangeScrollState = rememberScrollState()
    // The track is a fixed-height pill; the selected pill FILLS that height so its inset is EQUAL on
    // every side (container padding 4, pill horizontal padding only). The old compact pill inside a
    // taller row left more vertical margin than horizontal — it read as off-centre. Mirrors iOS's
    // SegmentedPillControl refresh (segment height 36, pill fills it for an even inset).
    Row(
        modifier = modifier
            .selectableGroup()
            .then(if (accessibilityLabel != null) Modifier.semantics { contentDescription = accessibilityLabel } else Modifier)
            .then(if (scrollsForLargeText) Modifier.horizontalScroll(rangeScrollState) else Modifier)
            .then(if (usesEqualWidth) Modifier.fillMaxWidth() else Modifier)
            .height(44.dp)
            .clip(outerShape)
            .background(Palette.surfaceInset)
            .padding(4.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        items.forEach { item ->
            val selected = item == selection
            val itemEnabled = enabled(item)
            // The selected segment is a raised neutral chip, so colour stays reserved for the data.
            val pillShape = RoundedCornerShape(11.dp)
            val pillBg = if (selected) {
                Modifier.background(if (Palette.isLight) Palette.surfaceRaised else Color(0xFF45403B), pillShape)
            } else {
                Modifier
            }
            Box(
                modifier = Modifier
                    // Fill the track height so the pill's inset is equal top/bottom/left/right.
                    .then(if (usesEqualWidth) Modifier.weight(1f) else Modifier)
                    .fillMaxHeight()
                    .clip(pillShape)
                    .then(pillBg)
                    .selectable(
                        selected = selected,
                        enabled = itemEnabled,
                        role = Role.Tab,
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null,
                        onClick = { onSelect(item) },
                    )
                    .padding(horizontal = if (usesEqualWidth) Metrics.space4 else 12.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = label(item),
                    style = NoopType.captionNumber,
                    maxLines = if (adaptsToAvailableWidth) 1 else Int.MAX_VALUE,
                    overflow = if (adaptsToAvailableWidth) TextOverflow.Ellipsis else TextOverflow.Clip,
                    color = when {
                        selected -> Palette.textPrimary
                        !itemEnabled -> Palette.textTertiary.copy(alpha = 0.45f)
                        else -> Palette.textTertiary
                    },
                )
            }
        }
    }
}

// MARK: - BevelGauge (NEW) — the layered ring gauge primitive
//
// The shared instrument of the Intervals timer: an open gauge with
//   • a soft frosted inner disc (subtle radial fill, hairline rim)
//   • a faint full-span track ring
//   • a gradient-stroked progress arc (sweep gradient over the domain ramp)
//   • a soft outer BLOOM whose intensity scales with the fill (breathing pulse)
//   • a GLOWING end-cap dot at the arc tip (coloured halo + white core)
//   • a centred big bold number with an optional wordmark / caption / state word
//
// It owns no domain logic — callers pass the fraction, the ramp stops, the tip colour
// and the centre read-out strings.
//
// The geometry defaults to the Bevel 240° instrument (gap at the bottom). Three optional
// params (defaulted, so every existing call site is untouched) let the RecoveryRing brand
// glyph diverge: [startDeg]/[spanDeg] override the arc (it uses −90° / ~288° = open ~80%
// ring, clockwise), [coreDot] paints a SOLID gold core dot at the centre, and [wordmark]
// stamps a micro ALL-CAPS "NOOP" above the number. Mirrors StrandDesign/BevelGauge.swift.

@Composable
fun BevelGauge(
    fraction: Double,
    stops: List<Pair<Float, Color>>,
    tipColor: Color,
    numberText: String,
    modifier: Modifier = Modifier,
    captionText: String? = null,
    stateText: String? = null,
    supporting: String? = null,
    diameter: Dp = 200.dp,
    lineWidth: Dp = 16.dp,
    showsLabel: Boolean = true,
    startDeg: Float = 150f,      // default: lower-left start of the 240° Bevel gauge
    spanDeg: Float = 240f,       // default: 240° open gauge, gap centered at bottom
    coreDot: Color? = null,      // RecoveryRing brand glyph: a solid core dot at the centre
    wordmark: String? = null,    // RecoveryRing brand glyph: micro ALL-CAPS mark above the number
) {
    val frac = fraction.toFloat().coerceIn(0f, 1f)

    val animatedFraction by animateFloatAsState(
        targetValue = frac,
        animationSpec = tween(Motion.durationSlow, easing = Motion.drawIn),
        label = uiString(R.string.l10n_components_ringfill_59cd4fb9),
    )
    // Outer bloom — a faint, STATIC glow. The breathing pulse is gone (matching iOS): it sits calm so
    // the ring reads flat/Material, not glowing. Strength tracks the iOS bloomOpacity (0.05 + 0.13·frac)
    // — a restrained additive halo, well down from the old (0.16 + 0.40·frac) pulse.
    val bloomOpacity = 0.05f + 0.13f * frac
    val sweep = Brush.sweepGradient(*stops.toTypedArray())

    Box(
        modifier = modifier.size(diameter),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .size(diameter)
                // PERF (#scroll-jank): the frosted inner disc + its hairline rim — and crucially the
                // radial-gradient disc Brush they need — are STATIC (they read neither the animated
                // fraction nor any scroll state) yet shared one drawBehind with the fraction-driven arc,
                // so they were re-issued every animation/scroll frame. Hoist JUST the disc + rim into
                // drawWithCache (keyed on the implicit size + lineWidth + the palette tones) so they
                // rasterise once and replay as a texture. The track stays in the per-frame layer because
                // the original z-order is disc → rim → BLOOM → track → fill arc → cap, i.e. the bloom (a
                // fraction-driven, per-frame layer) sits BETWEEN the rim and the track — caching the track
                // above the bloom would move it over the bloom and change the pixels. The remaining
                // per-frame layer is just the track + bloom + fill arc + cap + core (a handful of
                // drawArc/drawCircle calls), no longer the expensive radial disc. Pixel-identical.
                .drawWithCache {
                    val stroke = lineWidth.toPx()
                    val radius = (min(size.width, size.height) - stroke) / 2f
                    val center = Offset(size.width / 2f, size.height / 2f)
                    val discRadius = (radius - stroke * 0.4f).coerceAtLeast(1f)
                    val discBrush = Brush.radialGradient(
                        colors = listOf(
                            Palette.surfaceInset.copy(alpha = 0f),
                            Palette.surfaceInset.copy(alpha = 0.55f),
                        ),
                        center = center,
                        radius = radius,
                    )
                    val rimStroke = Stroke(width = 1.dp.toPx())
                    onDrawBehind {
                        // Frosted inner disc behind the arc — a glassy "well".
                        drawCircle(brush = discBrush, radius = discRadius, center = center)
                        // Faint hairline rim around the inner disc (iOS innerDisc strokeBorder hairline 0.5).
                        drawCircle(
                            color = Palette.hairline,
                            radius = discRadius,
                            center = center,
                            style = rimStroke,
                        )
                    }
                }
                // The per-frame layer: bloom + full-span track + fill arc + end cap + brand core, in the
                // ORIGINAL order. Drawn AFTER (over) the cached disc/rim. Reads animatedFraction so it
                // re-issues per frame, but it is only a few drawArc/drawCircle calls now.
                .drawBehind {
                    val stroke = lineWidth.toPx()
                    val radius = (min(size.width, size.height) - stroke) / 2f
                    val center = Offset(size.width / 2f, size.height / 2f)
                    val topLeft = Offset(center.x - radius, center.y - radius)
                    val arcSize = Size(radius * 2f, radius * 2f)
                    val sweepStroke = Stroke(width = stroke, cap = StrokeCap.Round)

                    // Outer bloom — a soft, lower-opacity wide arc (drawn first, under the track).
                    // A glow only reads on the dark canvas; on the white light card it just smears the
                    // edge, so it's suppressed there (the deepened arc carries the ring on its own).
                    // Drawn at the restrained, static [bloomOpacity] (≈0.05–0.18) — crisp, not glowing.
                    if (animatedFraction > 0.001f && !Palette.isLight) {
                        drawArc(
                            brush = sweep,
                            startAngle = startDeg,
                            sweepAngle = spanDeg * animatedFraction,
                            useCenter = false,
                            topLeft = topLeft,
                            size = arcSize,
                            style = Stroke(width = stroke * 1.15f, cap = StrokeCap.Round),
                            alpha = bloomOpacity,
                        )
                    }

                    // Full-span track — the carved inset "well" the arc sits in (iOS: solid surfaceInset,
                    // full opacity, same round cap), not a faint hairline. Stays here (over the bloom,
                    // under the fill arc) to preserve the exact original z-order.
                    drawArc(
                        color = Palette.surfaceInset,
                        startAngle = startDeg,
                        sweepAngle = spanDeg,
                        useCenter = false,
                        topLeft = topLeft,
                        size = arcSize,
                        style = sweepStroke,
                    )

                    // Filled gradient arc.
                    if (animatedFraction > 0.001f) {
                        drawArc(
                            brush = sweep,
                            startAngle = startDeg,
                            sweepAngle = spanDeg * animatedFraction,
                            useCenter = false,
                            topLeft = topLeft,
                            size = arcSize,
                            style = sweepStroke,
                        )

                        // Clean Material end-cap (iOS BevelGauge.endCap): a single small tipCore dot with a
                        // faint tip-coloured overlay — half the old size, no saturated full-colour disc and
                        // no hard white centre pip ("the dot" the maintainer flagged).
                        val tipAngle = Math.toRadians((startDeg + spanDeg * animatedFraction).toDouble())
                        val bead = Offset(
                            center.x + radius * cos(tipAngle).toFloat(),
                            center.y + radius * sin(tipAngle).toFloat(),
                        )
                        drawCircle(color = Palette.tipCore, radius = stroke * 0.35f, center = bead)
                        drawCircle(color = tipColor.copy(alpha = 0.35f), radius = stroke * 0.35f, center = bead)
                    }

                    // Brand glyph core: a small solid gold dot at the very centre — but ONLY in the
                    // glyph-only lock-up (logo / nav). When a number is shown the dot sits behind the
                    // digits and muddies them (community feedback at the v3 launch), so suppress it
                    // whenever showsLabel — leaving a clean ring + number + micro-NOOP wordmark.
                    if (coreDot != null && !showsLabel) {
                        drawCircle(color = coreDot, radius = stroke * 0.40f, center = center)
                    }
                },
        )

        if (showsLabel) {
            // Big bold number ≈ diameter * 0.30.
            val numberSp = diameter.value * 0.30f
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                // Micro ALL-CAPS NOOP wordmark above the number (RecoveryRing brand glyph).
                if (wordmark != null) {
                    Text(
                        text = wordmark,
                        style = NoopType.overline.copy(
                            fontSize = (numberSp * 0.16f).sp,
                            letterSpacing = (numberSp * 0.055f).sp,  // ≈ .34em wordmark tracking
                            fontWeight = FontWeight.Bold,
                        ),
                        color = Palette.gold,
                        modifier = Modifier.padding(bottom = 1.dp),
                    )
                }
                Text(
                    text = numberText,
                    style = NoopType.display(numberSp).copy(fontWeight = FontWeight.Bold),
                    color = Palette.textPrimary,
                )
                if (captionText != null) {
                    // Caption scales WITH the gauge (iOS: rounded(diameter*0.085, .medium)).
                    Text(
                        text = captionText,
                        style = NoopType.footnote.copy(
                            fontSize = (diameter.value * 0.085f).sp,
                            fontWeight = FontWeight.Medium,
                        ),
                        color = Palette.textTertiary,
                    )
                }
                if (stateText != null) {
                    // State word scales with the gauge so it never overflows the small three-up rings
                    // (#403): stateSize = min(11, diameter*0.085), with the overline tracking scaled to
                    // match. Pinned to the original 11pt on the large solo-hero rings (≥130dp).
                    val stateSize = minOf(11f, diameter.value * 0.085f)
                    Text(
                        text = stateText,
                        style = NoopType.overline.copy(
                            fontSize = stateSize.sp,
                            letterSpacing = (NoopType.overlineTracking * stateSize / 11f).sp,
                        ),
                        color = tipColor,
                        modifier = Modifier.padding(top = 2.dp),
                    )
                }
                if (supporting != null) {
                    Text(
                        text = supporting,
                        style = NoopType.footnote,
                        color = Palette.textSecondary,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.padding(top = 4.dp),
                    )
                }
            }
        }
    }
}

/** A flat ring filled to [value] (0..1): the app's one circular gauge. The caller draws the number over it. */
@Composable
fun RingGauge(value: Double?, tint: Color, modifier: Modifier = Modifier) {
    val track = Palette.textPrimary.copy(alpha = 0.10f)
    Canvas(modifier = modifier.aspectRatio(1f)) {
        val stroke = Stroke(width = size.minDimension * 0.10f, cap = StrokeCap.Round)
        val topLeft = Offset(stroke.width / 2f, stroke.width / 2f)
        val arc = Size(size.width - stroke.width, size.height - stroke.width)
        drawArc(track, 0f, 360f, false, topLeft, arc, style = stroke)
        val sweep = (value ?: 0.0).coerceIn(0.0, 1.0).toFloat() * 360f
        // A zero-length round-capped arc still draws a dot.
        if (sweep > 0.5f) drawArc(tint, -90f, sweep, false, topLeft, arc, style = stroke)
    }
}

/** A flat rounded progress bar filled to [frac] (0..1), with the [target] stretch marked behind the fill. */
@Composable
fun BarGauge(
    frac: Double, tint: Color, modifier: Modifier = Modifier, height: Dp = 10.dp,
    target: ClosedFloatingPointRange<Float>? = null,
) {
    Box(
        modifier = modifier.height(height).clip(CircleShape).background(Palette.surfaceInset).drawBehind {
            if (target != null) drawRect(
                Palette.textPrimary.copy(alpha = 0.16f),
                Offset(size.width * target.start, 0f), Size(size.width * (target.endInclusive - target.start), size.height),
            )
        },
    ) {
        Box(Modifier.fillMaxHeight().fillMaxWidth(frac.coerceIn(0.0, 1.0).toFloat()).clip(CircleShape).background(tint))
    }
}

// MARK: - ScreenScaffold (ported from Strand/Screens/ScreenScaffold.swift)
//
// Standard scrollable screen container: a title + optional subtitle header over the
// dark surface, then a left-aligned content column with 28dp screen padding.

@Composable
fun ScreenScaffold(
    title: String?,
    subtitle: String? = null,
    modifier: Modifier = Modifier,
    topPadding: Dp = 12.dp,
    leading: (@Composable () -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .background(Palette.surfaceBase)
            .verticalScroll(rememberScrollState())
            // The overlay bar floats over the page, so its height is added to the content (#1836).
            .padding(
                start = 28.dp,
                end = 28.dp,
                top = topPadding,
                bottom = 28.dp + BottomBarStyleStore.barHeightForContent(),
            ),
        verticalArrangement = Arrangement.spacedBy(Metrics.screenRowSpacing),
    ) {
        // Compact top bar: an optional LEADING action (e.g. the Today profile avatar, mirroring iOS's
        // avatar-leading header), the screen title/subtitle, then an optional trailing action (e.g. the
        // Support heart on Today). Mirrors the iOS ScreenScaffold slots from the WHOOP redesign (#23).
        // When BOTH title and subtitle are null the large-title header block is omitted entirely, so a
        // screen can supply its own custom header in `content` (iOS Today's compact top bar) — mirroring
        // the iOS ScreenScaffold which only renders the header `if title != nil || subtitle != nil`.
        if (title != null || subtitle != null) {
            Row(verticalAlignment = Alignment.Top) {
                if (leading != null) {
                    leading()
                    Spacer(Modifier.width(12.dp))
                }
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    if (title != null) {
                        Text(title, style = NoopType.title1, color = Palette.textPrimary)
                    }
                    if (subtitle != null) {
                        Text(subtitle, style = NoopType.subhead, color = Palette.textSecondary)
                    }
                }
                if (trailing != null) trailing()
            }
        }
        content()
    }
}

// MARK: - LazyScreenScaffold
//
// A lazy twin of [ScreenScaffold] for screens whose content ends in a long list. The
// eager [ScreenScaffold] above builds every child up-front; with an 800+ day imported
// history that froze the app (and tripped Android's "close unresponsive app?" prompt)
// when Intelligence "ALL" was tapped (#345). LazyColumn builds only the rows on screen.
//
// The content slot is a [LazyListScope] (item { } / items(...)) rather than a ColumnScope,
// so callers stay explicit about what is a one-off header vs the lazily-built list — and
// every existing ScreenScaffold caller is untouched. The header, 28dp screen padding and
// the shared Metrics.screenRowSpacing inter-item gap match ScreenScaffold so the two read identically.

@Composable
fun LazyScreenScaffold(
    title: String?,
    subtitle: String? = null,
    modifier: Modifier = Modifier,
    topPadding: Dp = 12.dp,
    // The inter-row vertical spacing between top-level items. Defaults to the shared `screenRowSpacing`
    // (20dp) so every existing caller is byte-for-byte untouched; the liquid Today passes a tighter value
    // to match the iOS Today's compact `VStack(spacing: 12)` section rhythm (the maintainer's "iOS is
    // tighter/slicker" note). Scoped per-scaffold so no other screen's rhythm shifts.
    rowSpacing: Dp = Metrics.screenRowSpacing,
    leading: (@Composable () -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = null,
    // #today-layout: the list state, hoisted so a caller can read item positions / scroll programmatically
    // (Today's hold-to-drag section reorder needs layoutInfo + scrollBy). Defaulted, so every existing
    // caller is byte-for-byte untouched.
    listState: LazyListState = rememberLazyListState(),
    content: LazyListScope.() -> Unit,
) {
    // The header row: optional leading action, the title/subtitle, optional trailing action. Omitted
    // entirely when both title and subtitle are null (a screen supplying its own custom header). Matches
    // ScreenScaffold's header block so the eager + lazy scaffolds read identically.
    val header: (@Composable () -> Unit)? =
        if (title != null || subtitle != null || leading != null || trailing != null) {
            {
                Row(verticalAlignment = Alignment.Top) {
                    if (leading != null) {
                        leading()
                        Spacer(Modifier.width(12.dp))
                    }
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        if (title != null) {
                            Text(title, style = NoopType.title1, color = Palette.textPrimary)
                        }
                        if (subtitle != null) {
                            Text(subtitle, style = NoopType.subhead, color = Palette.textSecondary)
                        }
                    }
                    if (trailing != null) trailing()
                }
            }
        } else {
            null
        }

    LazyColumn(
        modifier = modifier.fillMaxWidth().background(Palette.surfaceBase),
        state = listState,
        contentPadding = PaddingValues(
            start = 28.dp,
            end = 28.dp,
            top = topPadding,
            // The overlay bar floats over this list, so its height is added here as in [ScreenScaffold].
            bottom = 28.dp + BottomBarStyleStore.barHeightForContent(),
        ),
        verticalArrangement = Arrangement.spacedBy(rowSpacing),
    ) {
        if (header != null) {
            item { header() }
        }
        content()
    }
}

// MARK: - Stepper field (Compose has no Stepper — tabular value + round −/+ buttons)
//
// The canonical profile editor used by both Settings and onboarding. Reuse this
// rather than forking sliders or bespoke button sizes, so every numeric profile
// field reads and behaves identically across the app.

@Composable
fun StepperField(
    value: String,
    accessibility: String,
    unit: String? = null,
    valueColor: Color = Palette.textPrimary,
    // False when another source owns the value (e.g. weight synced from Health Connect): the value
    // still reads, dimmed, and the buttons stop responding.
    enabled: Boolean = true,
    onMinus: () -> Unit,
    onPlus: () -> Unit,
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier
            .semantics { contentDescription = accessibility }
            .alpha(if (enabled) 1f else Palette.disabledOpacity),
    ) {
        Text(
            value,
            style = NoopType.bodyNumber,
            color = valueColor,
            modifier = Modifier.widthIn(min = 44.dp),
        )
        if (unit != null) {
            Text(unit, style = NoopType.caption, color = Palette.textTertiary)
        }
        StepperButton(symbol = "−", onClick = onMinus, label = uiString(R.string.l10n_components_decrease_accessibility_df5f1511, accessibility), enabled = enabled)
        StepperButton(symbol = "+", onClick = onPlus, label = uiString(R.string.l10n_components_increase_accessibility_0949c0e9, accessibility), enabled = enabled)
    }
}

@Composable
fun StepperButton(symbol: String, onClick: () -> Unit, label: String, enabled: Boolean = true) {
    Box(
        modifier = Modifier
            .size(30.dp)
            .clip(RoundedCornerShape(8.dp))
            .background(Palette.surfaceInset)
            .clickable(enabled = enabled, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Text(symbol, style = NoopType.body.copy(fontWeight = FontWeight.SemiBold), color = Palette.textPrimary)
    }
}

// MARK: - Small interaction helper (clickable without ripple, for pill segments)

@Composable
private fun Modifier.clickableNoRipple(onClick: () -> Unit): Modifier =
    this.clickable(
        indication = null,
        interactionSource = remember { MutableInteractionSource() },
        onClick = onClick,
    )

// MARK: - Backup / restore failure

/**
 * The dialog a failed backup, restore or export ends on.
 *
 * These messages run to several sentences and each one finishes with the part the reader can act on,
 * so a Toast was the wrong container: the reported case clipped at "SQLite reports: *** in d..." and
 * threw away BOTH the diagnosis and the "your current data is untouched" that followed it. What
 * survived was the one fragment that helps nobody. A dialog shows the sentence whole.
 *
 * [Copy] puts it on the clipboard, so a corruption report carries SQLite's own words rather than a
 * fragment retyped off a screenshot. Apple has shown these in an alert all along; this is Android
 * catching up to it.
 */
@Composable
fun BackupFailureDialog(message: String, onDismiss: () -> Unit) {
    val context = LocalContext.current
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = Palette.surfaceOverlay,
        text = { Text(message, style = NoopType.subhead, color = Palette.textSecondary) },
        confirmButton = {
            TextButton(onClick = onDismiss) {
                Text(uiString(R.string.l10n_components_close_bbfa773e), color = Palette.accent)
            }
        },
        dismissButton = {
            TextButton(onClick = {
                val clip = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                clip?.setPrimaryClip(ClipData.newPlainText("BioLog backup error", message))
                // Dismiss on copy. Android 13+ shows its own clipboard confirmation, but minSdk here is
                // 26, and on everything below that a Copy that left the dialog sitting there gave no
                // sign it had done anything. Dialog buttons conventionally dismiss anyway.
                onDismiss()
            }) {
                Text(uiString(R.string.l10n_components_copy_af74f7c5), color = Palette.textSecondary)
            }
        },
    )
}
