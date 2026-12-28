package com.noop.ui

import com.noop.R
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.interaction.InteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

// MARK: - LiquidThread — the live heart-rate thread

/**
 * The live heart-rate thread. [bpm] is the recent series (any length ≥ 2; below that nothing is drawn).
 * When [animated] and Reduce Motion is off, a frame clock moves the glint and the endpoint pulse. Otherwise it
 * draws once.
 */
@Composable
fun LiquidThread(
    bpm: List<Double>,
    tint: Color = Palette.accent,
    height: Dp = 96.dp,
    animated: Boolean = true,
    modifier: Modifier = Modifier,
) {
    val renderStill = rememberPoseStill()

    if (animated && !renderStill) {
        var seconds by remember { mutableDoubleStateOf(0.0) }
        LaunchedEffect(Unit) {
            var last = 0L
            while (true) {
                withFrameNanos { frame ->
                    if (last != 0L) seconds += (frame - last) / 1_000_000_000.0
                    last = frame
                }
            }
        }
        Canvas(modifier = modifier.height(height)) {
            thread(size = size, values = bpm, now = seconds, tint = tint)
        }
    } else {
        // One-shot render (no travelling glint / pulse) — `now = 0`.
        Canvas(modifier = modifier.height(height)) {
            thread(size = size, values = bpm, now = 0.0, tint = tint)
        }
    }
}

/** The live heart-rate curve as a glowing liquid thread with a travelling glint. */
private fun DrawScope.thread(size: Size, values: List<Double>, now: Double, tint: Color) {
    if (values.size < 2) return
    val w = size.width.toDouble()
    val h = size.height.toDouble()
    val pad = 10.0
    var mn = Double.MAX_VALUE
    var mx = -Double.MAX_VALUE
    for (v in values) { mn = min(mn, v); mx = max(mx, v) }
    val span = max(10.0, mx - mn)
    val n = values.size
    fun px(i: Int): Double = pad + i.toDouble() * (w - 2 * pad) / (n - 1).toDouble()
    fun py(v: Double): Double = h - pad - (v - mn) / span * (h - 2 * pad)
    fun curve(): Path {
        val p = Path()
        p.moveTo(px(0).toFloat(), py(values[0]).toFloat())
        for (i in 1 until (n - 1)) {
            val xc = (px(i) + px(i + 1)) / 2.0
            val yc = (py(values[i]) + py(values[i + 1])) / 2.0
            p.quadraticBezierTo(px(i).toFloat(), py(values[i]).toFloat(), xc.toFloat(), yc.toFloat())
        }
        p.lineTo(px(n - 1).toFloat(), py(values[n - 1]).toFloat())
        return p
    }
    drawPath(
        curve(),
        color = tint.copy(alpha = 0.9f),
        style = Stroke(width = 2.4f, cap = StrokeCap.Round, join = StrokeJoin.Round),
    )
    // travelling glint — Swift uses truncatingRemainder (sign of the dividend); Kotlin `rem` (== %)
    // is the exact twin. `now` is a from-zero accumulator so the value is always non-negative here.
    val phase = -(now * 55).rem(414.0)
    drawPath(
        curve(),
        color = Color.White.copy(alpha = 0.55f),
        style = Stroke(
            width = 1.1f,
            cap = StrokeCap.Round,
            pathEffect = PathEffect.dashPathEffect(floatArrayOf(14f, 400f), phase.toFloat()),
        ),
    )
    // endpoint pulse
    val ex = px(n - 1)
    val ey = py(values[n - 1])
    val pr = 3.0 + sin(now * 6) * 1.1
    val halo = Path().apply {
        addOval(
            Rect(
                left = (ex - pr - 4).toFloat(), top = (ey - pr - 4).toFloat(),
                right = (ex + pr + 4).toFloat(), bottom = (ey + pr + 4).toFloat(),
            ),
        )
    }
    drawPath(halo, color = tint.copy(alpha = 0.15f))
    val core = Path().apply {
        addOval(
            Rect(
                left = (ex - pr).toFloat(), top = (ey - pr).toFloat(),
                right = (ex + pr).toFloat(), bottom = (ey + pr).toFloat(),
            ),
        )
    }
    drawPath(core, color = tint)
}

// MARK: - liquidPress — the tappable-liquid-card press response
//
// The Compose equivalent of the iOS `LiquidPressStyle` ButtonStyle. Compose has no ButtonStyle, so the
// idiomatic form is an InteractionSource-driven Modifier: a card wires its own `clickable`
// interactionSource into `Modifier.liquidPress(interactionSource)`, and while pressed it settles inward to
// 0.975 scale + dims to 0.86 alpha over a 160ms easeOut — cheap (a graphicsLayer transform), so it's free
// on static cards and makes every tap feel physical. Same numbers as the iOS style
// (scaleEffect 0.975 / opacity 0.86 / .easeOut(duration: 0.16)).

/**
 * Apply the "this liquid card was pressed" response, driven by the caller's [interactionSource]. Pass the
 * SAME `interactionSource` you gave the element's `clickable`, e.g.:
 *
 * ```
 * val interaction = remember { MutableInteractionSource() }
 * NoopCard(
 *     modifier = Modifier
 *         .clickable(interactionSource = interaction, indication = null) { onTap() }
 *         .liquidPress(interaction),
 * ) { ... }
 * ```
 *
 * While pressed the content settles to 0.975 scale + 0.86 alpha over a 160ms easeOut; on release it springs
 * back. Cheap (a `graphicsLayer` scale/alpha), so it's free on otherwise-static cards. Mirrors the iOS
 * `LiquidPressStyle` ButtonStyle. Honours Reduce Motion (snaps to the pressed/idle state with no easing).
 */
fun Modifier.liquidPress(interactionSource: InteractionSource): Modifier = composed {
    val reduced = rememberReduceMotion()
    val pressed by interactionSource.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed) 0.975f else 1f,
        animationSpec = if (reduced) tween(0) else tween(durationMillis = 160, easing = Motion.easeOut),
        label = uiString(R.string.l10n_liquid_primitives_liquidpressscale_7520ddb3),
    )
    val alpha by animateFloatAsState(
        targetValue = if (pressed) 0.86f else 1f,
        animationSpec = if (reduced) tween(0) else tween(durationMillis = 160, easing = Motion.easeOut),
        label = uiString(R.string.l10n_liquid_primitives_liquidpressalpha_2c4048a8),
    )
    this.graphicsLayer {
        scaleX = scale
        scaleY = scale
        this.alpha = alpha
    }
}
