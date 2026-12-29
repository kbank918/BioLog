package com.noop.alarm

import android.app.AlarmManager
import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.res.Resources
import com.noop.notif.SmartAlarmNotifier
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** The notification is the only thing that makes a sound, so it has to be allowed, repeat and be stoppable. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = Application::class)
class SmartAlarmRingTest {

    /** Unit tests carry no app texts, so every text reads "x". */
    private class ContextWithTexts(base: Context) : ContextWrapper(base) {
        @Suppress("DEPRECATION")
        private val texts = object : Resources(base.assets, base.resources.displayMetrics, base.resources.configuration) {
            override fun getText(id: Int): CharSequence = "x"
        }
        override fun getResources(): Resources = texts
    }

    private val context: Context get() = ContextWithTexts(RuntimeEnvironment.getApplication())
    private val manager: NotificationManager
        get() = RuntimeEnvironment.getApplication().getSystemService(NotificationManager::class.java)

    @Test fun `the alarm repeats its sound, gives up after a while, and Stop silences it`() {
        SmartAlarmReceiver().onReceive(context, Intent(SmartAlarmScheduler.ACTION_FIRE))

        val ringing = manager.activeNotifications.single().notification
        assertTrue(ringing.flags and Notification.FLAG_INSISTENT != 0)
        assertTrue(ringing.timeoutAfter > 0)

        val stop = shadowOf(ringing.actions.single().actionIntent).savedIntent
        SmartAlarmReceiver().onReceive(context, stop)
        assertEquals(0, manager.activeNotifications.size)
    }

    /** Another app's notification sound ends a repeating one. */
    @Test fun `the alarm is posted again every minute until it is stopped`() {
        SmartAlarmReceiver().onReceive(context, Intent(SmartAlarmScheduler.ACTION_FIRE))
        val alarms = shadowOf(RuntimeEnvironment.getApplication().getSystemService(AlarmManager::class.java))
        val again = shadowOf(alarms.scheduledAlarms.last().operation).savedIntent
        val first = manager.activeNotifications.single().notification

        SmartAlarmReceiver().onReceive(context, again)
        assertNotSame(first, manager.activeNotifications.single().notification)

        SmartAlarmReceiver.stop(context)
        SmartAlarmReceiver().onReceive(context, again)
        assertFalse(SmartAlarmReceiver.isRinging(context))
    }

    /** Android fixes a channel's sound when it is made, so sharing one left the alarm with a short beep. */
    @Test fun `the alarm and the strap notice have a channel each, and the shared one goes away`() {
        manager.createNotificationChannel(
            NotificationChannel(SmartAlarmReceiver.OLD_SHARED_CHANNEL_ID, "old", NotificationManager.IMPORTANCE_HIGH),
        )

        SmartAlarmReceiver().onReceive(context, Intent(SmartAlarmScheduler.ACTION_FIRE))

        assertNotNull(manager.getNotificationChannel(SmartAlarmReceiver.CHANNEL_ID))
        assertNull(manager.getNotificationChannel(SmartAlarmReceiver.OLD_SHARED_CHANNEL_ID))
        assertEquals(
            3,
            setOf(SmartAlarmReceiver.CHANNEL_ID, SmartAlarmNotifier.CHANNEL_ID, SmartAlarmReceiver.OLD_SHARED_CHANNEL_ID).size,
        )
    }

    @Test fun `the alarm cannot ring while notifications are off for the app`() {
        assertTrue(SmartAlarmReceiver.canRing(context))
        shadowOf(manager).setNotificationsEnabled(false)
        assertFalse(SmartAlarmReceiver.canRing(context))
    }

    private fun canRingWithChannelAt(importance: Int): Boolean {
        manager.createNotificationChannel(NotificationChannel(SmartAlarmReceiver.CHANNEL_ID, "Smart alarm", importance))
        return SmartAlarmReceiver.canRing(context)
    }

    @Test fun `the alarm cannot ring when its channel is switched off`() =
        assertFalse(canRingWithChannelAt(NotificationManager.IMPORTANCE_NONE))

    @Test fun `the alarm cannot ring when its channel is set to silent`() =
        assertFalse(canRingWithChannelAt(NotificationManager.IMPORTANCE_LOW))
}
