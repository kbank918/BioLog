package com.noop.ingest

import android.app.Application
import androidx.room.Room
import com.noop.analytics.IntelligenceEngine
import com.noop.data.DailyMetric
import com.noop.data.SleepSession
import com.noop.data.WhoopDatabase
import com.noop.data.WhoopRepository
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/**
 * Which days a Health Connect import may write, against the real store. A day the strap covers is left alone,
 * whichever strap id it is under (#112): for a strap-only user the computed "-biolog" rows are the only mark.
 * A day an earlier import wrote, or the scored copy of one, is not strap data and stays open.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = Application::class)
class HealthConnectCoveredDaysTest {

    private val db = Room.inMemoryDatabaseBuilder(RuntimeEnvironment.getApplication(), WhoopDatabase::class.java)
        .allowMainThreadQueries()
        .build()
    private val repo = WhoopRepository(db)

    @After fun close() = db.close()

    private val whoop = "my-whoop"
    private val computed = "my-whoop-biolog"
    private val importedDays = (1..14).map { "2026-06-%02d".format(it) }
    private val strapDay = "2026-06-15"

    /** What Health Connect holds for [day]: vitals and a sleep total, nothing else. */
    private fun imported(day: String, sleepMin: Double = 420.0) = DailyMetric(
        deviceId = whoop, day = day, totalSleepMin = sleepMin, restingHr = 55,
        avgHrv = if (day.last().digitToInt() % 2 == 0) 50.0 else 60.0,
    )

    private suspend fun importDays(daily: List<DailyMetric>, nights: List<Pair<String, SleepSession>> = emptyList()) {
        repo.purgeHcShadowedStrapDays()
        HealthConnectImporter.storeDays(repo, daily, nights)
    }

    /** The scoring pass: a scored copy of every imported day with enough nights before it, beside the strap's day. */
    private suspend fun score() {
        val rows = repo.days(whoop)
        val byDay = rows.associateBy { it.day }
        val copies = IntelligenceEngine.watchRecoveries(rows).filter { it.recovery != null }
            .map { byDay.getValue(it.day).copy(deviceId = computed, recovery = it.recovery) }
        assertTrue("the scoring pass must have copied some imported days", copies.isNotEmpty())
        val strap = DailyMetric(deviceId = computed, day = strapDay, totalSleepMin = 400.0, efficiency = 0.9, strain = 40.0)
        repo.replaceComputedScoreWindow(computed, importedDays.first(), strapDay, copies + strap, emptyList(), emptyList())
    }

    @Test fun importedDaysSurviveImportScoreImportScore() = runBlocking {
        val inHealthConnect = (importedDays + strapDay).map { imported(it) }
        importDays(inHealthConnect.dropLast(1))
        repeat(2) {
            score()
            importDays(inHealthConnect)
            assertEquals("no imported day is lost, and the strap's day is not written over",
                importedDays, repo.days(whoop).map { it.day })
        }
        score()
        val shown = repo.daysMerged(whoop).associateBy { it.day }
        assertEquals((importedDays + strapDay).toSet(), shown.keys)
        assertNotNull(shown.getValue(importedDays.last()).recovery)
        assertEquals(400.0, shown.getValue(strapDay).totalSleepMin!!, 0.0)
    }

    @Test fun aDayTheStrapScoredLaterLosesItsImportedRow() = runBlocking {
        importDays(listOf(imported(strapDay)))
        assertEquals(1, repo.days(whoop).size)
        repo.upsertDailyMetrics(listOf(DailyMetric(deviceId = computed, day = strapDay, strain = 40.0)))
        importDays(listOf(imported(strapDay)))
        assertTrue(repo.days(whoop).isEmpty())
    }

    @Test fun aNightReadHalfWayIsCompletedByTheNextImport() = runBlocking {
        val day = importedDays.first()
        fun night(end: Long) = day to SleepSession(deviceId = whoop, startTs = 1_000_000, endTs = end)
        importDays(listOf(imported(day, sleepMin = 300.0)), listOf(night(1_018_000)))
        // The second read has no vitals (that type failed): what is stored stays.
        importDays(listOf(DailyMetric(deviceId = whoop, day = day, totalSleepMin = 480.0)), listOf(night(1_028_800)))
        val row = repo.days(whoop).single()
        assertEquals(480.0, row.totalSleepMin!!, 0.0)
        assertEquals(55, row.restingHr)
        assertEquals(1_028_800L, repo.sleepSessionsForDevice(whoop, 0, 2_000_000).single().endTs)
    }

    @Test fun onlyRowsAStrapOrAnExportMeasuredCoverADay() = runBlocking {
        repo.upsertDailyMetrics(listOf(
            DailyMetric(deviceId = whoop, day = "2026-06-01", strain = 40.0),
            DailyMetric(deviceId = whoop, day = "2026-06-02", recovery = 60.0),
            DailyMetric(deviceId = computed, day = "2026-06-03", efficiency = 0.9),
            DailyMetric(deviceId = "whoop-aa:bb", day = "2026-06-04", steps = 1000),
            DailyMetric(deviceId = "whoop-aa:bb-biolog", day = "2026-06-05", strain = 40.0),
            DailyMetric(deviceId = "xiaomi-band-biolog", day = "2026-06-06", strain = 40.0),
            // Not strap data: an import, its scored copy, and rows importers keep under their own id.
            DailyMetric(deviceId = whoop, day = "2026-06-10", avgHrv = 50.0, exerciseCount = 1),
            DailyMetric(deviceId = computed, day = "2026-06-11", avgHrv = 50.0, recovery = 60.0),
            DailyMetric(deviceId = "health-connect", day = "2026-06-12", strain = 40.0),
            DailyMetric(deviceId = "apple-health", day = "2026-06-13", strain = 40.0),
            DailyMetric(deviceId = "xiaomi-band", day = "2026-06-14", strain = 40.0),
        ))
        assertEquals((1..6).map { "2026-06-0$it" }.toSet(), repo.strapCoveredDays())
    }

    @Test fun deletedAndCorrectedNightsStayAsTheUserLeftThem() {
        fun night(start: Long, end: Long) = SleepSession(deviceId = whoop, startTs = start, endTs = end)
        val corrected = night(5_000, 6_000).copy(userEdited = true, endTs = 5_800)
        val imported = listOf(night(1_000, 2_000), night(5_100, 6_000), night(9_000, 9_900))
        val (write, moved) = HealthConnectImporter.sleepChanges(
            // The second is a short false sleep that ends just after the last night began.
            imported, stored = listOf(corrected), deletedWindows = listOf(1_100L to 1_900L, 8_700L to 9_100L))
        assertEquals(listOf(9_000L), write.map { it.startTs })
        assertTrue(moved.isEmpty())
        // Deleted in pieces, and one record later. The same piece deleted twice counts once.
        fun kept(vararg deleted: Pair<Long, Long>) =
            HealthConnectImporter.sleepChanges(listOf(night(0, 1_000)), emptyList(), deleted.toList()).first.size
        assertEquals(0, kept(600L to 900L, 0L to 250L))
        assertEquals(1, kept(0L to 300L, 0L to 300L))
    }

    @Test fun aNightWhoseStartMovedIsNotStoredTwice() {
        fun night(start: Long, end: Long) = SleepSession(deviceId = whoop, startTs = start, endTs = end)
        val export = night(1_050, 2_000).copy(efficiency = 0.9)
        // 1_200 is a second app's copy of the same night: it is still in Health Connect, so it stays.
        val stored = listOf(night(1_000, 2_000), night(1_200, 2_000), night(5_000, 6_000), export)
        val (write, moved) = HealthConnectImporter.sleepChanges(
            listOf(night(1_100, 2_000), night(1_200, 2_000)), stored, deletedWindows = emptyList())
        assertEquals(listOf(1_100L, 1_200L), write.map { it.startTs })
        assertEquals(listOf(1_000L), moved.map { it.startTs })
    }

    @Test fun deletingAnImportedNightLeavesAMarkerEvenAfterACorrection() = runBlocking {
        val edited = SleepSession(deviceId = whoop, startTs = 1_000, endTs = 2_000, userEdited = true)
        repo.deleteSleepSession(edited)
        repo.deleteSleepSession(edited.copy(deviceId = computed, startTs = 5_000, endTs = 6_000))
        assertEquals(listOf(whoop to 1_000L), repo.allDismissedSleeps().map { it.deviceId to it.startTs })
    }
}
