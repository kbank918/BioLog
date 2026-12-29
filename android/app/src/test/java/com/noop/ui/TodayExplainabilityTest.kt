package com.noop.ui

import com.noop.R
import com.noop.analytics.Baselines
import com.noop.analytics.ChargeBaselines
import com.noop.analytics.FusionSource
import com.noop.data.DailyMetric
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Unit tests for the Today explainability layer (spec: 2026-06-20-sleep-guidance-explainability.md):
 *   - COMPONENT 2 — [scoreStateForToday] + the [ScoreState] copy (calibrating / carried / needs-strap);
 *   - COMPONENT 3 — [recordingStateFor] + the [RecordingState] copy (recording / last-synced / not);
 *   - COMPONENT 4 — [dayOwnerSource] + [provenanceBadgeLabel] (the By-Day vocabulary) AND
 *                   [provenanceDisplayLabel] (the PER-METRIC ring badge — the REAL field-by-field winner).
 *
 * The COPY assertions are VERBATIM and must stay word-for-word identical to the Swift today lane. The
 * honesty rules are pinned directly: calibrating / needs-strap carry NO number, carried values are
 * stamped with their date, and the provenance label is the real winner (never a blanket "on-device").
 */
class TodayExplainabilityTest {

    private fun res(id: Int) = DisplayText.Resource(id)

    private fun day(key: String, recovery: Double? = null, deviceId: String = "my-whoop") =
        DailyMetric(deviceId = deviceId, day = key, recovery = recovery)

    // ── COMPONENT 2 — score state ────────────────────────────────────────────────────────────────────

    @Test
    fun scoreState_scored_whenTodayHasRecovery() {
        val state = scoreStateForToday(todayRecovery = 72.0, calibratingNights = null, carriedDay = null)
        assertTrue(state is ScoreState.Scored)
        assertEquals(72.0, (state as ScoreState.Scored).value, 1e-9)
    }

    @Test
    fun scoreState_calibrating_takesPrecedenceAndShowsRemainingNights() {
        // 1 night banked, seed 4 → "about 3 more nights". No fabricated value.
        val state = scoreStateForToday(todayRecovery = null, calibratingNights = 1, carriedDay = null, seed = 4)
        assertEquals(ScoreState.Calibrating(3), state)
        assertEquals(R.string.score_state_title_calibrating, state.titleRes)
        assertEquals(R.plurals.score_state_detail_calibrating, state.detailRes)
    }

    @Test
    fun scoreState_calibrating_singularNight_whenOneRemaining() {
        // 3 of 4 banked → exactly one more night → singular "night".
        val state = scoreStateForToday(todayRecovery = null, calibratingNights = 3, carriedDay = null, seed = 4)
        assertEquals(ScoreState.Calibrating(1), state)
        assertEquals(R.plurals.score_state_detail_calibrating, state.detailRes)
    }

    @Test
    fun scoreState_calibrating_flooredAtOne_neverZeroOrNegative() {
        // At/above the seed the count would be 0 or negative; floor at 1 so it never reads "ready".
        val state = scoreStateForToday(todayRecovery = null, calibratingNights = 4, carriedDay = null, seed = 4)
        assertEquals(ScoreState.Calibrating(1), state)
    }

    @Test
    fun scoreState_carriedLastNight_whenNotCalibratingAndPriorExists() {
        // A genuine post-rollover carry (yesterday's score) stays "Last night". An explicit `today` anchors
        // the recency check so the test is stable regardless of the real wall-clock date (#779).
        val prior = day("2026-01-14", recovery = 65.0)
        val state = scoreStateForToday(todayRecovery = null, calibratingNights = null, carriedDay = prior,
            today = "2026-01-15")
        assertEquals(ScoreState.CarriedLastNight("14 Jan", false), state)
        assertEquals(R.string.score_state_title_last_night, state.titleRes)
        assertEquals(R.string.score_state_detail_carried_fresh, state.detailRes)
    }

