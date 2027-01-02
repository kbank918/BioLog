package com.noop.analytics

import com.noop.data.GravitySample
import com.noop.data.HrSample
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Tests DaytimeStress.analyze, the hour-by-hour stress curve. Made-up numbers, no DB. */
class DaytimeStressTest {

    private val h = 3_600L

    /** One UTC hour of 1 Hz heart rate at [bpm]. */
    private fun hourHr(hour: Int, bpm: Int, n: Int = 3_600): List<HrSample> =
        (0 until n).map { HrSample(deviceId = "t", ts = hour * h + it, bpm = bpm) }

    /** One hour of gravity in which [activeFraction] of the records step far enough to count as walking. */
    private fun hourGravity(hour: Int, activeFraction: Double, n: Int = 120): List<GravitySample> {
        val active = Math.round(n * activeFraction).toInt()
        return (0 until n).map { i ->
            GravitySample("t", ts = hour * h + i * 30L, x = if (i < active && i % 2 == 0) 0.5 else 0.0, y = 0.0, z = 1.0)
        }
    }

    /** Earlier days: usual 70 bpm, spread 10. */
    private val usual70 = List(20) { 60.0 } + List(20) { 80.0 }

    private fun List<StressPoint>.at(hour: Int) = single { it.ts == hour * h }

    @Test
    fun anUsualHourSitsInTheMiddleAndOneSpreadAboveIsHigh() {
        val day = DaytimeStress.analyze(hourHr(9, 70) + hourHr(10, 80) + hourHr(11, 60), earlierHours = usual70)
        assertEquals(1.5, day.hours.at(9).level!!, 1e-9)
        assertEquals(3.0 / (1.0 + Math.exp(-1.0)), day.hours.at(10).level!!, 1e-9)
        assertTrue(day.hours.at(10).level!! >= DaytimeStress.highBandFloor)
        assertTrue(day.hours.at(11).level!! < 1.0)
    }

    /** The reported bug: a wearer who sleeps until noon had that sleep taken as calm, so every awake hour read high. */
    @Test
    fun lateSleepReadsCalmAndDoesNotRaiseTheAwakeHours() {
        val night = (3..11).flatMap { hourHr(it, 50) }
        val awake = (12..15).flatMap { hourHr(it, 70) }
        val sleep = listOf(3 * h..12 * h - 1)
        val day = DaytimeStress.analyze(night + awake, sleep = sleep, earlierHours = usual70)
        for (hour in 3..11) {
            assertTrue(day.hours.at(hour).asleep)
            assertTrue("sleep is scored against the awake usual, so it reads calm", day.hours.at(hour).level!! < 1.0)
        }
        for (hour in 12..15) assertEquals(1.5, day.hours.at(hour).level!!, 1e-9)
        // The same without any history: the day's own awake hours stand in, never its sleep.
        val firstDay = DaytimeStress.analyze(night + awake, sleep = sleep)
        assertEquals(1.5, firstDay.hours.at(13).level!!, 1e-9)
    }

    @Test
    fun hoursAwakeAtNightAreScoredToo() {
        val day = DaytimeStress.analyze(hourHr(0, 70) + hourHr(1, 80) + hourHr(23, 60), earlierHours = usual70)
        assertEquals(listOf(0L, 1 * h, 23 * h), day.scored.map { it.ts })
    }

    @Test
    fun theAwakePartOfAMixedHourIsScoredWithoutItsSleep() {
        // Twenty minutes asleep at 50, then forty awake at 70.
        val hour = hourHr(7, 50, n = 1_200) + hourHr(7, 70).drop(1_200)
        val day = DaytimeStress.analyze(hour, sleep = listOf(7 * h..7 * h + 1_199), earlierHours = usual70)
        assertEquals(1.5, day.hours.at(7).level!!, 1e-9)
    }

    @Test
    fun todayStandsInOnlyUntilThereAreEnoughEarlierHours() {
        val today = hourHr(9, 90) + hourHr(10, 90) + hourHr(11, 90)
        val fewDays = List(DaytimeStress.minUsualHours - 1) { 70.0 }
        val enough = DaytimeStress.analyze(today, earlierHours = fewDays + 70.0)
        assertTrue("90 bpm against a usual 70 is high", enough.hours.all { it.level!! >= DaytimeStress.highBandFloor })
        val newWearer = DaytimeStress.analyze(today)
        assertTrue("with nothing to compare with, the day is its own usual", newWearer.hours.all { it.level == 1.5 })
    }

    @Test
    fun aVeryEvenWeekDoesNotMakeSmallMovesHigh() {
        val day = DaytimeStress.analyze(hourHr(9, 72), earlierHours = List(40) { 70.0 })
        assertTrue(day.hours.at(9).level!! < DaytimeStress.highBandFloor)
    }

