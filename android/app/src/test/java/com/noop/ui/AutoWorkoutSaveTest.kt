package com.noop.ui

import com.noop.analytics.AutoWorkoutDetector.DetectedWorkout
import com.noop.analytics.StrainScorer
import com.noop.data.DismissedWorkout
import com.noop.data.SleepSession
import com.noop.data.WorkoutRow
import org.junit.Assert.assertEquals
import org.junit.Test

class AutoWorkoutSaveTest {
    private val start = 1_800_000_000L
    private val end = start + 40 * 60
    private val run = DetectedWorkout(start, end, avgBpm = 140, peakBpm = 165, durationMin = 40)

    private fun row(from: Long, to: Long, source: String) =
        WorkoutRow(deviceId = source, startTs = from, endTs = to, sport = "Running", source = source)

    private fun save(
        newestHr: Long = end + 3600, stored: List<WorkoutRow> = emptyList(),
        dismissed: List<DismissedWorkout> = emptyList(), sleeps: List<SleepSession> = emptyList(),
    ) = autoWorkoutsToSave(listOf(run), newestHr, stored, dismissed, sleeps)

    @Test
    fun aFinishedWorkoutIsSavedOnce() {
        assertEquals(listOf(run to emptyList<WorkoutRow>()), save())
        assertEquals("already saved", emptyList<Any>(), save(stored = listOf(row(start, end, "whoop-1-biolog"))))
    }

    @Test
    fun aWorkoutThatMayStillBeGoingWaits() {
        assertEquals(emptyList<Any>(), save(newestHr = end + 3 * 60))
        assertEquals(1, save(newestHr = end + 4 * 60).size)
    }

    @Test
    fun theLongerVersionReplacesTheOnesCutShort() {
        val early = row(start, start + 15 * 60, "whoop-1-biolog")
        val late = row(end - 13 * 60, end, "whoop-1-biolog")
        assertEquals(listOf(run to listOf(early, late)), save(stored = listOf(early, late)))
        assertEquals("never shortened", emptyList<Any>(), save(stored = listOf(row(start - 600, end, "whoop-1-biolog"))))
    }

    @Test
    fun whatTheWearerLoggedOrRemovedIsLeftAlone() {
        assertEquals(emptyList<Any>(), save(stored = listOf(row(start + 300, end - 300, "manual"))))
        assertEquals(emptyList<Any>(), save(dismissed = listOf(DismissedWorkout("whoop-1-biolog", start, end - 60))))
    }

    @Test
    fun aRestlessNightIsNotAWorkout() {
        fun sleep(from: Long, to: Long) = listOf(SleepSession(deviceId = "whoop-1-biolog", startTs = from, endTs = to))
        assertEquals(emptyList<Any>(), save(sleeps = sleep(start - 3600, end + 3600)))
        assertEquals("a run right after waking", 1, save(sleeps = sleep(start - 28800, start + 300)).size)
    }

    @Test
    fun aWalkNeedsSteps() {
        assertEquals("Walking", autoWorkoutLabel("Walking", stepsPerMin = 95.0))
        assertEquals("detected", autoWorkoutLabel("Walking", stepsPerMin = 40.0))
        assertEquals("no step counter", "Walking", autoWorkoutLabel("Walking", stepsPerMin = null))
        assertEquals("Yoga", autoWorkoutLabel("Yoga", stepsPerMin = 0.0))
    }

    @Test
    fun onlyRealEffortIsKept() {
        val four = StrainScorer.effortValueFromWhoopStrain(4.0)
        assertEquals(null, autoWorkoutSkipReason(four, motion = 0.2))
        assertEquals("a strap that sent no movement", null, autoWorkoutSkipReason(four, motion = null))
        assertEquals("too light", autoWorkoutSkipReason(four - 0.1, motion = 0.2))
        assertEquals("too light", autoWorkoutSkipReason(null, motion = 0.2))
        assertEquals("no movement", autoWorkoutSkipReason(60.0, motion = 0.01))
    }
}