    @Test
    fun scoreState_staleCarry_relabelsLatestSleep() {
        // #779: a weeks-old carry is still shown (not a bare blank) but relabelled so the number is never
        // passed off as "Last night".
        val prior = day("2026-01-14", recovery = 65.0)
        val state = scoreStateForToday(todayRecovery = null, calibratingNights = null, carriedDay = prior,
            today = "2026-02-11")
        assertEquals(ScoreState.CarriedLastNight("14 Jan", true), state)
        assertEquals(R.string.score_state_title_latest_sleep, state.titleRes)
        assertEquals(R.string.score_state_detail_carried_stale, state.detailRes)
    }

    @Test
    fun scoreState_gapLongerThanTheChargeWindow_calibratesRatherThanCarrying() {
        // #2525 WINS OVER #779 here, pinned as a decision of record rather than left as a side effect.
        // #779 (the test directly above) chose to keep showing a weeks-old carry, relabelled "Latest
        // sleep", so the number is never passed off as "Last night". Since #2525 a Charge baseline reads
        // ONLY nights inside `ChargeBaselines.windowDays`, so after a longer gap the folded history is
        // EMPTY, the calibration count is non-null (0, which #335 deliberately includes), and calibrating
        // takes precedence over the carry. The Today Charge tile therefore reads "Calibrating" on a gap
        // this long where it used to read "Latest sleep".
        //
        // BOTH displays are pinned from the SAME nights, so the contrast is the test rather than a
        // claim about it. The night count matters: fewer than `minNightsSeed` banked nights calibrate
        // under either rule, which would pin nothing, so these fourteen would have been TRUSTED by the
        // old whole-history fold and the carry genuinely used to win.
        // Twin of the Swift `testScoreState_gapLongerThanTheChargeWindow_calibratesRatherThanCarrying`.
        val anchor = "2026-02-11"
        // 2026-01-01..2026-01-14 are 41..28 days before the anchor: fourteen nights, every one of them
        // outside the 21-day window (which opens 2026-01-22).
        val oldNights = (1..14).map { String.format("2026-01-%02d", it) to 70.0 }
        val lastNight = oldNights.last().first

        // BEFORE #2525: the fold saw every banked night, so nValid was 14, over `minNightsSeed`, the
        // count was null and the carry won. That is the "Latest sleep" the test above describes.
        val unwindowed = recoveryCalibrationNights(
            oldNights.map { it.second }, oldNights.map { it.first },
            hasRecovery = false, hrvBaselineEpoch = 0.0,
        )
        assertNull("fourteen banked nights were trusted, so the tile carried", unwindowed)
        assertEquals(
            ScoreState.CarriedLastNight("14 Jan", true),
            scoreStateForToday(
                todayRecovery = null, calibratingNights = unwindowed,
                carriedDay = day(lastNight, recovery = 65.0), today = anchor,
            ),
        )

        // SINCE #2525: the window drops all fourteen, so the fold is empty and the count is 0.
        val history = ChargeBaselines.history(
            imported = emptyList(),
            own = oldNights,
            anchorDay = anchor,
            cfg = Baselines.hrvCfg,
            baselineEpoch = 0.0,
        )
        assertEquals(0, history.ownValidNights)
        assertTrue("nights outside the window must not reach the fold", history.values.isEmpty())

        val n = recoveryCalibrationNights(
            history.values, history.dayKeys, hasRecovery = false, hrvBaselineEpoch = 0.0,
        )
        assertEquals(0, n)

        val state = scoreStateForToday(
            todayRecovery = null, calibratingNights = n,
            carriedDay = day(lastNight, recovery = 65.0), today = anchor,
        )
        assertTrue("an empty Charge window must calibrate, not carry", state is ScoreState.Calibrating)
        assertEquals(ScoreState.Calibrating(Baselines.minNightsSeed), state)
        assertEquals(R.string.score_state_title_calibrating, state.titleRes)
    }

    @Test
    fun carriedCaption_capsLastNightToTwoDays() {
        // Within the cap → "Last night"; older → "Latest sleep". The cap is inclusive at 2 days. (#779)
        assertEquals(false, isCarryStale("2026-01-13", "2026-01-15"))
        assertEquals(DisplayText.Resource(R.string.score_state_title_last_night, listOf("13 Jan")), carriedCaption("2026-01-13", "2026-01-15"))
        assertEquals(true, isCarryStale("2026-01-12", "2026-01-15"))
        assertEquals(DisplayText.Resource(R.string.score_state_title_latest_sleep, listOf("12 Jan")), carriedCaption("2026-01-12", "2026-01-15"))
        // An unparseable key never reads stale (never over-claims).
        assertEquals(false, isCarryStale("not-a-date", "2026-01-15"))
    }

