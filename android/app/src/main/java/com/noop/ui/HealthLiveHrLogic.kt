package com.noop.ui

import com.noop.ble.LiveState
import kotlin.math.roundToInt

// MARK: - Derived live HR
//
// HR to display: the reported value when > 0, else derived from the latest R-R
// interval in milliseconds (the strap streams R-R even when its HR field reads 0).

internal fun displayHr(bpm: Int?, live: LiveState): Int? {
    // #39: prefer the spike-filtered median (AppViewModel.bpm) over raw live.heartRate, which carries
    // PPG harmonic spikes (real ~92 read as 170+). Raw / R-R are last-resort fallbacks.
    if (bpm != null && bpm > 0) return bpm
    live.heartRate?.let { if (it > 0) return it }
    val lastRr = live.rr.lastOrNull()
    if (lastRr != null && lastRr > 0) return (60_000.0 / lastRr).roundToInt()
    return null
}

/** The bpm Today's live card may show: the smoothed value, and only while a strap is connected and on the
 *  wrist. The smoothed value holds its last number when readings stop, so off-wrist must blank it. */
internal fun todayLiveBpm(bpm: Int?, live: LiveState): Int? = bpm?.takeIf { live.connected && live.worn }

/** One streamed live-HR reading with the wall-clock time it arrived (epoch millis). Carrying the
 *  time — not a bare bpm — is what lets the hero render a real time x-axis (#198). */
data class LiveHrSample(val timeMs: Long, val bpm: Double)

/** The live-HR hero's rolling buffer cap: 180 samples at the 1 Hz tick (#941) is a strict ~3 minutes. */
internal const val LIVE_HR_BUFFER_CAP = 180

/** One 1 Hz tick of the hero buffer (#941): bank the latest smoothed HR when it is present and
 *  physiologically plausible (30..220, the same range guard the old on-change append used), then trim
 *  the buffer to the rolling cap. Pure so the guard + cap behaviour is JVM-testable. */
internal fun appendLiveHrSample(
    history: MutableList<LiveHrSample>,
    bpm: Int?,
    timeMs: Long,
    cap: Int = LIVE_HR_BUFFER_CAP,
) {
    val v = bpm ?: return
    if (v !in 30..220) return
    history.add(LiveHrSample(timeMs = timeMs, bpm = v.toDouble()))
    while (history.size > cap) history.removeAt(0)
}
