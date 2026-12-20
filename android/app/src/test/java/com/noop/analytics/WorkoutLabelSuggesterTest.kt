package com.noop.analytics

import com.noop.data.WorkoutRow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.ZoneOffset

class WorkoutLabelSuggesterTest {
    private val zone: ZoneId = ZoneOffset.UTC
    private fun ts(day: Int, hour: Int, minute: Int = 0) =
        LocalDateTime.of(2026, 12, day, hour, minute).toEpochSecond(ZoneOffset.UTC)
    private fun row(day: Int, hour: Int, sport: String, hr: Int, min: Int) =
        WorkoutRow("d", ts(day, hour), ts(day, hour) + min * 60L, sport, "manual", durationS = min * 60.0, avgHr = hr)

    // 2026-12-01 is a Tuesday: weekly Tuesday-evening badminton, weekday-morning yoga.
    private val history = listOf(
        row(1, 19, "Badminton", 140, 70), row(8, 19, "Badminton", 145, 65), row(15, 19, "Badminton", 138, 75),
        row(2, 7, "Yoga", 95, 60), row(9, 7, "Yoga", 98, 60), row(16, 7, "Yoga", 92, 55),
    )

    @Test fun suggestsTheHabitualSportForASimilarBout() {
        assertEquals("Badminton", WorkoutLabelSuggester.suggest(ts(22, 19, 10), 142, 68, history, zone))
        assertEquals("Yoga", WorkoutLabelSuggester.suggest(ts(23, 7), 96, 58, history, zone))
    }

    @Test fun noSuggestionWhenNothingSimilarHappenedBefore() {
        assertNull(WorkoutLabelSuggester.suggest(ts(22, 13), 170, 15, history, zone))
    }

    @Test fun genericLabelsNeverVote_andFutureRowsAreIgnored() {
        val generic = listOf(row(1, 12, "Workout", 120, 20), row(8, 12, "Activity", 121, 20), row(15, 12, "Other", 119, 20))
        assertNull(WorkoutLabelSuggester.suggest(ts(22, 12), 120, 20, generic, zone))
        // Only rows BEFORE the bout count: a lone earlier match is not enough evidence.
        assertNull(WorkoutLabelSuggester.suggest(ts(5, 19), 142, 68, history, zone))
    }

    @Test fun aSplitVoteIsLeftUnsuggested() {
        val mixed = listOf(row(1, 18, "Tennis", 130, 50), row(8, 18, "Pickleball", 131, 50), row(15, 18, "Badminton", 129, 50))
        assertNull(WorkoutLabelSuggester.suggest(ts(22, 18), 130, 50, mixed, zone))
    }
}
