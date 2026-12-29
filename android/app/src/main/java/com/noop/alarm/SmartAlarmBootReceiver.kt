package com.noop.alarm

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.noop.NoopApplication
import com.noop.ble.WhoopConnectionService
import com.noop.ble.armSavedStrapAlarm
import com.noop.ble.savedStrapAlarmEpochSec

/**
 * Re-arms the guaranteed wake alarm after a device reboot (#207) or a time zone change, and reconnects the strap after
 * a reboot or an app update without waiting for the app to be opened.
 *
 * AlarmManager schedules are cleared by a restart, so without this a phone that reboots overnight
 * would silently drop the alarm — exactly the failure the safety guarantee exists to prevent. On
 * BOOT_COMPLETED (and the OEM "quick boot" variant) [SmartAlarmScheduler.rearmPersisted] books the
 * persisted hard deadline again, or the next one if it passed while the phone was off.
 *
 * The alarm is a fixed instant, so after a flight it has to be worked out again for the new clock. So is the
 * strap's own: it is set at once while the strap is connected, and otherwise the next time it connects.
 */
class SmartAlarmBootReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent?) {
        when (intent?.action) {
            Intent.ACTION_MY_PACKAGE_REPLACED -> WhoopConnectionService.startAndRedial(context)
            Intent.ACTION_TIMEZONE_CHANGED -> {
                runCatching {
                    val store = SmartAlarmStore.from(context)
                    if (store.enabled) SmartAlarmScheduler.arm(context, store)
                }
                runCatching {
                    if (savedStrapAlarmEpochSec(context) != null) {
                        (context.applicationContext as NoopApplication).ble.armSavedStrapAlarm(context)
                    }
                }
                rescheduleWindDown(context)
            }
            Intent.ACTION_BOOT_COMPLETED,
            "android.intent.action.QUICKBOOT_POWERON",
            "com.htc.intent.action.QUICKBOOT_POWERON" -> {
                WhoopConnectionService.startAndRedial(context)
                runCatching {
                    SmartAlarmScheduler.rearmPersisted(context, SmartAlarmStore.from(context))
                }
                // Re-schedule the (non-critical) wind-down nudge too — inexact repeating alarms are
                // cleared by a reboot on many OEMs, so re-arm from the user's earliest wake time.
                rescheduleWindDown(context)
            }
        }
    }

    private fun rescheduleWindDown(context: Context) {
        runCatching {
            val wind = WindDownStore.from(context)
            if (wind.enabled) {
                val alarm = SmartAlarmStore.from(context)
                // #1858: the per-day overrides go through here too. This is the ONE call site that
                // reschedules without a user action, so dropping them here does not fail loudly —
                // it quietly collapses seven weekday nudges back to one daily nudge on the default
                // wake time, and stays that way until the user next edits a setting.
                WindDownScheduler.schedule(context, wind, alarm.targetMinutes, alarm.targetOverrides)
            }
        }
    }
}