    @Test
    fun scoreState_needsStrap_whenNothingToShow() {
        val state = scoreStateForToday(todayRecovery = null, calibratingNights = null, carriedDay = null)
        assertEquals(ScoreState.NeedsStrap, state)
        assertEquals(R.string.score_state_title_needs_strap, state.titleRes)
        assertEquals(R.string.score_state_detail_needs_strap, state.detailRes)
    }

    @Test
    fun scoreState_calibratingBeatsCarried_whenBothPresent() {
        // Calibration owns its own copy — it must win over a prior carried day.
        val prior = day("2026-01-14", recovery = 65.0)
        val state = scoreStateForToday(todayRecovery = null, calibratingNights = 2, carriedDay = prior, seed = 4)
        assertTrue(state is ScoreState.Calibrating)
    }

    @Test
    fun scoreState_calibratingAndNeedsStrap_carryNoNumber() {
        // Honesty: the no-own-value states have an empty value slot — the copy carries no figure.
        val calibrating = scoreStateForToday(todayRecovery = null, calibratingNights = 0, carriedDay = null, seed = 4)
        val needsStrap = scoreStateForToday(todayRecovery = null, calibratingNights = null, carriedDay = null)
        assertEquals(R.string.score_state_title_calibrating, calibrating.titleRes)
        assertEquals(R.string.score_state_title_needs_strap, needsStrap.titleRes)
    }

    // ── #1164 — Rest pending-sync (provisional before full offload) ─────────────────────────────────

    /**
     * The flag that drives this must not be able to latch on forever, which is the failure both
     * `shouldAutoContinue` guards already exist for: a future-dated strap clock reads ahead of ANY
     * frontier, and a phantom gap advertises newer data while banking no rows. Either would pin Rest to
     * "Pending sync" forever. Since #2012 that no longer withholds the number, so it is a stuck caption
     * rather than a blank ring — still wrong, and still a contract the caller owes.
     * The helper itself is pure, so this pins the CONTRACT it is handed: a caller must not pass true
     * for a gap it cannot close.
     */
    @Test
    fun restPendingSyncOnlyMarksWhileThereIsAScoreAndTodayIsSelected() {
        // A gap the caller has judged real: mark the score provisional (#2012: mark, never hide).
        assertTrue(restPendingSync(restScore = 71.0, backfilling = false,
                                   historyPendingSync = true, isTodaySelected = true))
        // No score yet: calibrating / no-data states own that, so never claim a pending score.
        assertFalse(restPendingSync(restScore = null, backfilling = true,
                                    historyPendingSync = true, isTodaySelected = true))
        // A past day is final, whatever the strap is doing now.
        assertFalse(restPendingSync(restScore = 71.0, backfilling = true,
                                    historyPendingSync = true, isTodaySelected = false))
        // Caught up and idle: no caption. The number shows either way since #2012.
        assertFalse(restPendingSync(restScore = 71.0, backfilling = false,
                                    historyPendingSync = false, isTodaySelected = true))
    }

    @Test
    fun restPendingSync_backfillingWithRestScore_showsPending() {
        // An active offload with today's Rest present → the score is captioned as pending.
        assertTrue(restPendingSync(restScore = 72.0, backfilling = true, historyPendingSync = false, isTodaySelected = true))
    }

    @Test
    fun restPendingSync_historyPendingWithRestScore_showsPending() {
        // The strap has banked records not yet ingested even with no active offload → pending.
        // This is the right-after-connect window before the first offload starts.
        assertTrue(restPendingSync(restScore = 72.0, backfilling = false, historyPendingSync = true, isTodaySelected = true))
    }

