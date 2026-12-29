package com.noop.ingest

import android.app.Application
import com.noop.ui.NoopPrefs
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** Strap history that arrives after newer heart rate was shared must still reach Health Connect. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = Application::class)
class HealthConnectLateHistoryTest {

    private val context = RuntimeEnvironment.getApplication()
    private val now = System.currentTimeMillis() / 1000
    /** The start of a clock hour, a day ago. */
    private val hour = now - now % 3600 - 86_400
    private val floor = now - 60 * 86_400

    @Before fun sharingOn() {
        NoopPrefs.setHcWriteback(context, true)
        NoopPrefs.setHcHrFrontier(context, now)
    }

    @Test fun olderHistoryMovesTheMarkBackToItsHour() {
        HealthConnectWriter.onStrapHistory(context, listOf(hour + 700, hour + 500))
        assertEquals(hour - 1, NoopPrefs.hcHrFrontier(context))
        // The next chunk is newer: the mark stays.
        HealthConnectWriter.onStrapHistory(context, listOf(hour + 9_000))
        assertEquals(hour - 1, NoopPrefs.hcHrFrontier(context))
    }

    @Test fun aRunningExportDoesNotJumpOverHistoryThatArrivedMeanwhile() {
        NoopPrefs.setHcHrFrontier(context, hour - 1)
        assertEquals(hour - 1, HealthConnectWriter.beginHrExport(context, floor))
        // Newer than the stored mark, but the export has already read its samples.
        HealthConnectWriter.onStrapHistory(context, listOf(hour + 7_500))
        HealthConnectWriter.finishHrExport(context, now)
        assertEquals(hour + 7_200 - 1, NoopPrefs.hcHrFrontier(context))

        // The next export finds nothing new arriving and moves on.
        HealthConnectWriter.beginHrExport(context, floor)
        HealthConnectWriter.finishHrExport(context, now)
        assertEquals(now, NoopPrefs.hcHrFrontier(context))
    }

    @Test fun nothingMovesWhileSharingIsOffOrForHistoryPastTheWindow() {
        HealthConnectWriter.onStrapHistory(context, listOf(floor - 86_400))
        assertEquals(now, NoopPrefs.hcHrFrontier(context))
        NoopPrefs.setHcWriteback(context, false)
        HealthConnectWriter.onStrapHistory(context, listOf(hour))
        assertEquals(now, NoopPrefs.hcHrFrontier(context))
    }
}
