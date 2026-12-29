package com.noop.ble

import android.app.Application
import android.bluetooth.BluetoothGattCharacteristic
import android.content.Context
import com.noop.alarm.SmartAlarmStore
import com.noop.protocol.DeviceFamily
import com.noop.ui.NoopPrefs
import java.util.Calendar
import java.util.Queue
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowBluetoothDevice
import org.robolectric.shadows.ShadowBluetoothGatt

/** The strap holds one instant that does not repeat; this is the time the process sets next, without a screen. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = Application::class)
class SavedStrapAlarmTest {

    private val context: Context get() = RuntimeEnvironment.getApplication()

    /** Wednesday 17 June 2026, moved by [days]. */
    private fun at(hour: Int, minute: Int, second: Int = 0, days: Int = 0): Long = Calendar.getInstance().run {
        clear()
        set(2026, Calendar.JUNE, 17 + days, hour, minute, second)
        timeInMillis
    }

    @Test fun `nothing is set while both strap alarms are off`() {
        assertNull(savedStrapAlarmEpochSec(context, at(6, 0)))
    }

    @Test fun `the saved wake time is set, and the earlier of the two alarms wins`() {
        NoopPrefs.setSmartAlarmEnabled(context, true)   // 07:00
        assertEquals(at(7, 0) / 1000, savedStrapAlarmEpochSec(context, at(6, 0)))
        NoopPrefs.setBuzzWhoop4WithAlarm(context, true)   // the phone alarm's 06:30, which is still off
        assertEquals(at(7, 0) / 1000, savedStrapAlarmEpochSec(context, at(6, 0)))
        SmartAlarmStore.from(context).enabled = true
        assertEquals(at(6, 30) / 1000, savedStrapAlarmEpochSec(context, at(6, 0)))
    }

    /** The strap's clock ran ahead, so it buzzed at 06:59:50: setting 07:00 again would buzz twice. */
    @Test fun `after the strap has fired the next day is set, even when its clock runs ahead`() {
        NoopPrefs.setSmartAlarmEnabled(context, true)
        assertEquals(
            at(7, 0, days = 1) / 1000,
            savedStrapAlarmEpochSec(context, at(6, 59, 50) + STRAP_CLOCK_SLACK_MS),
        )
    }

    /** A default install: no page sets the old "Protocol probes" switch, and the alarm waited for it (dropped silently). */
    @Test fun `a 5 MG gets its alarm and is asked what it stored`() {
        val ble = WhoopBleClient(context)
        fun field(name: String) = WhoopBleClient::class.java.getDeclaredField(name).apply { isAccessible = true }
        field("connectedFamily").set(ble, DeviceFamily.WHOOP5)
        field("gatt").set(ble, ShadowBluetoothGatt.newInstance(ShadowBluetoothDevice.newInstance("00:11:22:33:44:55")))
        field("cmdCharacteristic").set(ble, BluetoothGattCharacteristic(UUID.randomUUID(), 0, 0))
        ble.armStrapAlarm(at(7, 0) / 1000)
        val sent = (field("writeQueue").get(ble) as Queue<*>).map { write ->
            write!!.javaClass.getDeclaredField("frame").apply { isAccessible = true }.get(write) as ByteArray
        }
        assertEquals(listOf(66, 67), sent.map { it[10].toInt() })
        assertEquals(listOf(4, 1), sent[1].slice(11..12).map { it.toInt() })
    }

    @Test fun `an alarm switched off while the strap is away stays noted until it is cleared`() {
        val ble = WhoopBleClient(context)
        assertFalse("none of ours: the WHOOP app's stays", ble.ownStrapAlarmPending(at(6, 0)))
        ble.setActiveDeviceId("whoop-address")
        val note = NoopPrefs.of(context)
        ble.armStrapAlarm(at(7, 0) / 1000)   // not connected: it never left the phone
        assertFalse("the strap still holds what the WHOOP app has set", ble.ownStrapAlarmPending(at(6, 0)))

        note.edit().putLong("alarm.lastArmSentEpoch", at(7, 0) / 1000)
            .putString("alarm.lastArmDeviceId", "whoop-address").commit()
        ble.armStrapAlarm(at(5, 0) / 1000)   // another time, not connected either
        ble.disableStrapAlarm()   // not connected
        assertTrue(ble.ownStrapAlarmPending(at(6, 0)))
        assertFalse("it has rung", ble.ownStrapAlarmPending(at(7, 1)))

        ble.setActiveDeviceId("whoop-serial")
        assertFalse("another strap", ble.ownStrapAlarmPending(at(6, 0)))
        ble.renameArmedStrap("whoop-address", "whoop-serial")
        assertTrue("the same strap under its serial id", ble.ownStrapAlarmPending(at(6, 0)))
        note.edit().putBoolean("alarm.lastArmCleared", true).commit()
        assertFalse(ble.ownStrapAlarmPending(at(6, 0)))
    }
}
