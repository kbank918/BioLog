package com.noop.ui

import com.noop.BuildConfig
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The app shipped as BioLog 1.0.0 while "What's New", and the replay of kept strap history that ran on the same number,
 * still said NOOP's 12.0.0. Read from the source: both need a running app.
 */
class AppChangelogTest {

    private fun source(name: String): String {
        val path = "app/src/main/java/com/noop/$name"
        val file = listOf(path, path.removePrefix("app/"), "android/$path").map(::File).firstOrNull { it.isFile }
        return file?.readText() ?: error("$name not found - this test must not pass by default")
    }

    @Test fun `the newest release note is for the version the app ships as`() {
        val newest = Regex("version = \"([^\"]+)\"").find(source("ui/AppChangelog.kt"))?.groupValues?.get(1)
        assertEquals("add the notes for this version", BuildConfig.VERSION_NAME.substringBefore('-'), newest)
    }

    @Test fun `history kept for a later decoder is tried again after every app update`() {
        val call = source("ble/WhoopBleClient.kt").substringAfter("rawHistoryArchive.replayIfNeeded(").substringBefore("if (rows > 0)")
        assertTrue(call, call.contains("BuildConfig.VERSION_CODE.toString()"))
    }
}
