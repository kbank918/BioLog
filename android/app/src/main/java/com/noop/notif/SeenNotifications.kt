package com.noop.notif

import android.app.NotificationManager
import android.content.Context

/**
 * Opening the app counts as having seen its notices, so the number on the app icon goes away. The strap connection
 * and a ringing alarm are ongoing, not clearable, and stay.
 */
fun clearSeenNotifications(context: Context) {
    runCatching {
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.activeNotifications.filter { it.isClearable }.forEach { manager.cancel(it.tag, it.id) }
    }
}
