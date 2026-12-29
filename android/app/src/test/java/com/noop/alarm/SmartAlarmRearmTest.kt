package com.noop.alarm

import android.app.AlarmManager
import android.app.Application
import android.content.Context
import android.content.Intent
import java.util.Calendar
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowAlarmManager

/** Only a ringing alarm books the next day, so whatever drops an alarm has to be repaired here. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = Application::class)
class SmartAlarmRearmTest {

    private val context: Context get() = RuntimeEnvironment.getApplication()
    private val store get() = SmartAlarmStore.from(context)
    private val bookedMs: Long?
        get() = context.getSystemService(AlarmManager::class.java).nextAlarmClock?.triggerTime

    /** The default alarm: 06:30 with a 30 minute window, so it rings at 07:00. */
    @Before fun alarmIsOn() {
        ShadowAlarmManager.setCanScheduleExactAlarms(true)
        store.enabled = true
    }

    private fun hourAndMinute(ms: Long): Pair<Int, Int> = Calendar.getInstance().run {
        timeInMillis = ms
        get(Calendar.HOUR_OF_DAY) to get(Calendar.MINUTE)
    }

    @Test fun `an alarm that passed while the phone was off is booked for the next wake`() {
        store.scheduledDeadlineMs = System.currentTimeMillis() - 60 * 60_000L

        SmartAlarmScheduler.rearmPersisted(context, store)

        assertEquals(7 to 0, hourAndMinute(bookedMs!!))
        assertEquals(bookedMs, store.scheduledDeadlineMs)
    }

    /** After an early ring the saved deadline is tomorrow's; working it out again could ring twice. */
    @Test fun `an alarm still ahead is booked exactly as it was saved`() {
        val saved = Calendar.getInstance().run {
            add(Calendar.DAY_OF_YEAR, 2)
            set(Calendar.HOUR_OF_DAY, 7); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
            timeInMillis
        }
        store.scheduledDeadlineMs = saved

        SmartAlarmScheduler.rearmPersisted(context, store)

        assertEquals(saved, bookedMs)
    }

    @Test fun `a time zone change moves the alarm to the same hour on the new clock`() {
        val home = TimeZone.getDefault()
        try {
            TimeZone.setDefault(TimeZone.getTimeZone("Asia/Bangkok"))
            SmartAlarmScheduler.arm(context, store)
            TimeZone.setDefault(TimeZone.getTimeZone("Europe/London"))

            SmartAlarmBootReceiver().onReceive(context, Intent(Intent.ACTION_TIMEZONE_CHANGED))

            assertEquals(7 to 0, hourAndMinute(bookedMs!!))

            // A phone that was off during the flight gets no broadcast, only the restart.
            TimeZone.setDefault(TimeZone.getTimeZone("Asia/Bangkok"))
            SmartAlarmScheduler.rearmPersisted(context, store)
            assertEquals(7 to 0, hourAndMinute(bookedMs!!))
        } finally {
            TimeZone.setDefault(home)
        }
    }
}
