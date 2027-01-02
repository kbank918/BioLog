package com.noop.widget

import com.noop.data.GravitySample
import com.noop.data.HrBucket
import com.noop.data.HrSample
import com.noop.data.PairedDeviceRow
import com.noop.data.SleepSession
import com.noop.data.WhoopDao
import com.noop.data.WhoopRepository
import java.lang.reflect.Proxy
import java.time.Instant
import java.time.ZoneId
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Exercises the producer's actual memo gate with an in-memory DAO, without Room or a strap. */
class StressWidgetUnionCacheTest {
    private val now = Instant.parse("2026-10-01T12:00:00Z").epochSecond
    private val active = "whoop-active"

    @Before fun reset() = StressWidgetProducer.resetForTest()

    private class Data {
        val rows = mutableMapOf<String, List<HrSample>>()
        val registered = mutableListOf<String>()
        val rowReads = mutableListOf<String>()
        val sleeps = mutableListOf<SleepSession>()
        var historyReads = 0

        private fun device(id: String) = PairedDeviceRow(
            id = id, brand = "WHOOP", model = "4.0", nickname = null,
            sourceKind = "strap", capabilities = "hr", status = "archived",
            addedAt = 0L, lastSeenAt = 0L,
        )

        val repo: WhoopRepository = WhoopRepository(
            Proxy.newProxyInstance(
                WhoopDao::class.java.classLoader, arrayOf(WhoopDao::class.java),
            ) { _, method, args ->
                when (method.name) {
                    "pairedDevices" -> registered.map(::device)
                    "sleepSessions" -> sleeps.filter { it.deviceId == args[0] }
                    "gravitySamples" -> emptyList<GravitySample>()
                    "workouts" -> emptyList<com.noop.data.WorkoutRow>()
                    "hrBuckets" -> { historyReads++; emptyList<HrBucket>() }
                    "countHrInWindow", "maxHrTsInWindow", "hrSamples" -> {
                        val id = args[0] as String
                        val from = args[1] as Long
                        val to = args[2] as Long
                        val samples = rows[id].orEmpty().filter { it.ts in from..to }
                        when (method.name) {
                            "countHrInWindow" -> samples.size
                            "maxHrTsInWindow" -> samples.maxOfOrNull { it.ts } ?: 0L
                            else -> { rowReads += id; samples }
                        }
                    }
                    else -> throw UnsupportedOperationException("producer touched ${method.name}")
                }
            } as WhoopDao,
        )
    }

    // Below the scoring minimum deliberately: these tests measure whether a day's streams are read,
    // not analytics outputs. A genuine empty curve is cached too and must invalidate on new HR.
    private fun curve(data: Data, id: String = active) = runBlocking {
        StressWidgetProducer.todayCurve(data.repo, id, now, ZoneId.of("UTC"))
    }

    @Test fun unchangedUnionReusesTheCurveWithoutFetchingRows() {
        val data = Data()
        assertNotNull(curve(data))
        val reads = data.rowReads.toList()
        assertTrue(reads.isNotEmpty())
        assertNotNull(curve(data))
        assertEquals(reads, data.rowReads)
    }

    @Test fun canonicalImportInvalidatesAnIdleActiveStrapsCurve() {
        val data = Data()
        assertNotNull(curve(data))
        data.rowReads.clear()
        data.rows["my-whoop"] = listOf(HrSample("my-whoop", now - 60, 65))
        assertNotNull(curve(data))
        assertEquals(listOf(active, "my-whoop"), data.rowReads)
        data.rowReads.clear()
        assertNotNull(curve(data))
        assertTrue("the refreshed curve must be memoized", data.rowReads.isEmpty())
    }

    @Test fun archivedSourceBackfillInvalidatesEvenWhenNewestTimestampDoesNotMove() {
        val data = Data()
        val alias = "whoop-archived"
        data.registered += alias
        data.rows[alias] = listOf(HrSample(alias, now - 60, 65))
        assertNotNull(curve(data))
        data.rowReads.clear()
        data.rows[alias] = data.rows.getValue(alias) + HrSample(alias, now - 120, 64)
        assertNotNull(curve(data))
        assertEquals(listOf(active, alias, "my-whoop"), data.rowReads)
    }

    @Test fun newlyRegisteredSourceInvalidatesThePreviouslyEmptyCurve() {
        val data = Data()
        assertNotNull(curve(data))
        data.rowReads.clear()
        data.registered += "whoop-restored"
        data.rows["whoop-restored"] = listOf(HrSample("whoop-restored", now - 60, 65))
        assertNotNull(curve(data))
        assertEquals(listOf(active, "whoop-restored", "my-whoop"), data.rowReads)
    }

    @Test fun switchingActiveSourcesWithEqualCountsStillReloads() {
        val data = Data()
        assertNotNull(curve(data))
        data.rowReads.clear()
        assertNotNull(curve(data, id = "whoop-other"))
        assertEquals(listOf("whoop-other", "my-whoop"), data.rowReads)
    }

    /** A stored 0 is "no pulse found", not a very calm heart. */
    @Test fun timeOffTheWristIsNotCalm() {
        val data = Data()
        data.rows["my-whoop"] = (0 until 7_200).map { HrSample("my-whoop", now - 7_200 + it, if (it < 3_000) 0 else 60) }
        assertEquals(setOf(1.5), curve(data)!!.hours.mapNotNull { it.level }.toSet())
    }

    /** A nap found after the fact turns its hours grey without waiting for new heart rate, and once per day is
     *  enough for the fourteen days before. */
    @Test fun aSleepFoundLaterRescoresAndTheHistoryIsReadOnce() {
        val data = Data()
        data.rows["my-whoop"] = (0 until 7_200).map { HrSample("my-whoop", now - 7_200 + it, 60) }
        assertTrue(curve(data)!!.hours.none { it.asleep })
        val historyReads = data.historyReads
        assertTrue(historyReads > 0)
        data.sleeps += SleepSession(
            deviceId = "my-whoop-biolog", startTs = now - 7_200, endTs = now,
            efficiency = null, restingHr = null, avgHrv = null, stagesJSON = null,
        )
        assertTrue(curve(data)!!.hours.all { it.asleep })
        assertEquals("a nap today does not change the days before", historyReads, data.historyReads)
    }

    /** Just after midnight the curve used to hold minutes. It reaches back a day now, and no further. */
    @Test fun theCurveReachesBackADayAcrossMidnight() {
        val data = Data()
        val evening = Instant.parse("2026-10-01T20:00:00Z").epochSecond
        val theEveningBefore = evening - 86_400L
        data.rows["my-whoop"] = listOf(evening, theEveningBefore).flatMap { start ->
            (0 until 3_600).map { HrSample("my-whoop", start + it, 60) }
        }
        val justAfterMidnight = Instant.parse("2026-10-02T00:20:00Z").epochSecond
        val curve = runBlocking { StressWidgetProducer.todayCurve(data.repo, active, justAfterMidnight, ZoneId.of("UTC")) }!!
        assertEquals(listOf(evening), curve.hours.filter { it.level != null }.map { it.ts })
    }

}