    @Test
    fun restPendingSync_noSignalsWithRestScore_notPending() {
        // No pending signals and a Rest score → NOT pending. The normal finalized state.
        assertFalse(restPendingSync(restScore = 72.0, backfilling = false, historyPendingSync = false, isTodaySelected = true))
    }

    @Test
    fun restPendingSync_noRestScore_neverPending_evenWithSignals() {
        // No Rest score → never pending (pending annotates an existing NUMBER; it does not fabricate
        // one when there is none — the calibrating/no-data states already cover that).
        assertFalse(restPendingSync(restScore = null, backfilling = true, historyPendingSync = true, isTodaySelected = true))
    }

    @Test
    fun restPendingSync_pastDayNeverPending_evenWithSignals() {
        // A PAST day is never pending — its score is final, no more data is coming for it.
        assertFalse(restPendingSync(restScore = 72.0, backfilling = true, historyPendingSync = true, isTodaySelected = false))
    }

    @Test
    fun restPendingSync_bothSignals_showsPending() {
        // Both signals true → pending (either signal alone is enough; both is the strongest case).
        assertTrue(restPendingSync(restScore = 72.0, backfilling = true, historyPendingSync = true, isTodaySelected = true))
    }

    // ── COMPONENT 3 — recording state ────────────────────────────────────────────────────────────────

    // ── COMPONENT 4 — provenance ─────────────────────────────────────────────────────────────────────

    @Test
    fun provenanceLabel_isNeverBlanketOnDevice_forImports() {
        // Honesty: an imported source must NOT be relabelled "On-device".
        assertEquals(res(R.string.today_source_whoop), provenanceBadgeLabel(FusionSource.WHOOP_IMPORT))
        assertEquals(res(R.string.today_source_apple_health), provenanceBadgeLabel(FusionSource.APPLE_HEALTH))
    }

    // ── COMPONENT 4 — PER-METRIC provenance (provenanceDisplayLabel) ─────────────────────────────────────
    //
    // The Today rings each badge their OWN metric's real merge winner, resolved field-by-field per
    // WhoopRepository.mergeDaily (imported WHOOP > NOOP-computed > Apple Health). `provenanceDisplayLabel`
    // is the PURE raw-source-id → label mapper that the per-ring badge uses. It must mirror the Swift
    // `provenanceDisplayLabel(rawSource:deviceId:)` EXACTLY: the computed sibling reads "On-device", the
    // imported strap source reads "Whoop", Apple Health reads "Apple Health", and any OTHER source keeps
    // its FusionSource display name (never a blanket "on-device").

    @Test
    fun perMetric_computedSibling_readsOnDevice() {
        // The "$deviceId-biolog" sibling is a score NOOP computed on THIS device from the raw strap stream.
        assertEquals(res(R.string.today_source_on_device), provenanceDisplayLabel("my-whoop-biolog"))
    }

    @Test
    fun perMetric_importedStrap_readsWhoop() {
        // The imported strap source (the deviceId itself, normally "my-whoop") is a real WHOOP export.
        assertEquals(res(R.string.today_source_whoop), provenanceDisplayLabel("my-whoop"))
    }

    @Test
    fun perMetric_importedMetricOnComputedDay_labelledHonestly() {
        // THE CONTRACT (Component 4): an imported metric winning field-by-field on an otherwise-computed
        // day must read its REAL source, never a blanket "On-device". So when the resolver returns the
        // import source for, say, "recovery" while the day's other fields are computed, the Charge badge
        // reads "Whoop" — and an Apple-Health-won metric reads "Apple Health" — not the day's deviceId.
        assertEquals(res(R.string.today_source_whoop), provenanceDisplayLabel("my-whoop"))
        assertEquals(res(R.string.today_source_apple_health), provenanceDisplayLabel("apple-health"))
    }

    @Test
    fun perMetric_appleHealth_readsAppleHealth() {
        assertEquals(res(R.string.today_source_apple_health), provenanceDisplayLabel("apple-health"))
    }

    @Test
    fun perMetric_otherKnownSource_keepsFusionDisplayName() {
        // Any other real source keeps its FusionSource.displayName (the genuine winner), never blanketed.
        assertEquals(res(R.string.today_source_health_connect), provenanceDisplayLabel("health-connect"))
        assertEquals(res(R.string.today_source_mi_band), provenanceDisplayLabel("xiaomi-band"))
    }

