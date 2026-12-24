package com.noop.ui

import com.noop.push.SelfHostedPushSettingsTest.FakePushPrefs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.LocalDate

/** The automatic max heart rate goes up when it was really reached, and one wrong reading cannot move it. */
class ObservedMaxHrTest {

    @Test
    fun aPeakCountsOnceAnotherDayComesClose() {
        assertEquals(194, confirmedMaxHr(listOf(180, 194, 191, 190), ageMax = 187))
        assertEquals("one day alone is not proof", 186, confirmedMaxHr(listOf(194, 186, 185), ageMax = 187))
        assertEquals(0, confirmedMaxHr(listOf(194), ageMax = 187))
        assertEquals(0, confirmedMaxHr(emptyList(), ageMax = 187))
    }

    @Test
    fun wrongReadingsAreIgnored() {
        assertEquals("one spike", 191, confirmedMaxHr(listOf(205, 191, 190), ageMax = 187))
        assertEquals("an impossible value, twice", 191, confirmedMaxHr(listOf(220, 219, 191, 190), ageMax = 187))
    }

    @Test
    fun anOldPeakSlowlyCountsForLess() {
        val day = LocalDate.of(2026, 1, 1)
        assertEquals("the first year in full", 194, fadedPeak(194, day, day.plusMonths(11)))
        assertEquals(193, fadedPeak(194, day, day.plusYears(1)))
        assertEquals(187, fadedPeak(194, day, day.plusYears(10)))
    }

    @Test
    fun zonesMoveWithTheProfile_untilTheUserSetsTheirOwn() {
        val profile = ProfileStore(FakePushPrefs()).apply { setAge(30); hrMaxSeen = 200 }
        fun starts() = profile.hrZoneSet.zones.map { it.lower.toInt() }
        assertEquals("no resting heart rate yet: shares of the max", listOf(100, 120, 140, 160, 180), starts())
        profile.hrRestMonth = 50
        assertEquals(listOf(110, 140, 155, 170, 185), starts())
        profile.hrMaxSeen = 190
        assertEquals(listOf(106, 134, 148, 162, 176), starts())

        profile.setCustomHrZonesEnabled(true)
        assertEquals("the editor starts from the zones in use", listOf(106, 134, 148, 162, 176), starts())
        profile.hrRestMonth = 60
        assertEquals("the user's own zones stay", listOf(106, 134, 148, 162, 176), starts())
        profile.setCustomHrZonesEnabled(false)
        assertEquals(112, starts().first())
    }

    @Test
    fun theProfileUsesTheHigherOfAgeAndActivities_andTheUserStillWins() {
        val profile = ProfileStore(FakePushPrefs()).apply { setAge(30) }
        assertEquals(187, profile.hrMax)
        assertNull("the age formula stays the engine's own", profile.hrMaxKnown)

        profile.hrMaxSeen = 180
        assertEquals("a lower peak does not pull it down", 187, profile.hrMax)
        profile.hrMaxSeen = 194
        assertEquals(194, profile.hrMax)
        assertEquals(194.0, profile.toUserProfile().hrMaxOverride, 0.0)

        profile.stepHrMax(1)
        assertEquals(195, profile.hrMax)
        profile.hrMaxSeen = 198
        assertEquals("the user's own number stays", 195, profile.hrMax)
        repeat(3) { profile.stepHrMax(1) }
        assertEquals("back on the automatic number is automatic", 0, profile.hrMaxOverride)
    }
}
