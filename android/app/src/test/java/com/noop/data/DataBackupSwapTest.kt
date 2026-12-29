package com.noop.data

import java.io.File
import java.io.IOException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** The file half of a restore: the live database is always the whole old file or the whole new one. */
class DataBackupSwapTest {

    @get:Rule val folder = TemporaryFolder()

    private fun file(name: String, text: String) = File(folder.root, name).apply { writeText(text) }

    @Test fun theBackupTakesThePlaceOfTheDatabaseAndTheOldLogGoes() {
        val staged = file("staged.sqlite", "restored")
        val db = file("live.db", "current")
        val wal = file("live.db-wal", "old log")
        val shm = file("live.db-shm", "old index")
        val ready = File(folder.root, "live.db.import-new")

        DataBackup.putBeside(staged, ready)
        assertEquals("nothing touches the live file while the backup is prepared", "current", db.readText())
        assertFalse(staged.exists())

        DataBackup.swapDatabase(ready, db)
        assertEquals("restored", db.readText())
        assertFalse(ready.exists() || wal.exists() || shm.exists())
    }

    @Test fun theSchemaNumberIsReadFromTheFile() {
        val db = file("newer.sqlite", "x".repeat(60)).apply { appendBytes(byteArrayOf(0, 0, 1, 2)) }
        assertEquals(258, DataBackup.schemaVersionOf(db))
        assertEquals(0, DataBackup.schemaVersionOf(file("tiny.sqlite", "x")))
    }

    @Test fun aSwapThatFailsLeavesTheDatabaseWhole() {
        val db = file("live.db", "current")
        assertThrows(IOException::class.java) { DataBackup.swapDatabase(File(folder.root, "missing"), db) }
        assertEquals("current", db.readText())
    }

    @Test fun anEmptyDatabaseInPlaceOfALargeBackupIsNotAGoodRestore() {
        assertNotNull(DataBackup.landedSizeFailure(landedBytes = 300_000, stagedBytes = 50_000_000))
        assertNull(DataBackup.landedSizeFailure(landedBytes = 50_000_000, stagedBytes = 50_000_000))
        // Opened by a strap write in the meantime: the tables were updated and the file shrank a little.
        assertNull(DataBackup.landedSizeFailure(landedBytes = 45_000_000, stagedBytes = 50_000_000))
    }
}
