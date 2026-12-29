package com.noop.alarm

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import androidx.core.app.NotificationCompat
import com.noop.R
import com.noop.ui.appLaunchIntent

/**
 * Fires when the guaranteed wake alarm goes off (scheduled by [SmartAlarmScheduler] via AlarmManager).
 *
 * Raises a FULL-SCREEN, high-priority, alarm-category notification with the device alarm sound and a
 * vibration pattern — the standard way a sideloaded app delivers a dependable wake without owning a
 * foreground Activity. The full-screen intent re-opens NOOP; on a locked screen the system promotes
 * the notification to a heads-up / full-screen alarm. This path is reached whether the alarm fired at
 * the smart (light-sleep) time or the hard deadline, so the user is woken either way.
 *
 * That notification is the only thing that makes a sound, so [canRing] says beforehand whether Android
 * will let it.
 *
 * Registered in the manifest (exported=false) so it survives the app being killed. After firing it
 * clears the persisted schedule (a one-shot alarm), then books the next day while the alarm is enabled.
 */
class SmartAlarmReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action == ACTION_STOP) return stop(context)
        if (intent?.action == ACTION_KEEP_RINGING) {
            if (isRinging(context)) {
                ring(context, intent.getBooleanExtra(SmartAlarmScheduler.EXTRA_SMART, false), intent.getLongExtra(EXTRA_UNTIL, 0L))
            }
            return
        }
        if (intent?.action != SmartAlarmScheduler.ACTION_FIRE) return
        val smart = intent.getBooleanExtra(SmartAlarmScheduler.EXTRA_SMART, false)

        // Clear the schedule we just fired so a boot right after firing doesn't re-raise THIS one...
        val store = SmartAlarmStore.from(context)
        store.scheduledDeadlineMs = 0L
        store.scheduledWindowStartMs = 0L
        // ...then, if the alarm is still enabled, re-arm the GUARANTEED deadline for the NEXT day so
        // the smart alarm recurs each morning. `afterFire = true` forces tomorrow even on the EARLY
        // (light-sleep) fire path, where today's hard deadline is still in the future and a plain
        // re-arm would schedule a SECOND wake the same morning. A disabled-but-fired alarm does NOT
        // resurrect itself.
        runCatching { if (store.enabled) SmartAlarmScheduler.arm(context, store, afterFire = true) }

        ensureChannel(context)
        ring(context, smart, untilMs = System.currentTimeMillis() + RING_LIMIT_MS)
    }

    /**
     * Post the notice, and once a minute post it again until it is stopped or [untilMs] has come. The sound of any
     * other notification ends a repeating one; a sound that is still playing is not started over by the new post.
     */
    private fun ring(context: Context, smart: Boolean, untilMs: Long) {
        val now = System.currentTimeMillis()
        if (now >= untilMs) return
        // Defensive: a notify() throw (OEM quirk / revoked POST_NOTIFICATIONS) must not crash the
        // broadcast. There is no second sound behind it.
        runCatching {
            val mgr = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            mgr.notify(NOTIF_ID, buildNotification(context, smart, untilMs - now))
        }
        runCatching {
            val again = Intent(context, SmartAlarmReceiver::class.java).setAction(ACTION_KEEP_RINGING)
                .putExtra(SmartAlarmScheduler.EXTRA_SMART, smart).putExtra(EXTRA_UNTIL, untilMs)
            context.getSystemService(AlarmManager::class.java).setExactAndAllowWhileIdle(
                AlarmManager.RTC_WAKEUP, now + 60_000L,
                PendingIntent.getBroadcast(
                    context, 0, again, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                ),
            )
        }
    }

    private fun buildNotification(context: Context, smart: Boolean, ringForMs: Long): Notification {
        val fullScreen = PendingIntent.getActivity(
            context, 0, appLaunchIntent(context),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val stop = PendingIntent.getBroadcast(
            context, 0, Intent(context, SmartAlarmReceiver::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val title = "Good morning"
        val body = if (smart) {
            "You're in a lighter sleep phase. Time to wake up."
        } else {
            "Your wake window has ended. Time to get up."
        }
        return NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_heart)
            .setContentTitle(title)
            .setContentText(body)
            .setContentIntent(fullScreen)
            .setFullScreenIntent(fullScreen, true)   // promote to a full-screen alarm on a locked phone
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setOngoing(true)
            .addAction(0, context.getString(R.string.l10n_breathe_screen_stop_9e253470), stop)
            .setTimeoutAfter(ringForMs)   // or it would ring for hours in an empty home
            .build()
            .apply { flags = flags or Notification.FLAG_INSISTENT }   // repeat the sound until it is stopped
    }

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        runCatching {
            val mgr = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (mgr.getNotificationChannel(CHANNEL_ID) != null) return
            val alarmSound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Smart alarm",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "The phone wake alarm BioLog fires inside your chosen wake window."
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 600, 400, 600, 400, 600)
                setBypassDnd(true)   // a wake alarm should sound through Do Not Disturb
                if (alarmSound != null) {
                    setSound(
                        alarmSound,
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ALARM)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build(),
                    )
                }
            }
            mgr.createNotificationChannel(channel)
            mgr.deleteNotificationChannel(OLD_SHARED_CHANNEL_ID)
        }
    }

    companion object {
        const val CHANNEL_ID = "biolog_wake_alarm"
        /** Once used by this alarm AND the strap's notice. Android keeps the sound of whichever came first,
         *  even after a delete, so both have an id of their own now. */
        const val OLD_SHARED_CHANNEL_ID = "biolog_smart_alarm"
        private const val ACTION_STOP = "com.noop.alarm.action.STOP_SMART_ALARM"
        private const val ACTION_KEEP_RINGING = "com.noop.alarm.action.KEEP_RINGING"
        private const val EXTRA_UNTIL = "com.noop.alarm.extra.until"
        private const val NOTIF_ID = 4307
        private const val RING_LIMIT_MS = 10 * 60_000L

        fun isRinging(context: Context): Boolean =
            context.getSystemService(NotificationManager::class.java).activeNotifications.any { it.id == NOTIF_ID }

        fun stop(context: Context) = context.getSystemService(NotificationManager::class.java).cancel(NOTIF_ID)

        /** False when notifications are off for the app, or the alarm's own channel is off or set to silent. */
        fun canRing(context: Context): Boolean {
            val mgr = context.getSystemService(NotificationManager::class.java)
            val channel = mgr.getNotificationChannel(CHANNEL_ID)
            return mgr.areNotificationsEnabled() &&
                (channel == null || channel.importance >= NotificationManager.IMPORTANCE_DEFAULT)
        }
    }
}