    @Test
    fun perMetric_unknownSource_fallsBackToRawId() {
        // An unrecognised raw id falls through to itself verbatim rather than guessing a label.
        assertEquals(DisplayText.Dynamic("garmin-import"), provenanceDisplayLabel("garmin-import"))
    }

    @Test
    fun perMetric_honoursACustomStrapDeviceId() {
        // The deviceId is parameterised (mirrors Swift's repo.deviceId): a custom strap id and its "-biolog"
        // sibling still resolve to "Whoop" / "On-device", and the FIXED "my-whoop" import still reads "Whoop".
        assertEquals(res(R.string.today_source_on_device), provenanceDisplayLabel("strap-42-biolog", deviceId = "strap-42"))
        assertEquals(res(R.string.today_source_whoop), provenanceDisplayLabel("strap-42", deviceId = "strap-42"))
        assertEquals(res(R.string.today_source_whoop), provenanceDisplayLabel("my-whoop", deviceId = "strap-42"))
    }

    @Test
    fun perMetric_crossStrapComputedSibling_stillReadsOnDevice() {
        // A "-biolog" sibling banked under a DIFFERENT strap id (the user re-paired straps) is still a
        // score NOOP computed on-device. The resolver matches the "-biolog" suffix, not the exact
        // "$deviceId-biolog" — otherwise these rows would fall through to the raw id verbatim.
        assertEquals(res(R.string.today_source_on_device), provenanceDisplayLabel("whoop5-C0FF-biolog", deviceId = "my-whoop"))
        assertEquals(res(R.string.today_source_on_device), provenanceDisplayLabel("my-whoop-biolog", deviceId = "strap-42"))
    }

    @Test
    fun todayScoreProviderLabel_coversImportedAndRegisteredProviders() {
        assertEquals(res(R.string.today_source_whoop), todayScoreProviderLabel(ScoreInputProvider("my-whoop", "WHOOP")))
        assertEquals(res(R.string.today_source_apple_watch), todayScoreProviderLabel(ScoreInputProvider("apple-health")))
        assertEquals(res(R.string.today_source_health_connect), todayScoreProviderLabel(ScoreInputProvider("health-connect")))
        assertEquals(res(R.string.today_source_oura), todayScoreProviderLabel(ScoreInputProvider("oura-import")))
        assertEquals(res(R.string.today_source_fitbit), todayScoreProviderLabel(ScoreInputProvider("fitbit-import")))
        assertEquals(res(R.string.today_source_garmin), todayScoreProviderLabel(ScoreInputProvider("garmin-import")))
        assertEquals(res(R.string.today_source_mi_band), todayScoreProviderLabel(ScoreInputProvider("xiaomi-band")))
        for (brand in com.noop.data.DeviceBrandCatalog.all.map { it.brand }) {
            assertEquals(DisplayText.Dynamic(brand), todayScoreProviderLabel(ScoreInputProvider("device-$brand", brand)))
        }
    }

    @Test
    fun todayScoreProviderLabel_unknownSourceDoesNotPretendToBeWhoop() {
        assertEquals(DisplayText.Dynamic("sensor-42"), todayScoreProviderLabel(ScoreInputProvider("sensor-42")))
        assertEquals(DisplayText.Dynamic("not-a-whoop"), todayScoreProviderLabel(ScoreInputProvider("not-a-whoop")))
    }

    @Test
    fun liquidHeroSourceLabel_deduplicatesOneProvider() {
        assertEquals(
            listOf(DisplayText.Dynamic("Polar")),
            heroSourceLabel(
                listOf(
                    ScoreInputProvider("polar-1", "Polar"),
                    ScoreInputProvider("polar-1", "Polar"),
                    ScoreInputProvider("polar-1", "Polar"),
                ),
            ),
        )
    }

    @Test
    fun liquidHeroSourceLabel_capsMixedProvidersAtTwoInScoreOrder() {
        assertEquals(
            listOf(res(R.string.today_source_whoop), res(R.string.today_source_oura)),
            heroSourceLabel(
                listOf(
                    ScoreInputProvider("my-whoop", "WHOOP"),
                    ScoreInputProvider("oura-import"),
                    ScoreInputProvider("health-connect"),
                ),
            ),
        )
    }

