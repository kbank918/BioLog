package com.noop.ble

import android.content.Context
import com.noop.alarm.SmartAlarmStore
import com.noop.notif.SmartAlarmNotifier
import com.noop.ui.NoopPrefs
import com.noop.ui.earliestStrapAlarmEpochSec
import com.noop.ui.nextSmartAlarmEpochSec
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

private const val REARM_INTERVAL_MS = 24 * 60 * 60 * 1_000L

/** Covers a strap clock that runs ahead of the phone's: its alarm then rings just before our own wake time. */
internal const val STRAP_CLOCK_SLACK_MS = 2 * 60_000L

/**
 * When the strap should buzz next, from the saved settings, or null when nothing asks for it.
 *
 * The strap has ONE firmware slot and two features want it (#5): the strap wake-alarm, and the "Buzz WHOOP 4/5"
 * companion that buzzes at the phone alarm's EARLIEST wake time while that alarm is on. Both honour their weekdays
 * and per-day times (#1858), and the earliest of the two wins.
 */
internal fun savedStrapAlarmEpochSec(context: Context, nowMs: Long = System.currentTimeMillis()): Long? {
    val smartEpoch = if (NoopPrefs.smartAlarmEnabled(context)) {
        nextSmartAlarmEpochSec(
            NoopPrefs.smartAlarmMinutes(context),
            NoopPrefs.smartAlarmWeekdays(context),
            nowMs,
            dayOverrides = NoopPrefs.smartAlarmDayOverrides(context),
        )
    } else null
    val phone = SmartAlarmStore.from(context)
    val buzzEpoch = if (phone.enabled && NoopPrefs.buzzWhoop4WithAlarm(context)) {
        nextSmartAlarmEpochSec(phone.targetMinutes, phone.weekdays, nowMs, dayOverrides = phone.targetOverrides)
    } else null
    return earliestStrapAlarmEpochSec(smartEpoch, buzzEpoch)
}

/**
 * Arm the strap from the saved settings. With both alarms off it clears only an alarm this app has set, switched off
 * while the strap was away: with nobody looking at the app, more could wipe one the official WHOOP app has set.
 */
internal fun WhoopBleClient.armSavedStrapAlarm(context: Context, nowMs: Long = System.currentTimeMillis()) {
    if (!state.value.bonded) return
    val next = savedStrapAlarmEpochSec(context, nowMs)
    if (next != null) armStrapAlarm(next) else if (ownStrapAlarmPending(nowMs)) disableStrapAlarm()
}

/**
 * The strap's alarm is a single instant that does not repeat, so somebody has to set the next one. The process does
 * it, not the screen, because the screen is gone once the app is swiped away. It arms on every connect once the strap's
 * clock is set, after the strap has fired, and once a day on a link that stays up.
 */
internal fun WhoopBleClient.keepStrapAlarmArmed(context: Context) {
    onSmartAlarmFired = {
        SmartAlarmNotifier.onFired(context)
        armSavedStrapAlarm(context, System.currentTimeMillis() + STRAP_CLOCK_SLACK_MS)
    }
    CoroutineScope(Dispatchers.Main.immediate).launch {
        state.map { it.bonded && it.historyReady }.distinctUntilChanged().collectLatest { ready ->
            while (ready) {
                armSavedStrapAlarm(context)
                delay(REARM_INTERVAL_MS)
            }
        }
    }
}
