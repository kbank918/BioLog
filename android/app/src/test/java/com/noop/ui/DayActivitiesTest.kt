package com.noop.ui

import com.noop.data.SleepSession
import com.noop.data.WorkoutRow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Today's activities: only the shown day, workouts and sleep together, newest first, with a strap recording
 * and its Health Connect import kept as one row (#687).
 */
class DayActivitiesTest {

    private fun row(
        deviceId: String,
        start: Long,
        end: Long,
        sport: String,
        source: String,
        avgHr: Int? = null,
        maxHr: Int? = null,
        strain: Double? = null,
        kcal: Double? = null,
    ) = WorkoutRow(
        deviceId = deviceId, startTs = start, endTs = end, sport = sport, source = source,
        durationS = (end - start).toDouble(), energyKcal = kcal, avgHr = avgHr, maxHr = maxHr,
        strain = strain,
    )

    @Test
    fun collapsesLiveAndImportTwin_keepsRicher_newestFirst() {
        // The observed bug: Badminton recorded live on the strap AND imported thin from
        // Health Connect. Plus three older distinct workouts; the union is 5 rows but
        // only 4 real activities — all four must surface, richer twin kept.
        val liveBadminton = row("my-whoop", 10_000, 13_000, "Badminton", "my-whoop",
            avgHr = 150, maxHr = 180, strain = 12.0, kcal = 1215.0)
        val hcBadminton = row("health-connect", 10_060, 12_940, "Badminton", "health-connect",
            kcal = 1100.0)
        val run = row("health-connect", 8_000, 9_000, "Running", "health-connect")
        val lift = row("my-whoop", 6_000, 7_000, "Lifting", "my-whoop", avgHr = 110)
        val walk = row("apple-health", 4_000, 5_000, "Walking", "apple-health")

        val feed = dayActivities(listOf(hcBadminton, run, liveBadminton, lift, walk), emptyList(), 0, 86_400)
            .map { (it as DayActivity.Workout).row }

        assertEquals(4, feed.size)
        // Newest first.
        assertEquals(listOf(10_000L, 8_000L, 6_000L, 4_000L), feed.map { it.startTs })
        // The surviving Badminton is the richer strap row, not the thin import.
        assertEquals("my-whoop", feed[0].source)
        assertEquals(150, feed[0].avgHr)
    }

    @Test
    fun mixesTheNightANapAndTheDaysWorkouts_leavingOtherDaysOut() {
        fun asleep(start: Long, end: Long) = SleepSession(deviceId = "my-whoop", startTs = start, endTs = end)
        val hour = 3_600L
        val day = 10 * 86_400L
        val night = listOf(asleep(day - hour, day + 3 * hour), asleep(day + 3 * hour + 600, day + 7 * hour))
        val nap = asleep(day + 14 * hour, day + 15 * hour)
        val tonight = asleep(day + 23 * hour, day + 31 * hour)
        val run = row("my-whoop", day + 10 * hour, day + 11 * hour, "Running", "my-whoop")
        val yesterday = row("my-whoop", day - 5 * hour, day - 4 * hour, "Yoga", "my-whoop")

        val feed = dayActivities(listOf(yesterday, run), night + nap + tonight, day, day + 24 * hour)

        assertEquals(listOf(nap.startTs, run.startTs, night[0].startTs), feed.map { it.startTs })
        assertTrue((feed[0] as DayActivity.Sleep).isNap)
        val slept = feed[2] as DayActivity.Sleep
        assertEquals(false, slept.isNap)
        assertEquals(night[1].endTs, slept.endTs)
        assertEquals("no stages, so time asleep is unknown", null, slept.asleepMin)

        val withTotal = dayActivities(emptyList(), night + nap, day, day + 24 * hour, nightAsleepMin = 416.0)
        assertEquals(listOf(null, 416.0), withTotal.map { (it as DayActivity.Sleep).asleepMin })
    }

    @Test
    fun emptyInputYieldsEmptyFeed() {
        assertTrue(dayActivities(emptyList(), emptyList(), 0, 86_400).isEmpty())
    }
}
