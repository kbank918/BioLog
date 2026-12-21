package com.noop.ui

import kotlin.math.abs

/** The most transparent step. */
const val MIN_OPACITY_STEP = 1

/** Solid. */
const val MAX_OPACITY_STEP = 11

/** Solid: content scrolling behind a see-through bar made its labels hard to read. */
const val DEFAULT_OPACITY_STEP = MAX_OPACITY_STEP

/** Unscaled - the shipped bar. */
const val DEFAULT_SCALE = 1f

/** The offered sizes. A short fixed list, not a slider: these are the sizes worth having. */
val BOTTOM_BAR_SCALES: List<Float> = listOf(1f, 1.25f, 1.5f, 1.75f, 2f)

/**
 * The bar's alpha for an opacity step: 0.30 at step 1 to solid at step 11, in even notches. The floor is
 * not 0 because an invisible bar would still take taps, hiding the navigation with no way back.
 */
fun alphaForOpacityStep(step: Int): Float {
    val clamped = step.coerceIn(MIN_OPACITY_STEP, MAX_OPACITY_STEP)
    return (0.30f + (clamped - MIN_OPACITY_STEP) * 0.07f).coerceAtMost(1f)
}

/**
 * The nearest offered scale to [value].
 *
 * Snaps rather than clamps so a stored value from a build with a DIFFERENT set of sizes - or a
 * hand-edited pref - lands on something offerable instead of a size the dropdown cannot show or leave.
 */
fun nearestScale(value: Float): Float =
    BOTTOM_BAR_SCALES.minByOrNull { abs(it - value) } ?: DEFAULT_SCALE

/** The dropdown's label for a scale, e.g. "1.25x". Not translated - it is a number and a multiplier. */
fun scaleLabel(value: Float): String =
    if (value == value.toInt().toFloat()) "${value.toInt()}x" else "${value}x"
