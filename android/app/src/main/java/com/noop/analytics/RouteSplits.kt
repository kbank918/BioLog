package com.noop.analytics

import com.noop.analytics.RouteMath.LatLng
import java.util.Locale
import kotlin.math.max
import kotlin.math.min

/**
 * Per-kilometre splits and elevation for a recorded GPS workout. Pure, no Android types.
 *
 * Inputs are parallel lists from the live session: each accepted fix, its ACTIVE elapsed time (pauses
 * already excluded, so a paused minute never lands in a split) and its altitude (null when the fix had
 * none). Split boundaries are linearly interpolated between the two fixes that straddle each kilometre.
 *
 * Elevation: phone GPS altitude is noisy (±10 m fix to fix), so the series is smoothed with a centred
 * moving average and gain/loss only counts a climb or drop once it exceeds [hysteresisM] from the last
 * turning point. That stops jitter on flat ground adding up to tens of metres of fake "climb".
 * shortcut: GPS altitude only; a barometer would be steadier, use it if a pressure-sensor read is added.
 */
object RouteSplits {
    const val splitMeters: Double = 1000.0
    const val smoothWindow: Int = 5
    const val hysteresisM: Double = 3.0

    /** One split. The last one may be partial ([distanceM] < 1000). [elevDeltaM] null without altitude. */
    data class Split(val index: Int, val distanceM: Double, val seconds: Double, val elevDeltaM: Double?) {
        val paceSecPerKm: Double get() = seconds / (distanceM / 1000.0)
    }

    data class Summary(
        val splits: List<Split>,
        val gainM: Double?,
        val lossM: Double?,
        val minAltM: Double?,
        val maxAltM: Double?,
    )

    fun compute(track: List<LatLng>, elapsedMs: List<Long>, altM: List<Double?>): Summary? {
        val n = minOf(track.size, elapsedMs.size, altM.size)
        if (n < 2) return null
        val smooth = smoothed(altM.take(n))

        val splits = ArrayList<Split>()
        var cum = 0.0
        var splitStartM = 0.0
        var splitStartSec = elapsedMs[0] / 1000.0
        var splitStartAlt = smooth[0]
        for (i in 1 until n) {
            val seg = RouteMath.haversineMeters(track[i - 1], track[i])
            if (seg <= 0) continue
            val t0 = elapsedMs[i - 1] / 1000.0
            val t1 = elapsedMs[i] / 1000.0
            while (cum + seg >= splitStartM + splitMeters) {
                val f = (splitStartM + splitMeters - cum) / seg
                val tAt = t0 + f * (t1 - t0)
                val altAt = lerp(smooth[i - 1], smooth[i], f)
                splits += Split(splits.size + 1, splitMeters, tAt - splitStartSec, delta(splitStartAlt, altAt))
                splitStartM += splitMeters
                splitStartSec = tAt
                splitStartAlt = altAt
            }
            cum += seg
        }
        val restM = cum - splitStartM
        // A partial tail under 50 m is GPS noise at the finish, not a split worth a row.
        if (restM >= 50.0) {
            splits += Split(splits.size + 1, restM, elapsedMs[n - 1] / 1000.0 - splitStartSec,
                delta(splitStartAlt, smooth[n - 1]))
        }

        val alts = smooth.filterNotNull()
        var gain: Double? = null
        var loss: Double? = null
        if (alts.size >= 2) {
            var g = 0.0; var l = 0.0; var anchor = alts[0]
            for (a in alts) {
                if (a - anchor >= hysteresisM) { g += a - anchor; anchor = a }
                else if (anchor - a >= hysteresisM) { l += anchor - a; anchor = a }
            }
            gain = g; loss = l
        }
        return Summary(splits, gain, loss, alts.minOrNull(), alts.maxOrNull())
    }

    /** Centred moving average over the non-null neighbours; a null fix stays null. */
    internal fun smoothed(alt: List<Double?>): List<Double?> = alt.indices.map { i ->
        if (alt[i] == null) return@map null
        val lo = max(0, i - smoothWindow / 2)
        val hi = min(alt.size - 1, i + smoothWindow / 2)
        (lo..hi).mapNotNull { alt[it] }.average()
    }

    private fun lerp(a: Double?, b: Double?, f: Double): Double? =
        if (a == null || b == null) a ?: b else a + f * (b - a)

    private fun delta(from: Double?, to: Double?): Double? =
        if (from == null || to == null) null else to - from

    // ── Storage: one compact text column (workout.routeSplits) ──
    // "v1;gain,loss,min,max;dist:sec:dz|dist:sec:dz|..." with "" for a missing number. Plain text rather than
    // org.json so it parses identically in JVM unit tests.

    fun encode(s: Summary): String {
        fun f(x: Double?) = x?.let { String.format(Locale.ROOT, "%.1f", it) } ?: ""
        val head = listOf(s.gainM, s.lossM, s.minAltM, s.maxAltM).joinToString(",") { f(it) }
        val body = s.splits.joinToString("|") { "${f(it.distanceM)}:${f(it.seconds)}:${f(it.elevDeltaM)}" }
        return "v1;$head;$body"
    }

    /** Null for anything that is not a well-formed v1 string (never throws on stored data). */
    fun decode(raw: String?): Summary? {
        val parts = raw?.split(';') ?: return null
        if (parts.size != 3 || parts[0] != "v1") return null
        val head = parts[1].split(',').map { it.toDoubleOrNull() }
        if (head.size != 4) return null
        val splits = if (parts[2].isEmpty()) emptyList() else parts[2].split('|').mapIndexed { i, tok ->
            val v = tok.split(':')
            if (v.size != 3) return null
            val d = v[0].toDoubleOrNull() ?: return null
            val sec = v[1].toDoubleOrNull() ?: return null
            if (d <= 0) return null
            Split(i + 1, d, sec, v[2].toDoubleOrNull())
        }
        return Summary(splits, head[0], head[1], head[2], head[3])
    }
}
