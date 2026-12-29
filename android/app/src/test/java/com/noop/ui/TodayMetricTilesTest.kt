package com.noop.ui

import com.noop.data.AppleDaily
import com.noop.data.DailyMetric
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Unit tests for the Today Weight + Steps tile fallback logic (issues #107, #150). The Calories tile
 * reads straight off DailyMetric, so the pure logic worth pinning is the two tiles with an imported
 * fallback source:
 *   - [weightTile] prefers that weight, else falls back to the SI profile weight with an honest
 *     "from profile" caption, always formatted through the unit toggle.
 *   - [stepsForDay] resolves the selected day's imported Apple Health / Health Connect step total —
 *     the Steps tile's fallback when the strap (e.g. a WHOOP 4.0) didn't bank an on-device count.
 */
class TodayMetricTilesTest {

    private fun stepsDay(deviceId: String, day: String, steps: Int?) =
        AppleDaily(deviceId = deviceId, day = day, steps = steps)

    // MARK: weightTile

    @Test
    fun weightTile_usesLatestReading_metric() {
        val t = weightTile(latestWeightKg = 74.5, profileWeightKg = 90.0, system = UnitSystem.METRIC)
        assertEquals("74.5 kg", t.value)
        assertEquals(WeightCaption.LATEST, t.caption)
    }

    @Test
    fun weightTile_usesLatestReading_imperial() {
        val t = weightTile(latestWeightKg = 100.0, profileWeightKg = 90.0, system = UnitSystem.IMPERIAL)
        // 100 kg * 2.20462 = 220.462 lb
        assertEquals("220.5 lb", t.value)
        assertEquals(WeightCaption.LATEST, t.caption)
    }

    @Test
    fun weightTile_fallsBackToProfile_withHonestCaption() {
        val t = weightTile(latestWeightKg = null, profileWeightKg = 75.0, system = UnitSystem.METRIC)
        assertEquals("75.0 kg", t.value)
        assertEquals(WeightCaption.FROM_PROFILE, t.caption)
    }

    @Test
    fun weightTile_profileFallbackRespectsImperial() {
        val t = weightTile(latestWeightKg = null, profileWeightKg = 75.0, system = UnitSystem.IMPERIAL)
        // 75 kg * 2.20462 = 165.3465 lb
        assertEquals("165.3 lb", t.value)
        assertEquals(WeightCaption.FROM_PROFILE, t.caption)
    }

    // MARK: stepsForDay — Today Steps-tile fallback to imported Apple Health / Health Connect (#150)

    @Test
    fun stepsForDay_nullWhenNeitherSourceCoversTheDay() {
        val apple = listOf(stepsDay("apple-health", "2026-01-01", 8000))
        assertNull(stepsForDay(apple, emptyList(), "2026-01-02"))
    }

    @Test
    fun stepsForDay_returnsImportedStepsForTheSelectedDay() {
        val apple = listOf(
            stepsDay("apple-health", "2026-01-01", 8000),
            stepsDay("apple-health", "2026-01-02", 11200),
        )
        assertEquals(11200, stepsForDay(apple, emptyList(), "2026-01-02"))
    }

    @Test
    fun stepsForDay_ignoresNullStepRowsForTheDay() {
        // A row exists for the day but carries no step count → treated as absent, not zero.
        val apple = listOf(stepsDay("apple-health", "2026-01-03", null))
        assertNull(stepsForDay(apple, emptyList(), "2026-01-03"))
    }

    @Test
    fun stepsForDay_unionsBothSources_takesTheLargerForTheDay() {
        // Both Apple Health and Health Connect can report the same day; take the larger (most complete)
        // rather than summing, so we never double-count overlapping sources.
        val apple = listOf(stepsDay("apple-health", "2026-01-04", 6000))
        val hc = listOf(stepsDay("health-connect", "2026-01-04", 9500))
        assertEquals(9500, stepsForDay(apple, hc, "2026-01-04"))
    }

    // MARK: restStageLowConfidence — H9. Surfaces the core ScoreConfidence rule: a high-efficiency night
    // whose deep+REM share is implausibly low is flagged low-confidence STAGING (a likely staging miss),
    // shown as a small "Estimated" badge on the Rest tile rather than faked stages. efficiency is the
    // engine's 0..1 fraction; restorative = deep+REM minutes. Never fabricated — reads only banked figures.

    private fun sleepDay(
        day: String = "2026-06-19",
        totalSleepMin: Double?,
        efficiency: Double?,
        deepMin: Double?,
        remMin: Double?,
    ) = DailyMetric(
        deviceId = "my-whoop", day = day,
        totalSleepMin = totalSleepMin, efficiency = efficiency, deepMin = deepMin, remMin = remMin,
    )

    // MARK: lastScoredRecoveryDay — the #543 carry-over selector that keeps the WHOLE recovery side
    // populated at the logical-day rollover (Charge ring + HRV / resting-HR / respiratory / SpO₂ tiles +
    // Synthesis / Contributors / Readiness), instead of blanking to "No Data" while live HR ticks. This
    // pins the GATE + SELECTION shared by all those read-outs. Mirrors the iOS TodayCarryOverTests.

    private fun recDay(
        day: String,
        recovery: Double?,
        hrv: Double? = null,
        rhr: Int? = null,
        spo2: Double? = null,
        resp: Double? = null,
    ) = DailyMetric(
        deviceId = "my-whoop", day = day, recovery = recovery,
        avgHrv = hrv, restingHr = rhr, spo2Pct = spo2, respRateBpm = resp,
    )

    @Test
    fun lastScoredRecoveryDay_carriesTheFreshestScoredPriorDay_whenTodayUnscoredAndPastCalibration() {
        val days = listOf(
            recDay("2026-06-17", 60.0),
            recDay("2026-06-18", 72.0),
            recDay("2026-06-19", null), // today, not scored yet
        )
        val carried = lastScoredRecoveryDay(
            days, selectedDayKey = "2026-06-19",
            isToday = true, todayScored = false, isCalibrating = false,
        )
        assertEquals("2026-06-18", carried?.day)
        assertEquals(72.0, carried?.recovery)
    }

    @Test
    fun lastScoredRecoveryDay_nothingCarried_whenTodayIsAlreadyScored() {
        val days = listOf(recDay("2026-06-18", 72.0), recDay("2026-06-19", 55.0))
        assertNull(
            lastScoredRecoveryDay(
                days, selectedDayKey = "2026-06-19",
                isToday = true, todayScored = true, isCalibrating = false,
            ),
        )
    }

    @Test
    fun lastScoredRecoveryDay_nothingCarried_whileCalibrating() {
        // Calibration owns its own "N of 4" Charge copy — the carry-over must stand down.
        val days = listOf(recDay("2026-06-18", 72.0), recDay("2026-06-19", null))
        assertNull(
            lastScoredRecoveryDay(
                days, selectedDayKey = "2026-06-19",
                isToday = true, todayScored = false, isCalibrating = true,
            ),
        )
    }

    @Test
    fun lastScoredRecoveryDay_nothingCarried_onANavigatedPastDay() {
        // A navigated past day with no score is missing data, not a rollover — never carry.
        val days = listOf(recDay("2026-06-17", 60.0), recDay("2026-06-18", 72.0))
        assertNull(
            lastScoredRecoveryDay(
                days, selectedDayKey = "2026-06-18",
                isToday = false, todayScored = false, isCalibrating = false,
            ),
        )
    }

    @Test
    fun lastScoredRecoveryDay_excludesTodaysOwnKey_soItNeverEchoesToday() {
        // Today carries vitals but no recovery — it must NOT be chosen (we'd echo today as "last night").
        val days = listOf(
            recDay("2026-06-18", 72.0),
            recDay("2026-06-19", null, hrv = 40.0),
        )
        val carried = lastScoredRecoveryDay(
            days, selectedDayKey = "2026-06-19",
            isToday = true, todayScored = false, isCalibrating = false,
        )
        assertEquals("2026-06-18", carried?.day)
    }

    @Test
    fun lastScoredRecoveryDay_null_whenNoPriorDayWasEverScored() {
        // A genuinely-never-scored history carries nothing — the tiles honestly stay "No Data".
        val days = listOf(recDay("2026-06-18", null), recDay("2026-06-19", null))
        assertNull(
            lastScoredRecoveryDay(
                days, selectedDayKey = "2026-06-19",
                isToday = true, todayScored = false, isCalibrating = false,
            ),
        )
    }

    @Test
    fun lastScoredRecoveryDay_carriedRow_keepsItsOwnMissingMetricsAsNull_neverFabricated() {
        // A metric the carried night genuinely lacks (e.g. a BLE-only night with no SpO₂) stays null on
        // the carried row, so the SpO₂ tile still resolves to "No Data" rather than a fabricated number.
        val days = listOf(
            recDay("2026-06-18", 72.0, hrv = 55.0, rhr = 50, spo2 = null, resp = 14.2),
            recDay("2026-06-19", null),
        )
        val carried = lastScoredRecoveryDay(
            days, selectedDayKey = "2026-06-19",
            isToday = true, todayScored = false, isCalibrating = false,
        )
        assertEquals(55.0, carried?.avgHrv)
        assertEquals(50, carried?.restingHr)
        assertNull(carried?.spo2Pct)
        assertEquals(14.2, carried?.respRateBpm)
    }

    // MARK: #547 carry-over future-day guard — a stray FUTURE-dated row (a bad strap clock wrote a day
    // past "today") must NEVER be picked as "last night"; that's exactly how #547's Today header read
    // "12 Jul". Belt-and-suspenders alongside the ingest gate + heal.

    @Test
    fun lastScoredRecoveryDay_neverCarriesAFutureDatedRow_547() {
        // A bad-clock row dated AFTER today sits at the end of the oldest→newest list; without the
        // day <= today filter, lastOrNull would pick it and surface "Last night · <future date>".
        val days = listOf(
            recDay("2026-06-18", 72.0),     // the real freshest scored prior day
            recDay("2026-07-12", 90.0),     // future-dated pollution (#547 "12 Jul")
        )
        val carried = lastScoredRecoveryDay(
            days, selectedDayKey = "2026-06-19",
            isToday = true, todayScored = false, isCalibrating = false,
            today = "2026-06-19",
        )
        assertEquals("2026-06-18", carried?.day)   // the future row is skipped
        assertEquals(72.0, carried?.recovery)
    }

    @Test
    fun lastScoredRecoveryDay_carriesTodayBoundaryDay_inclusive_547() {
        // A row dated exactly "today" (e.g. the local calendar day at a just-after-midnight rollover) is
        // NOT future — the <= today bound keeps it eligible so a legitimate carry-over is not dropped.
        val days = listOf(
            recDay("2026-06-18", 60.0),
            recDay("2026-06-19", 72.0),     // == today; eligible (it isn't the selected/unscored key)
        )
        val carried = lastScoredRecoveryDay(
            days, selectedDayKey = "2026-06-20",   // today's still-null logical key
            isToday = true, todayScored = false, isCalibrating = false,
            today = "2026-06-19",
        )
        assertEquals("2026-06-19", carried?.day)
        assertEquals(72.0, carried?.recovery)
    }

    // MARK: lastVitalsRow — the recovery-INDEPENDENT vitals carry (#543 follow-up). HRV / resting-HR /
    // respiratory exist without a recovery score, so this selector must carry the freshest STRICTLY-PRIOR
    // night that has ANY of them, NOT the freshest recovery-SCORED night. This is what keeps the overnight
    // HRV / Resting HR / Respiratory card in step with the (already-correct) per-field Key-Metrics tile
    // when a post-update re-analysis nulls last night's recovery while preserving its real vitals.

}