    @Test
    fun anHourWithTooLittleHeartRateStaysBlankAndKeepsItsPlace() {
        val day = DaytimeStress.analyze(
            hourHr(9, 70) + hourHr(10, 70, n = DaytimeStress.minHourHrSamples - 1) + hourHr(13, 70),
            earlierHours = usual70,
        )
        assertEquals((9..13).map { it * h }, day.hours.map { it.ts })
        assertEquals(StressPoint(10 * h, level = null), day.hours.at(10))
        assertEquals(StressPoint(12 * h, level = null), day.hours.at(12))
        assertEquals(DaytimeStress.Result.EMPTY, DaytimeStress.analyze(emptyList()))
    }

    // MARK: - movement

    @Test
    fun aWalkIsScoredAndMarked() {
        val hr = hourHr(9, 70) + hourHr(10, 110) + hourHr(11, 70)
        val day = DaytimeStress.analyze(
            hr, gravity = hourGravity(9, 0.10) + hourGravity(10, 1.0) + hourGravity(11, 0.0), earlierHours = usual70,
        )
        assertEquals(StressPoint(10 * h, level = DaytimeStress.squash(4.0), moving = true), day.hours.at(10))
        assertFalse("a trip to the kitchen does not mark an hour", day.hours.at(9).moving)
        assertTrue("without a motion sensor the hour is scored", DaytimeStress.analyze(hr).hours.at(10).level != null)
    }

    @Test
    fun theHourAfterExerciseIsMarkedOnlyWhileTheHeartIsStillFast() {
        fun after(bpm: Int) = DaytimeStress.analyze(
            hourHr(9, 120) + hourHr(10, bpm),
            gravity = hourGravity(9, 1.0) + hourGravity(10, 0.0),
            earlierHours = usual70,
        ).hours.at(10)
        assertTrue(after(100).moving)
        assertFalse(after(70).moving)
    }

    /** A stair climber: a fast heart on a still wrist. Only the record of the activity can say it was exertion. */
    @Test
    fun aRecordedActivityWithAStillWristIsMarked() {
        val hr = hourHr(9, 70) + hourHr(10, 130) + hourHr(11, 70)
        fun day(workout: LongRange) = DaytimeStress.analyze(
            hr, gravity = (9..11).flatMap { hourGravity(it, 0.0) }, workouts = listOf(workout), earlierHours = usual70,
        ).hours
        val session = day(10 * h + 300..11 * h + 120)
        assertEquals(listOf(false, true, false), (9..11).map { session.at(it).moving })
        assertFalse("ten minutes are not the hour", day(10 * h..10 * h + 599).at(10).moving)
    }

    /** Asleep until 25 past, then 17 minutes of walking: still sleep must not water the walk down. */
    @Test
    fun aWalkRightAfterWakingIsMarkedByItsShareOfTheAwakeTime() {
        val gravity = (0 until 120).map { i ->
            GravitySample("t", ts = 7 * h + i * 30L, x = if (i in 50 until 84 && i % 2 == 0) 0.5 else 0.0, y = 0.0, z = 1.0)
        }
        val day = DaytimeStress.analyze(
            hourHr(7, 95), gravity = gravity, sleep = listOf(7 * h..7 * h + 1_499), earlierHours = usual70,
        )
        assertTrue(day.hours.at(7).moving)
    }

    /** Two minutes on foot in a night's sleep are not exercise. */
    @Test
    fun aShortTripAtNightIsNotMovement() {
        val day = DaytimeStress.analyze(
            hourHr(6, 50) + hourHr(7, 85),
            gravity = hourGravity(6, 0.04) + hourGravity(7, 0.0),
            sleep = listOf(6 * h + 150..7 * h - 1),
            earlierHours = usual70,
        )
        assertEquals(StressPoint(6 * h, level = DaytimeStress.squash(-2.0), asleep = true), day.hours.at(6))
        assertFalse(day.hours.at(7).moving)
    }

    // MARK: - the half-hour curve

    @Test
    fun theCurveAddsHalfHoursAndKeepsEveryHour() {
        val day = DaytimeStress.analyze((7..11).flatMap { hourHr(it, 60 + it) }, earlierHours = usual70)
        assertEquals((14..23).map { it * DaytimeStress.timelineStepSeconds }, day.timeline.map { it.ts })
        assertTrue(day.timeline.containsAll(day.hours))
    }

    @Test
    fun hoursStartOnTheLocalClock() {
        // Half an hour east of UTC: the local hour starts at half past.
        val day = DaytimeStress.analyze(hourHr(9, 70), earlierHours = usual70, tzOffsetSeconds = 1_800L)
        assertEquals(listOf(9 * h - 1_800L, 9 * h + 1_800L), day.hours.map { it.ts })
    }
}
