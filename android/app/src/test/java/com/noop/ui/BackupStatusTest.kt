package com.noop.ui

import android.app.Application
import com.noop.data.DataBackup
import com.noop.data.WhoopDatabase
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** The two lines the Backup page shows about size. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = Application::class)
class BackupStatusTest {

    private val context: Application get() = RuntimeEnvironment.getApplication()

    @Test fun theLastBackupDecidesTheOverLimitNotice() {
        assertFalse(BackupSyncPrefs.lastBackupOverLimit(context))
        BackupSyncPrefs.setLastBackup(context, 1_000L, overLimit = true)
        assertTrue(BackupSyncPrefs.lastBackupOverLimit(context))
        BackupSyncPrefs.setLastBackup(context, 2_000L, overLimit = false)
        assertFalse(BackupSyncPrefs.lastBackupOverLimit(context))
        assertEquals(2_000L, BackupSyncPrefs.lastBackupMs(context))
    }

    @Test fun storedSizeCountsTheWriteAheadLog() {
        val db = context.getDatabasePath(WhoopDatabase.DB_NAME)
        db.parentFile!!.mkdirs()
        assertEquals(0L, DataBackup.storedBytes(context))
        db.writeBytes(ByteArray(300))
        File(db.path + "-wal").writeBytes(ByteArray(200))
        assertEquals(500L, DataBackup.storedBytes(context))
    }
}