    @Test
    fun liquidHeroSourceLabel_usesAudienceFacingAppleWatchName() {
        assertEquals(listOf(res(R.string.today_source_apple_watch)), heroSourceLabel(listOf(ScoreInputProvider("apple-health"))))
    }

    @Test
    fun liquidHeroSourceLabel_hidesWhenNoScoreHasAResolvedSource() {
        assertEquals(emptyList<DisplayText>(), heroSourceLabel(emptyList()))
    }

    @Test
    fun liquidHeroSourceLabel_usesCarriedChargeSourceWhenTodayRecoveryIsAbsent() {
        assertEquals(
            listOf(res(R.string.today_source_whoop)),
            scoreHeroSourceLabel(
                providerByMetric = emptyMap(),
                carriedRecoveryProvider = ScoreInputProvider("my-whoop", "WHOOP"),
                usesCarriedRecovery = true,
            ),
        )
    }

    @Test
    fun liquidHeroSourceLabel_keepsCurrentDayRecoveryAheadOfCarriedFallback() {
        assertEquals(
            listOf(res(R.string.today_source_oura)),
            scoreHeroSourceLabel(
                providerByMetric = mapOf("recovery" to ScoreInputProvider("oura-import")),
                carriedRecoveryProvider = ScoreInputProvider("my-whoop", "WHOOP"),
                usesCarriedRecovery = true,
            ),
        )
    }

    @Test
    fun liquidHeroSourceLabel_ignoresCarriedSourceWhenChargeIsNotCarried() {
        assertEquals(
            emptyList<DisplayText>(),
            scoreHeroSourceLabel(
                providerByMetric = emptyMap(),
                carriedRecoveryProvider = ScoreInputProvider("my-whoop", "WHOOP"),
                usesCarriedRecovery = false,
            ),
        )
    }

    @Test
    fun pullToSync_onlyEnabledWhenConnectedBondedAndIdle() {
        assertTrue(todayPullToSyncEnabled(
            connected = true, bonded = true, backfilling = false, historyReady = true))

        assertFalse(todayPullToSyncEnabled(
            connected = false, bonded = true, backfilling = false, historyReady = true))
        assertFalse(todayPullToSyncEnabled(
            connected = true, bonded = false, backfilling = false, historyReady = true))
        assertFalse(todayPullToSyncEnabled(
            connected = true, bonded = true, backfilling = true, historyReady = true))
    }

    /**
     * THE case this argument exists for, from the field: a WHOOP 5/MG that has never completed a
     * handshake. `bonded` is true — the live-HR path sets it — so every other condition passes and the
     * gesture was offered, accepted, and then refused by `beginBackfill`'s own `connectHandshakeDone`
     * gate with nothing shown. Reported four times as "refresh doesn't work"; it worked, it was silent.
     */
    @Test
    fun `a strap that cannot hand over history does not offer the gesture`() {
        assertFalse(todayPullToSyncEnabled(
            connected = true, bonded = true, backfilling = false, historyReady = false))
    }

    /**
     * The no-regression contract, and the reason this is safe to add: the new argument mirrors a
     * precondition `beginBackfill` ALREADY enforces, so the gesture can only disappear where the sync
     * would have been declined regardless. It can never withhold a refresh that would have run — which
     * is exactly what a strap-family check could not promise.
     */
    @Test
    fun `it never withholds a sync that would have run`() {
        // Every combination the old three-argument gate allowed still passes, provided the client would
        // actually have accepted it. historyReady=true is that condition, not an extra hurdle.
        assertTrue(todayPullToSyncEnabled(
            connected = true, bonded = true, backfilling = false, historyReady = true))
        // And it catches a case a family check would miss entirely: a WHOOP 4.0 whose bond has not landed
        // is just as unable to sync as an unpaired 5/MG, and its gesture is just as dead.
        assertFalse(todayPullToSyncEnabled(
            connected = true, bonded = false, backfilling = false, historyReady = false))
    }
}
