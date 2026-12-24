package com.noop.notif

import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import androidx.core.app.NotificationCompat
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = Application::class)
class SeenNotificationsTest {

    @Test fun `opening the app clears notices but not the strap connection or a ringing alarm`() {
        val context = RuntimeEnvironment.getApplication()
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel("c", "c", NotificationManager.IMPORTANCE_LOW))
        fun post(id: Int, ongoing: Boolean) = manager.notify(
            id,
            NotificationCompat.Builder(context, "c").setSmallIcon(android.R.drawable.ic_dialog_info)
                .setAutoCancel(true).setOngoing(ongoing).build(),
        )
        post(1, ongoing = false)
        post(2, ongoing = true)

        clearSeenNotifications(context)

        assertEquals(listOf(2), manager.activeNotifications.map { it.id })
    }
}
