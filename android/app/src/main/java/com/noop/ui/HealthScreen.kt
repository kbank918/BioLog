package com.noop.ui

import com.noop.R
import androidx.compose.foundation.Canvas
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.automirrored.filled.MenuBook
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Sync
import android.widget.Toast
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.noop.analytics.CircadianEngine
import com.noop.analytics.IllnessSignalEngine
import com.noop.analytics.LabMarkerCategory
import com.noop.analytics.V5HealthSignals
import com.noop.analytics.FitnessAgeEngine
import com.noop.analytics.VitalityEngine
import com.noop.analytics.FitnessAgeReadiness
import com.noop.analytics.FitnessReadinessItem
import com.noop.analytics.FitnessReadinessRole
import com.noop.analytics.FitnessReadinessStatus
import com.noop.analytics.SkinTempDisplay
import com.noop.analytics.VitalBands
import com.noop.ble.LiveState
import com.noop.data.DailyMetric
import com.noop.data.LabMarkerRow
import com.noop.data.Vo2MaxEstimator
import java.time.LocalDate
import java.util.Locale
import kotlin.math.roundToInt
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

// MARK: - Health Monitor (ported from Strand/Screens/HealthView.swift)
//
// Live heart-rate hero (streaming HR + HR-zone read-out, derived from the strap's
// R-R stream when the HR field reads 0), then a uniform grid of the body's vital
// signs (respiratory rate, blood O2, resting HR, HRV, skin temp) as fixed-height
// StatTiles, each tinted and captioned with its in-range state. Re-skinned to the
// locked NOOP component system: every surface is a NoopCard/StatTile, every chart
// is a Canvas chart — no ad-hoc card heights or paddings.
//
// macOS parity note: live HR zone/%max reads the user's ProfileStore max heart rate,
// matching Settings/onboarding. SpO2 / respiratory / skin-temp are sleep-window
// aggregates, so the "Vital Signs" grid is sourced from today's DailyMetric.

@Composable
fun HealthScreen(
    vm: AppViewModel,
    onVitalClick: (String) -> Unit = {},
    onOpenLabBook: () -> Unit = {},
) {
    val context = LocalContext.current
    val profile = remember { ProfileStore.from(context.applicationContext) }
    // Full merged daily history — feeds the personal-baseline banding of the vitals grid.
    val days by vm.recentDays.collectAsStateWithLifecycle()
    // v5 skin-temp suite engine results (Cycle / Body clock / Illness heads-up), recomputed each
    // analytics pass and published by the ViewModel. Cycle awareness gates on its opt-in pref.
    val v5Signals by vm.v5Signals.collectAsStateWithLifecycle()
    val cycleEnabled by vm.cycleTrackingEnabled.collectAsStateWithLifecycle()
    val cycleHidden by vm.cycleAwarenessHidden.collectAsStateWithLifecycle()
    val periodStarts by vm.periodStarts.collectAsStateWithLifecycle()
    var showCycleTracker by remember { mutableStateOf(false) }
    // #103: collect reactively (not .value) so the Latest-readings card recomposes on its own when the
    // SpO₂ candidate map updates, matching VitalSignsScreen — not only incidentally via `days`.
    val spo2CandidateByDay by vm.spo2CandidateByDay.collectAsStateWithLifecycle()
    val hrvOverCountByDay by vm.hrvOverCountByDay.collectAsStateWithLifecycle()   // #1118
    var cuffRows by remember { mutableStateOf<List<LabMarkerRow>>(emptyList()) }
    LaunchedEffect(Unit) {
        cuffRows = vm.repo.labMarkersByCategory(LAB_STRAP_DEVICE_ID, LabMarkerCategory.BLOOD_PRESSURE.raw)
    }

    // LIQUID SKY BACKDROP (the pilot pattern — LiquidScreenSky.kt): the time-of-day liquid sky settles into
    // the theme canvas behind this screen's top region, full-bleed up behind the status bar via the
    // scaffold's topBackground plumbing, replacing the classic scene backdrop. Static (LiquidSkyStatic,
    // inside the helper) — never an animated sky behind a scrolling list. Gated on the shared "Day-cycle
    // background" pref (default ON) exactly like Today; OFF passes null so the scaffold paints the flat
    // surface canvas instead.
    val showDayCycleBackground = remember { NoopPrefs.showDayCycleBackground(context) }
    val skyBehindCards = remember { NoopPrefs.skyBehindCards(context) }

    LazyScreenScaffold(
        title = uiString(R.string.nav_vitals),
        topBackground = screenBackdropSlot(showDayCycleBackground, skyBehindCards),
        // Sky-behind-cards fills the viewport so the transparent cards reveal the sky the whole way
        // down (Today / Trends / Sleep / metric-detail parity - same two prefs, same two behaviours).
        fullBleedBackground = screenBackdropFullBleed(showDayCycleBackground, skyBehindCards),
    ) {
        // [days], not today's row: imported history fills this screen even when today has none yet.
        if (days.isEmpty()) {
            // Even with no history yet, a freshly-connected strap can be told to sync now (#364) — the
            // manual "Sync now" + honest status sits above the empty state so it's always reachable.
            item { SyncStatusSection(vm = vm, onSyncNow = { vm.syncNow() }) }
            item { Spacer(Modifier.height(Metrics.selectorTopUp)) }
            item { HealthEmptyState() }
        } else {
            item {
                val vitals = latestVitals(
                    days,
                    UnitPrefs.temperature(LocalContext.current),
                    spo2CandidateByDay,
                    NoopPrefs.spo2CandidateDisplay(LocalContext.current),
                    hrvOverCountByDay = hrvOverCountByDay,   // #1118
                    // Raw SpO₂ counts exist on a WHOOP 4.0 only; without them the tile shows blood pressure.
                ).map { if (it.key == "spo2raw" && it.value == null) bloodPressureVital(cuffRows) else it }
                Column {
                    // The page title already names them; this line only dates them.
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            asOfLabel(newestReadingDay(vitals)).orEmpty(),
                            style = NoopType.subhead, color = Palette.textSecondary, modifier = Modifier.weight(1f),
                        )
                        InfoButton(
                            uiString(R.string.l10n_health_screen_vital_signs_e7d9e1b1),
                            uiString(R.string.l10n_health_screen_spo_respiratory_rate_and_skin_temperature_0ae0ad8f),
                        )
                    }
                    VitalsGrid(vitals, onVitalClick = { if (it == "bp") onOpenLabBook() else onVitalClick(it) })
                    if (showsHrOnlyNote(days)) {
                        Text(
                            uiString(R.string.l10n_today_screen_this_night_was_staged_from_heart_rate_4d0f1f9b),
                            style = NoopType.caption, color = Palette.textTertiary, modifier = Modifier.padding(top = 8.dp),
                        )
                    }
                }
            }
            item {
                WeeklyScoresSection(vm, days, profile, onOpen = onVitalClick, onOpenLabBook = onOpenLabBook)
            }
            // Skin temperature (v5 pillar): each card only when it has something to say, and no empty slot when none has.
            if (hasSkinTempNews(v5Signals, cycleEnabled, cycleAwarenessVisible(profile.sex, cycleHidden))) {
                item {
                    SkinTempSuiteSection(
                        signals = v5Signals,
                        cycleEnabled = cycleEnabled,
                        // #801: gate the cycle-awareness OPT-IN to profiles it can apply to (sex-gated, pure
                        // helper). Matches iOS SkinTempSection.cycleOptInApplies.
                        cycleOptInApplies = cycleAwarenessVisible(profile.sex, cycleHidden),
                        onEnableCycle = { vm.setCycleTrackingEnabled(true) },
                        onLogPeriod = { vm.logPeriodStart() },
                        onOpenCycleTracker = { showCycleTracker = true },
                        // #801: symmetric off-control, in the place it was turned on.
                        onTurnOffCycle = { vm.setCycleTrackingEnabled(false) },
                    )
                }
            }
            item { LabBookRow(onOpenLabBook) }
        }
    }

    if (showCycleTracker) {
        v5Signals?.cycle?.let { cycle ->
            CycleTrackerDialog(
                result = cycle,
                starts = periodStarts,
                onLog = vm::logPeriodStart,
                onDelete = vm::deletePeriodStart,
                onDeleteAll = vm::deleteAllPeriodStarts,
                onDismiss = { showCycleTracker = false },
            )
        }
    }
}

// MARK: - Sync status + "Sync now" (#364)
//
// Manual "Sync now" control + honest sync status, mirroring HealthView.swift's SyncStatusSection (which
// itself mirrors this screen's Android Sync-now button). Reads only LiveState (connection + backfill +
// last-sync), so the ~1Hz HR hero doesn't drag it through re-renders. The button reaches the BLE engine's
// gated entry point (vm.syncNow → WhoopBleClient.syncNow) — a no-op when no strap is connected or a sync
// is already running, so it's safe regardless of state. The status line explains itself when no strap is
// connected; while a sync runs it shows the shared in-progress note + live chunk count; otherwise it
// shows when history last synced.

@Composable
private fun SyncStatusSection(vm: AppViewModel, onSyncNow: () -> Unit) {
    // PERF (#scroll-jank): collect the BLE live state HERE, inside the leaf, instead of receiving it
    // from the screen body. The live object identity changes ~1Hz with each HR tick; reading it at body
    // scope recomposed the whole Health screen. Scoping the collection to this section confines that
    // ~1Hz churn to the (cheap) sync card alone. The fields read below are slow-changing; only this
    // leaf re-runs per tick. Appearance + behaviour identical.
    val live by vm.live.collectAsStateWithLifecycle()
    // The strap link is usable for a manual offload kick (matches WhoopBleClient.syncNow's own gate).
    // historyReady, not `bonded`: on a 5/MG the live-HR path sets `bonded` for a strap that has never
    // completed a handshake, so this button enabled itself and beginBackfill then declined it silently.
    val canSync = live.connected && live.bonded && live.historyReady && !live.backfilling
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        SectionHeader(
            "Sync",
            overline = "Strap history",
            trailing = if (live.connected) "Connected" else "Offline",
        )

        NoopCard(tint = Palette.chargeColor) {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                // Status line: an in-progress note while syncing (with the live chunk count), an honest
                // "not connected" pill, a last-synced read-out, else a "ready to sync"/"pairing" pill.
                when {
                    live.backfilling -> SyncingHistoryNote(chunks = live.syncChunksThisSession)
                    !live.connected -> StatePill(
                        title = uiString(R.string.l10n_health_screen_no_strap_connected_fb37b99e),
                        tone = StrandTone.Neutral,
                        showsDot = false,
                    )
                    live.lastSyncAt != null -> Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(Metrics.space8),
                    ) {
                        StatePill(title = uiString(R.string.l10n_health_screen_history_synced_8339779d), tone = StrandTone.Positive)
                        Text(
                            relativeAgo(live.lastSyncAt!!),
                            style = NoopType.footnote,
                            color = Palette.textSecondary,
                        )
                    }
                    else -> StatePill(
                        // Same condition as the button below it. Keyed on `bonded` this said "Ready to
                        // sync", not pulsing, directly above a DISABLED Sync now — on exactly the strap
                        // that cannot sync. Before the button was gated the two agreed (both wrong);
                        // gating one without the other is what made them contradict.
                        title = if (live.historyReady) "Ready to sync" else uiString(R.string.health_sync_pill_not_fully_paired),
                        tone = StrandTone.Accent,
                        showsDot = true,
                        pulsing = !live.historyReady,
                    )
                }

                // "Sync now" — routed through the unified NoopButton (Secondary, full-width) so the label
                // sits centred at the standard control height like every other primary control, matching
                // HealthView.swift's `NoopButton(..., kind: .secondary, fullWidth: true)`. Disabled unless
                // connected+bonded and not already syncing; the gated BLE entry point is a safe no-op
                // otherwise. (Total pending records are unknowable from the protocol, so no progress %.)
                NoopButton(
                    text = if (live.backfilling) "Syncing…" else "Sync now",
                    leadingIcon = Icons.Filled.Sync,
                    kind = NoopButtonKind.Secondary,
                    fullWidth = true,
                    enabled = canSync,
                    modifier = Modifier.semantics {
                        contentDescription = if (canSync) {
                            "Sync now. Pulls your strap's stored history immediately, without waiting " +
                                "for the next automatic sync."
                        } else if (live.backfilling) {
                            "Sync now. A sync is already in progress."
                        } else if (live.connected) {
                            uiString(R.string.health_sync_hint_needs_full_pairing)
                        } else {
                            "Sync now. Connect your strap first."
                        }
                    },
                    onClick = onSyncNow,
                )

                Text(
                    syncHelperText(live),
                    style = NoopType.footnote,
                    color = Palette.textTertiary,
                )
            }
        }
    }
}

/** The helper line below the Sync-now button: explains the current state (syncing / offline / pairing /
 *  ready), copy-matched to HealthView.swift's SyncStatusSection.helperText. */
private fun syncHelperText(live: LiveState): String = when {
    live.backfilling -> "Pulling your strap's stored history. This drains oldest-first; a deep backlog " +
        "now continues automatically across passes instead of waiting between syncs."
    !live.connected -> "Connect your strap to sync its stored history. Until then, only imported data " +
        "shows here."
    // historyReady, not `bonded`. This branch already said the right thing and simply never fired on the
    // strap that needed it: `bonded` is set by the live-HR path, so a 5/MG that never completed a
    // handshake fell through to the "syncs right away" line, directly under a Sync-now button that had
    // just been disabled. Same condition as the button and the card title, so all three agree.
    !live.historyReady ->
        "Sync now needs the strap's full secure pairing, which hasn't completed. Until it does, the " +
            "strap can't hand over its stored history."
    else -> "Syncs your strap's stored history right away, instead of waiting for the next automatic sync."
}

// MARK: - Lab Book row

/** The way into the Lab Book (your own bloods, blood pressure and body numbers) from Vitals. */
@Composable
private fun LabBookRow(onOpenLabBook: () -> Unit) {
    RecordRow(
        icon = Icons.AutoMirrored.Filled.MenuBook,
        tint = Palette.metricCyan,
        title = uiString(R.string.l10n_health_screen_lab_book_f966c140),
        subtitle = "Bloods, blood pressure, body numbers",
        onClick = onOpenLabBook,
    )
}

/** One navigation row: a tinted glyph, a title + subtitle, and a
 *  trailing chevron, wrapped in a clickable NoopCard with a combined accessibility label. */
@Composable
private fun RecordRow(
    icon: ImageVector,
    tint: Color,
    title: String,
    subtitle: String,
    onClick: () -> Unit,
) {
    // liquidPress on the whole tappable row — the SAME interactionSource drives the clickable + the press
    // so the card settles inward on tap (the pilot LiquidPressStyle feel). Nav route is unchanged.
    val interaction = remember { MutableInteractionSource() }
    NoopCard(
        modifier = Modifier
            .liquidPress(interaction)
            .clickable(
                interactionSource = interaction,
                indication = null,
                onClick = onClick,
            )
            .semantics { contentDescription = uiString(R.string.l10n_health_screen_title_subtitle_8d9004e8, title, subtitle) },
        padding = Metrics.space16,
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(Metrics.space12),
        ) {
            Box(
                modifier = Modifier
                    .size(34.dp)
                    .clip(RoundedCornerShape(Metrics.cornerSm))
                    .background(tint.copy(alpha = 0.14f)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(18.dp))
            }
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(Metrics.space2)) {
                Text(title, style = NoopType.headline, color = Palette.textPrimary)
                Text(subtitle, style = NoopType.footnote, color = Palette.textTertiary)
            }
            Icon(
                Icons.Filled.ChevronRight,
                contentDescription = null,
                tint = Palette.textTertiary,
                modifier = Modifier.size(18.dp),
            )
        }
    }
}

// MARK: - Skin-temperature suite (v5 pillar) — a Health section
//
// Composes the locked SkinTempCardsScreen cards from the engine RESULTS the ViewModel publishes:
//   • Cycle awareness — OPT-IN (default OFF). Shows the opt-in card until enabled, then the result card.
//   • Body clock — rendered only when the engine could read a rhythm; until then it is silently absent.
//   • Illness heads-up — rendered only when the engine returned a non-quiet level, mirroring the existing
//     amber-alert treatment; never a diagnosis.
// Every card carries its own privacy + non-clinical copy; the section header keeps the umbrella framing.

/**
 * #801: whether the cycle-awareness OPT-IN invitation should be offered for a profile with this [sex]
 * value. Cycle phase is read from the menstrual skin-temperature shift, so the invitation is NOT offered
 * for a male profile; "female"/"nonbinary" (and any unrecognised value, default-show rather than hide)
 * qualify. Pure so it's unit-tested directly; mirrors the iOS SkinTempSection.cycleOptInApplies
 * (`profile.sex.lowercased() != "male"`). ProfileStore.sex is "male" | "female" | "nonbinary".
 */
internal fun cycleOptInApplies(sex: String): Boolean = sex.lowercase(Locale.US) != "male"

/** #hide-cycle: whether the cycle-awareness OFFER is VISIBLE — eligible by sex AND not hidden by the
 *  user's "not for me" opt-out. USER-controlled, never age-based. Pure, unit-tested; twin of iOS
 *  ProfileStore.cycleAwarenessVisible(sex:hidden:). */
internal fun cycleAwarenessVisible(sex: String, hidden: Boolean): Boolean =
    cycleOptInApplies(sex) && !hidden

/** Whether [SkinTempSuiteSection] would draw any card. Mirrors its four conditions. */
internal fun hasSkinTempNews(
    signals: V5HealthSignals.Snapshot?, cycleEnabled: Boolean, cycleOptInApplies: Boolean,
): Boolean = signals?.illness?.let { it.level != IllnessSignalEngine.Level.QUIET } == true ||
    (if (cycleEnabled) signals?.cycle != null else cycleOptInApplies) ||
    signals?.bodyClock?.let { it.confidence != CircadianEngine.PhaseConfidence.UNREADABLE } == true

@Composable
private fun SkinTempSuiteSection(
    signals: V5HealthSignals.Snapshot?,
    cycleEnabled: Boolean,
    // #801: whether the cycle-awareness opt-in invitation is offered for this profile (sex-gated).
    cycleOptInApplies: Boolean,
    onEnableCycle: () -> Unit,
    onLogPeriod: () -> Unit,
    onOpenCycleTracker: () -> Unit,
    // #801: symmetric off-control, surfaced on the live card.
    onTurnOffCycle: () -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        SectionHeader(
            "Skin Temperature",
            info = uiString(R.string.l10n_health_screen_cycle_phase_body_clock_and_illness_59e2d9a4),
        )

        // Illness heads-up first when it has something to say (it's the most time-sensitive card).
        signals?.illness?.let { illness ->
            if (illness.level != IllnessSignalEngine.Level.QUIET) {
                HeadsUpCard(result = illness, distance = signals.illnessDistance)
            }
        }

        // Cycle awareness (#801): when ON, the live result carries a symmetric off-control. When OFF, the
        // opt-in invitation is shown ONLY for profiles it can apply to (sex-gated); a male profile that
        // previously enabled it still sees its existing card, only the invitation is gated.
        if (cycleEnabled) {
            signals?.cycle?.let {
                CycleAwarenessCard(
                    result = it,
                    onLogPeriod = onLogPeriod,
                    onOpenDetail = onOpenCycleTracker,
                    onTurnOff = onTurnOffCycle,
                )
            }
        } else if (cycleOptInApplies) {
            CycleAwarenessOptInCard(onEnable = onEnableCycle)
        }

        signals?.bodyClock?.takeIf { it.confidence != CircadianEngine.PhaseConfidence.UNREADABLE }
            ?.let { BodyClockCard(estimate = it) }
    }
}

// MARK: - Fitness Age
//
// The on-device "Fitness Age": a weekly number (the engine keys it to each week's Saturday) that maps
// resting HR + recent activity against population norms for your age. The AUTHORITATIVE value is the
// latest "fitness_age" the IntelligenceEngine writes into metricSeries under the computed "-biolog"
// source — this section only READS it; it never recomputes the headline. The box carries the number and the
// gap to your age; the "i" says it is a fitness comparison (± 5 yr), never a biological age. When no value
// exists yet we show the readiness checklist instead, so the user knows exactly what's still needed.

/** Fitness Age readiness from what a screen can see: RHR coverage over the last 7 merged daily rows
 *  (drives the "N more nights" countdown), a scored-strain day as the activity signal, and the profile
 *  basics. Shared by the Health hub's [WeeklyScoresSection] and the Today card's [VitalDetailScreen]
 *  tap-through so ONE gate feeds both surfaces (no drift). Returns (rhrDays, readiness) — rhrDays also
 *  feeds the not-ready lead. Approximate by design; the weekly value is the authority, this explains gaps. */
@Composable
private fun rememberFitnessReadiness(days: List<DailyMetric>, profile: ProfileStore): Pair<Int, FitnessAgeReadiness> {
    val rhrDays = remember(days) { days.takeLast(7).count { it.restingHr != null } }
    val readiness = remember(days, profile.age, profile.sex, profile.waistCm) {
        val activityDays = days.takeLast(7).count { it.strain != null }
        FitnessAgeEngine.assessReadiness(
            hasAge = profile.age > 0,
            hasSex = profile.sex.isNotBlank(),
            rhrDays = rhrDays,
            activityDays = activityDays,
            hasHeightWeight = profile.heightCm > 0 && profile.weightKg > 0,
            hasWaist = profile.waistCm > 0,
        )
    }
    return rhrDays to readiness
}

/**
 * The scores that move once a week, one box each, opening its own history. What they mean and what would
 * sharpen them is behind the "i".
 */
@Composable
private fun WeeklyScoresSection(
    vm: AppViewModel, days: List<DailyMetric>, profile: ProfileStore,
    onOpen: (String) -> Unit, onOpenLabBook: () -> Unit,
) {
    val context = LocalContext.current
    // metricSeries has no Flow, so these are read again whenever the history or a weekly recompute changes.
    var scores by remember { mutableStateOf<Map<String, Double?>?>(null) }
    // The not-ready card's refresh button recomputes Fitness Age now and bumps this, re-running the read.
    var refreshTick by remember { mutableStateOf(0) }
    var refreshing by remember { mutableStateOf(false) }
    val weeklyTick by vm.weeklyScoresTick.collectAsStateWithLifecycle()
    LaunchedEffect(days, refreshTick, weeklyTick) {
        scores = listOf("fitness_age", "vo2max_est", "vitality", "body_age").associateWith { key ->
            runCatching { vm.repo.latestMetricComputedUnion(vm.activeStrapId, key)?.value }.getOrNull()
        }
    }
    val read = scores ?: return   // not read yet: drawing the "not ready" card for a moment would be wrong
    val fitnessAge = read["fitness_age"]
    val vitality = read["vitality"]
    val tiles = listOfNotNull(
        fitnessAge?.let { fitnessAgeTile(it, profile.age) },
        read["vo2max_est"]?.let { HealthTile(DashboardCard.VO2MAX, it.roundToInt().toString()) },
        vitality?.let {
            HealthTile(
                DashboardCard.VITALITY, it.roundToInt().toString(), vitalityVerdict(it),
                read["body_age"]?.let { age -> "Body Age ${age.roundToInt()}" },
            )
        },
    )
    val drivers = remember(days, profile.age) { vitalityDrivers(days, profile.age).sortedBy { it.lnHazard } }
    val info = listOfNotNull(
        drivers.firstOrNull()?.takeIf { it.lnHazard < 0 && vitality != null }
            ?.let { uiString(R.string.l10n_health_screen_helping_most_best_label_edee8773, it.label) },
        drivers.lastOrNull()?.takeIf { it.lnHazard > 0 && vitality != null }
            ?.let { uiString(R.string.l10n_health_screen_holding_you_back_worst_label_863a1809, it.label) },
        "Fitness Age: " + uiString(R.string.l10n_health_screen_5_yr_a_fitness_comparison_not_418aa11d),
        // On the end of its scale the age stops moving while VO₂max does not (#2184).
        uiString(R.string.l10n_health_screen_fitness_age_stops_here_vo_max_383d989a)
            .takeIf { fitnessAge != null && fitnessAgeBoundSymbol(fitnessAge).isNotEmpty() },
        uiString(R.string.l10n_health_screen_add_your_waist_for_a_more_accurate_vo_max_829f5e1e)
            .takeIf { profile.waistCm <= 0.0 },
        "Vitality: " + uiString(R.string.l10n_health_screen_a_wellness_estimate_from_your_habits_d00f36de),
    ).joinToString("\n\n")

    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        SectionHeader("Weekly scores", info = info)
        if (tiles.isNotEmpty()) {
            NoopCard(padding = Metrics.space16) {
                HealthTileRows(tiles) { card -> dashboardCardMetricKey(card)?.let(onOpen) }
            }
        }
        if (fitnessAge == null) {
            // Leads with a countdown of the nights still needed, then the checklist.
            val (rhrDays, readiness) = rememberFitnessReadiness(days, profile)
            FitnessReadinessCard(
                readiness = readiness,
                lead = fitnessReadyLead(rhrDays, profile.age > 0, profile.sex.isNotBlank()),
                refreshing = refreshing,
                onOpenLabBook = onOpenLabBook,
                onRefresh = {
                    refreshing = true
                    vm.refreshFitnessAgeNow { wrote ->
                        refreshing = false
                        refreshTick++
                        Toast.makeText(
                            context,
                            if (wrote) "Fitness Age updated."
                            else "Not enough wear yet — keep your strap on overnight.",
                            Toast.LENGTH_SHORT,
                        ).show()
                    }
                },
            )
        }
    }
}

/** What moves the Vitality score, from the last 7 days. Averages the way the stored score does
 *  (IntelligenceEngine.vitalityRows): median resting HR and HRV, mean sleep and steps. */
private fun vitalityDrivers(days: List<DailyMetric>, age: Int): List<VitalityEngine.Contribution> {
    val last7 = days.takeLast(7)
    val nights = last7.mapNotNull { it.totalSleepMin }.map { it / 60.0 }.filter { it > 0 }
    fun median(a: List<Double>): Double? {
        if (a.isEmpty()) return null
        val s = a.sorted(); val n = s.size
        return if (n % 2 == 1) s[n / 2] else (s[n / 2 - 1] + s[n / 2]) / 2.0
    }
    return VitalityEngine.contributions(VitalityEngine.Inputs(
        chronoAge = age.toDouble(),
        restingHR = median(last7.mapNotNull { it.restingHr?.toDouble() }),
        sleepHours = nights.takeIf { it.isNotEmpty() }?.average(),
        sleepConsistency = VitalityEngine.sleepConsistency(nights),
        rmssd = median(last7.mapNotNull { it.avgHrv }),
        rmssdNorm = VitalityEngine.rmssdNorm(age.toDouble()),
        steps = com.noop.analytics.IntelligenceEngine.finishedDaySteps(last7),
    ))
}

/**
 * The symbol a stored Fitness Age needs when it is sitting on a reporting bound (#2173).
 *
 * `FitnessAgeEngine` clamps to [minAge, maxAge], so every model output below 20 is stored as exactly
 * 20.0 and every output above 80 as exactly 80.0. A reader cannot tell those from a genuine 20 or 80,
 * and the number looks as exact as any other, which is what makes a floored reading read like a sync
 * or scoring fault rather than the edge of the scale.
 *
 * Decided from the value rather than carried out of the engine deliberately. The clamp returns the
 * bound constant itself, so equality is exact and needs no tolerance, and deciding here covers the
 * weekly rows already persisted, which no flag added today could reach. The cost is that a reading
 * that is genuinely 20.0 is also called "20 or younger", which is true of it, so nothing is claimed
 * that is not known. Saying "<20" would need the unclamped value, and that is gone by the time
 * anything is stored.
 */
internal fun fitnessAgeBoundSymbol(value: Double): String = when {
    value <= FitnessAgeEngine.minAge -> "≤"
    value >= FitnessAgeEngine.maxAge -> "≥"
    else -> ""
}

/** The not-ready card's lead: a concrete countdown of nights-of-wear still needed (from the shared
 *  [FitnessAgeEngine.nightsUntilReady]), noting the profile basics only when actually missing. Copy is kept
 *  WORD-FOR-WORD identical to the iOS `fitnessReadyLead` (HealthView) so the two platforms match. */
private fun fitnessReadyLead(rhrDays: Int, hasAge: Boolean, hasSex: Boolean): String {
    val remaining = FitnessAgeEngine.nightsUntilReady(rhrDays)
    val needsBasics = !hasAge || !hasSex
    return when {
        remaining == 0 && !needsBasics -> "A few more days and we can show your Fitness Age."
        remaining == 0 && needsBasics  -> "Add your age and sex below and we can show your Fitness Age."
        remaining == 1 && !needsBasics -> "1 more night of wear and we can show your Fitness Age."
        remaining == 1 && needsBasics  -> "1 more night of wear, plus your age and sex below, and we can show your Fitness Age."
        !needsBasics -> "$remaining more nights of wear and we can show your Fitness Age."
        else         -> "$remaining more nights of wear, plus your age and sex below, and we can show your Fitness Age."
    }
}

/** The readiness checklist card: each input as a ✓ / ⚠ / ○ glyph + its detail, grouped by role into
 *  "Drives your Fitness Age" and "Sharpens your VO₂max". Shown while there is no value yet: it leads with the
 *  [lead] countdown and floats the required-missing items to the top of their group. */
@Composable
private fun FitnessReadinessCard(
    readiness: FitnessAgeReadiness,
    lead: String = "",
    // When set, a small refresh affordance sits by the lead and forces an
    // immediate Fitness Age recompute; [refreshing] swaps it for a spinner while that runs.
    onRefresh: (() -> Unit)? = null,
    refreshing: Boolean = false,
    onOpenLabBook: (() -> Unit)? = null,
) {
    val drivesAge = readiness.items
        .filter { it.role == FitnessReadinessRole.DRIVES_AGE }
        .sortedBy(::readinessSortKey)
    val unlocksVo2 = readiness.items
        .filter { it.role == FitnessReadinessRole.UNLOCKS_VO2MAX }
        .sortedBy(::readinessSortKey)

    NoopCard(tint = Palette.chargeColor) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space16)) {
            Column(verticalArrangement = Arrangement.spacedBy(Metrics.space4)) {
                Row(verticalAlignment = Alignment.Top) {
                    Text(
                        lead.ifBlank { "A few more days and we can show your Fitness Age." },
                        style = NoopType.headline,
                        color = Palette.textPrimary,
                        modifier = Modifier.weight(1f),
                    )
                    // Force-recompute affordance: NOOP scores Fitness Age weekly, so this lets an
                    // impatient user apply it NOW from stored data (no strap needed). Spinner while it runs.
                    if (onRefresh != null) {
                        if (refreshing) {
                            CircularProgressIndicator(
                                modifier = Modifier.size(20.dp),
                                strokeWidth = 2.dp,
                                color = Palette.accent,
                            )
                        } else {
                            IconButton(onClick = onRefresh, modifier = Modifier.size(28.dp)) {
                                Icon(
                                    Icons.Filled.Refresh,
                                    contentDescription = uiString(R.string.l10n_health_screen_refresh_fitness_age_now_85fc516f),
                                    tint = Palette.accent,
                                )
                            }
                        }
                    }
                }
                Text(
                    uiString(R.string.l10n_health_screen_it_compares_your_resting_heart_rate_e83e00f5),
                    style = NoopType.subhead,
                    color = Palette.textSecondary,
                )
            }

            ReadinessGroup(title = uiString(R.string.l10n_health_screen_drives_your_fitness_age_9d0d1219), items = drivesAge, onOpenLabBook = onOpenLabBook)
            ReadinessGroup(title = uiString(R.string.l10n_health_screen_sharpens_your_vo_max_c9d52991), items = unlocksVo2, onOpenLabBook = onOpenLabBook)

            Text(
                uiString(R.string.l10n_health_screen_weight_height_and_waist_add_a_fd2699f5),
                style = NoopType.footnote,
                color = Palette.textTertiary,
            )
        }
    }
}

/** Sort key: required-missing first, then partial, then the rest. */
private fun readinessSortKey(item: FitnessReadinessItem): Int = when {
    item.required && item.status == FitnessReadinessStatus.MISSING -> 0
    item.status == FitnessReadinessStatus.MISSING -> 1
    item.status == FitnessReadinessStatus.PARTIAL -> 2
    else -> 3
}

@Composable
private fun ReadinessGroup(title: String, items: List<FitnessReadinessItem>, onOpenLabBook: (() -> Unit)? = null) {
    if (items.isEmpty()) return
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.space8)) {
        Overline(title)
        items.forEach { ReadinessRow(it, onOpenLabBook) }
    }
}

@Composable
private fun ReadinessRow(item: FitnessReadinessItem, onOpenLabBook: (() -> Unit)? = null) {
    // #2: a still-unsatisfied input that CAN be filled in the Lab Book (age/sex/body metrics/waist) gets a
    // "Fix in Lab Book" tap; strap-driven inputs (resting-HR/activity coverage) don't. Mirrors iOS.
    val fixable = onOpenLabBook != null && item.status != FitnessReadinessStatus.SATISFIED &&
        item.key in setOf("age", "sex", "bodyMetrics", "waist")
    val glyph = when (item.status) {
        FitnessReadinessStatus.SATISFIED -> "✓"
        FitnessReadinessStatus.PARTIAL -> "⚠"
        FitnessReadinessStatus.MISSING -> "○"
    }
    val glyphColor = when (item.status) {
        FitnessReadinessStatus.SATISFIED -> Palette.statusPositive
        FitnessReadinessStatus.PARTIAL -> Palette.statusWarning
        FitnessReadinessStatus.MISSING -> Palette.textTertiary
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .semantics { contentDescription = uiString(R.string.l10n_health_screen_item_label_item_detail_5985e927, item.label, item.detail) },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Metrics.space10),
    ) {
        Text(
            glyph,
            style = NoopType.captionNumber,
            color = glyphColor,
            modifier = Modifier.width(16.dp),
        )
        Text(
            item.label,
            style = NoopType.subhead,
            color = Palette.textPrimary,
            modifier = Modifier.weight(1f),
        )
        if (fixable) {
            Text(
                uiString(R.string.health_fix_in_lab_book),
                style = NoopType.footnote,
                color = Palette.accent,
                modifier = Modifier.clickable { onOpenLabBook?.invoke() },
            )
        } else {
            Text(
                item.detail,
                style = NoopType.footnote,
                color = Palette.textTertiary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

internal fun yearWord(years: Int): String = if (kotlin.math.abs(years) == 1) "year" else "years"

@Composable
fun VitalSignsScreen(vm: AppViewModel, onVitalClick: (String) -> Unit = {}) {
    val days by vm.recentDays.collectAsStateWithLifecycle()
    val spo2CandidateByDay by vm.spo2CandidateByDay.collectAsStateWithLifecycle()
    val hrvOverCountByDay by vm.hrvOverCountByDay.collectAsStateWithLifecycle()   // #1118
    var selectedDayOffset by remember { mutableIntStateOf(0) }
    val selectedDay = remember(selectedDayOffset) { LocalDate.now().minusDays(selectedDayOffset.toLong()) }
    val selectedDayKey = remember(selectedDay) { selectedDay.toString() }
    val selectedMetric = remember(days, selectedDayKey) { days.lastOrNull { it.day == selectedDayKey } }
    val tempUnit = UnitPrefs.temperature(LocalContext.current)
    // Read the toggle here in the composable body, NOT inside remember{} — LocalContext.current is a
    // @Composable read and is illegal inside the calculation lambda; pass the resolved value in + key on it.
    val spo2CandidateDisplay = NoopPrefs.spo2CandidateDisplay(LocalContext.current)
    val skinTempPreferred = UnitPrefs.skinTempPreferred(LocalContext.current)   // #1846, same rule
    val vitals = remember(selectedMetric, days, tempUnit, spo2CandidateByDay, spo2CandidateDisplay,
                          hrvOverCountByDay, skinTempPreferred) {
        selectedMetric?.let {
            vitalsFor(it, days, tempUnit, spo2CandidateByDay, spo2CandidateDisplay, hrvOverCountByDay,
                      skinTempPreferred)   // #1846
        }.orEmpty()
    }

    ScreenScaffold(
        title = uiString(R.string.l10n_health_screen_vital_signs_e7d9e1b1),
    ) {
        RecentDaySelectorBar(selectedOffset = selectedDayOffset, onSelect = { selectedDayOffset = it })
        if (selectedMetric == null || vitals.all { it.value == null }) {
            DataPendingNote(
                title = missingVitalsTitle(selectedDayOffset),
                body = "Try Yesterday or 2 days ago from the bar above if the strap or import did not produce a daily vitals snapshot yet.",
            )
        } else {
            VitalsGrid(vitals, onVitalClick, captionMode = VitalCaptionMode.RANGE)
        }
    }
}

// MARK: - Vitals grid (uniform StatTiles)

@Composable
private fun VitalsGrid(
    vitals: List<Vital>,
    onVitalClick: (String) -> Unit,
    captionMode: VitalCaptionMode = VitalCaptionMode.AS_OF,
) {
    val newest = newestReadingDay(vitals)
    // Temperature display preference (D#103). Skin temp is stored in °C; the toggle re-labels it to °F.
    // Display-only — banding still runs on the stored °C value.
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        // A uniform 2-column grid of fixed-height tiles. The macOS LazyVGrid is
        // adaptive(min: 168); on phones two columns is the faithful equivalent.
        vitals.chunked(2).forEach { rowVitals ->
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(Metrics.gap),
            ) {
                rowVitals.forEach { v ->
                    // liquidPress on the tappable vital tile — the SAME interactionSource drives its
                    // clickable + the press so the whole tile settles inward on tap (the pilot feel).
                    // Keyed on the vital key so each tile keeps a stable source across recomposition.
                    // The detail route (onVitalClick) is unchanged.
                    val tileInteraction = remember(v.key) { MutableInteractionSource() }
                    VitalTile(
                        modifier = Modifier
                            .weight(1f)
                            .liquidPress(tileInteraction)
                            .clickable(
                                interactionSource = tileInteraction,
                                indication = null,
                            ) { onVitalClick(v.key) }
                            .semantics { contentDescription = v.accessibilityText },
                        vital = v,
                        value = v.formattedValue ?: "—",
                        caption = when (captionMode) {
                            // The header carries the date they share; a tile only says what is unusual.
                            VitalCaptionMode.AS_OF -> if (v.value == null) v.stateCaption else vitalNote(v, newest)
                            VitalCaptionMode.RANGE -> v.rangeCaption ?: v.stateCaption
                        },
                    )
                }
                // Pad an odd final row so the tile keeps half-width, matching the grid.
                if (rowVitals.size == 1) Spacer(Modifier.weight(1f))
            }
        }

    }
}

// MARK: - Vital model

@Composable
private fun VitalTile(
    vital: Vital,
    modifier: Modifier = Modifier,
    value: String = vital.formattedValue ?: "—",
    caption: String?,
) {
    NoopCard(modifier = modifier.height(Metrics.tileHeight), padding = Metrics.space14) {
        Column {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Overline(vital.label, modifier = Modifier.weight(1f))
                VerdictDot(vital.verdict)
            }
            Spacer(Modifier.weight(1f))
            Text(
                text = value,
                style = NoopType.tileValueLarge,
                color = Palette.textPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            // A metric-tinted sparkline trail with a glowing "now" end-cap, mirroring Today's tiles.
            // Hidden below two points so a sparse vital shows the caption with no flat trail.
            if (vital.sparkline.size > 1) {
                TileSparkline(
                    values = vital.sparkline,
                    color = vital.metricColor,
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(20.dp)
                        .padding(top = Metrics.space4),
                )
            }
            caption?.let {
                Text(
                    text = it,
                    style = NoopType.footnote,
                    color = Palette.textTertiary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = Metrics.space2),
                )
            }
        }
    }
}

/**
 * A compact metric-tinted sparkline for a tile trail: a soft gradient fill under a coloured line,
 * capped with a glowing end-cap (a halo + white core) at the latest point so it reads as "now".
 * Built locally with Canvas + Palette colours (there is no shared tile-spark composable), mirroring
 * the Bevel chart end-cap used on the macOS sparkline and the Today HR chart. Decorative — the tile
 * already carries a combined contentDescription, so the spark is not separately announced.
 */
@Composable
private fun TileSparkline(values: List<Double>, color: Color, modifier: Modifier = Modifier) {
    Canvas(modifier = modifier.clipToBounds()) {
        if (values.size < 2 || size.width <= 0f || size.height <= 0f) return@Canvas
        val strokePx = 2f
        val pad = strokePx + 2f
        val usableH = (size.height - pad * 2).coerceAtLeast(1f)
        val lo = values.min()
        val hi = values.max()
        val span = (hi - lo).takeIf { it > 0.0 } ?: 1.0
        val n = values.size
        fun xFor(i: Int): Float = if (n > 1) size.width * i / (n - 1) else 0f
        fun yFor(v: Double): Float {
            val norm = ((v - lo) / span).toFloat().coerceIn(0f, 1f)
            return pad + (1f - norm) * usableH
        }
        val pts = values.mapIndexed { i, v -> Offset(xFor(i), yFor(v)) }

        // Soft gradient fill under the curve.
        val fillPath = Path().apply {
            moveTo(pts.first().x, size.height)
            lineTo(pts.first().x, pts.first().y)
            for (i in 1 until pts.size) lineTo(pts[i].x, pts[i].y)
            lineTo(pts.last().x, size.height)
            close()
        }
        drawPath(
            path = fillPath,
            brush = Brush.verticalGradient(
                colors = listOf(
                    color.copy(alpha = StrandAlpha.chartFillSoft),
                    Color.Transparent,
                ),
                startY = 0f,
                endY = size.height,
            ),
        )

        // The line, tinted lighter → full at the leading edge so it reads as building toward "now".
        val linePath = Path().apply {
            moveTo(pts.first().x, pts.first().y)
            for (i in 1 until pts.size) lineTo(pts[i].x, pts[i].y)
        }
        drawPath(
            path = linePath,
            brush = Brush.horizontalGradient(
                colors = listOf(color.copy(alpha = 0.5f), color),
                startX = 0f,
                endX = size.width,
            ),
            style = Stroke(width = strokePx, cap = StrokeCap.Round, join = StrokeJoin.Round),
        )

        // Glowing "now" end-cap at the latest point: a soft halo + white core.
        val end = pts.last()
        drawCircle(color = color.copy(alpha = 0.30f), radius = 6f, center = end)
        drawCircle(color = color.copy(alpha = 0.65f), radius = 3.5f, center = end)
        drawCircle(color = Palette.tipCore, radius = 1.6f, center = end)
    }
}

internal data class VitalDetailModel(
    val key: String,
    val title: String,
    val unit: String,
    val color: Color,
    val readings: List<VitalReading>,
    val format: (Double) -> String,
    /** #1847: why the screen is not showing what Settings asked for. Null when it is. */
    val fallbackNote: String? = null,
) {
    /** (day, value) projection the trend chart + range helpers consume — SAME order as [readings], so the
     *  chart, the header count, and the table can never drift apart. */
    val points: List<Pair<String, Double>> get() = readings.map { it.day to it.value }
}

/** Metric-detail keys that are NOT plain DailyMetric columns but series the engines/importers persist
 *  (Fitness Age + Vitality under the computed strap, Steps estimate, Apple active energy). Each Today
 *  dashboard card taps through to ITS OWN focused trend here (2026-07-03), so these load their
 *  series from the repo on demand rather than off the cached `days` columns. Mirrors iOS metricDetail. */
// #1391/#1404: vo2max_est is a COMPUTED weekly series under the "-biolog" spine, like fitness_age/vitality —
// so its detail must route to buildSeriesVitalDetail (which reads metricSeriesComputedUnion), NOT the
// DailyMetric-backed buildVitalDetail. #1404 added the vo2max_est CASE to the series builder but omitted it
// here, so isSeriesBacked was false and the tap-through fell to the DailyMetric builder → empty trend.
private val SERIES_BACKED_VITAL_KEYS = setOf("fitness_age", "vitality", "steps_est", "active_kcal", "rest", "vo2max_est")

/**
 * #1617: which empty-state copy a vital with fewer than two readings should show.
 *
 * The default ("not enough history yet") is honest for any vital NOOP can actually chart from this
 * strap - keep wearing it and readings accumulate. Note the test is chartable, NOT measured: a WHOOP
 * 4.0 measures blood oxygen and still cannot fill that card. For Blood Oxygen the default can be a
 * countdown that never completes:
 *
 *  - **WHOOP 4.0.** What is missing is a second CHANNEL, not a conversion. `HIST_V24` declares
 *    `spo2RedOff = 68` / `spo2IrOff = 70` and both fields carry plausible varying values, which is why
 *    this originally read as "the maths is simply unimplemented". Three captures from two contributors
 *    on two platforms say otherwise - two of them overnight (11.2 h and 7.9 h, worn and asleep) and one
 *    spanning a full 22 h day and night: `ir` is `red` plus a constant. Across 1172 consecutive
 *    sample transitions in one 22-hour capture, both moved by the IDENTICAL amount 1171 times - the only
 *    exception being the single moment the offset itself stepped (110 -> 132) - and within each segment
 *    `corr(red, ir)` is exactly +1.000. The offset also differs between captures (100 / 110 / 132), so
 *    `k` is a property of the DATA rather than a constant our decode introduced.
 *
 *    What that does not settle - and does not need to - is WHY the two track. A second emitter locked to
 *    the first, or a strap-derived value at offset 70 computed from the one at 68, fit the evidence
 *    equally well, and nothing here can separate them. It does not matter: either way offset 70 carries
 *    no information offset 68 lacks, which is the only question a percentage depends on. Resist the urge
 *    to resolve it before concluding, since the conclusion does not turn on it.
 *
 *    Ratio-of-ratios needs two INDEPENDENT wavelengths. When `ir = red + k` the ratio is a deterministic
 *    function of `red` alone and carries no oxygenation information, so anything computed from it would
 *    restate the red channel while looking like a percentage - the exact failure #194 was withdrawn for.
 *    A scan of every u16 offset in the 104-byte record found no independent channel either: the best
 *    candidate by variety correlates +0.975 and +0.874 with `ir` (one figure per offset segment), and
 *    the genuinely uncorrelated fields
 *    have 0-65331 ranges (counters or CRC material, not optical magnitudes).
 *
 *    So waiting cannot help and importing can - and the reason is the banked record, NOT an absent
 *    sensor and NOT missing arithmetic. The strap-computed `@82` percentage that does exist is gated to
 *    `hist_version == 18`, a 5/MG layout. This bounds the record type examined, not the hardware: a live
 *    stream or another record type remains untested (#1617).
 *  - **5/MG with the estimate off.** The candidate exists but ships default-off and unverified, so the
 *    screen stays empty until the user turns it on. Naming the switch beats implying more nights.
 *  - **5/MG with it on.** Genuinely just needs nights, so the default copy is right.
 *
 * [family] must come from the REGISTRY (`DeviceFamily.forRegistryDevice`), never a live-connection
 * flag: such a flag reads false for a 4.0, for an Oura ring and for nothing-connected alike, and an
 * Oura DOES produce SpO2 (`nightlySpo2CeilingMean`'s 0x6F ceiling@100). Telling that user their
 * WHOOP 4.0 lacks the sensor would be worse than the countdown this replaces. A null family - a
 * positively non-WHOOP brand, or a row not yet loaded - therefore falls through to the neutral copy
 * rather than claiming a generation that has not been established (#1086/#171).
 *
 * Pure and Compose-free so the decision is unit-tested without a device or a strap. Android-only:
 * iOS's metric detail already points at import rather than promising accumulation.
 */
internal data class VitalEmptyState(@StringRes val titleRes: Int, @StringRes val bodyRes: Int)

internal fun spo2EmptyState(
    key: String,
    family: com.noop.protocol.DeviceFamily?,
    candidateDisplayOn: Boolean,
): VitalEmptyState {
    val default = VitalEmptyState(
        R.string.l10n_health_screen_not_enough_history_yet_0e2f93b6,
        R.string.l10n_health_screen_this_vital_needs_at_least_two_0e41b8b0,
    )
    if (key != "spo2") return default
    return when {
        family == com.noop.protocol.DeviceFamily.WHOOP4 -> VitalEmptyState(
            R.string.l10n_health_screen_no_blood_oxygen_percentage_from_a_1d3d383e,
            R.string.l10n_health_screen_your_strap_banks_the_raw_optical_b52a0f80,
        )
        family == com.noop.protocol.DeviceFamily.WHOOP5 && !candidateDisplayOn -> VitalEmptyState(
            R.string.l10n_health_screen_the_blood_oxygen_estimate_is_turned_4c403ab2,
            R.string.l10n_health_screen_your_strap_reports_a_blood_oxygen_349fe34a,
        )
        else -> default
    }
}

@Composable
fun VitalDetailScreen(vm: AppViewModel, key: String) {
    val days by vm.recentDays.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val tempUnit = UnitPrefs.temperature(context)
    // The Effort detail renders per the user's Effort display scale (0-100 vs 0-21), like the Today tile.
    val effortScale = UnitPrefs.effortScale(context)
    // #103/queue-11a follow-up: same reactive source the Key Metrics tile already collects (empty when
    // the toggle is OFF, since the engine writes nothing) — reused here so this screen's spo2 candidate
    // fallback (in buildVitalDetail) stays in sync with the tile it drills in from.
    //
    // The FLOW is swapped per metric, not the collect call. Only the Blood Oxygen detail reads this map,
    // but this composable serves every vital, and subscribing the real flow runs a database union
    // (`metricSeriesComputedUnion`) that Resting HR / HRV / Skin Temp would pay for and discard —
    // `WhileSubscribed(5_000)` means arriving more than five seconds after the tile unsubscribed re-runs
    // it, which is the normal Today → Health → tap path. Gating the CALL instead (`key == "spo2" && …`)
    // would put a composable in a conditionally-evaluated position and corrupt the slot table when the
    // key changes; swapping the flow keeps exactly one unconditional call site. It also keeps the
    // `remember` below stable for every other vital, since the map is then a constant.
    val candidateFlow: StateFlow<Map<String, Double>> = remember(key) {
        if (key == "spo2") vm.spo2CandidateByDay else MutableStateFlow(emptyMap())
    }
    val spo2CandidateByDay by candidateFlow.collectAsStateWithLifecycle()
    // Profile drives the Fitness Age readiness/countdown shown when that vital has no value yet.
    val profile = remember { ProfileStore.from(context.applicationContext) }
    val isSeriesBacked = key in SERIES_BACKED_VITAL_KEYS
    val isStepsDetail = key == "steps_est"
    // #1617: the ACTIVE strap's family, resolved brand-aware from the registry rather than from a live
    // flag. Null until the row loads, and null for a non-WHOOP device; both fall through to the neutral
    // empty-state copy, so this never claims a generation it has not established.
    //
    // Collected from activeStrapIdFlow, NOT the `activeStrapId` getter: that getter is documented as
    // source-compatibility for existing call sites, and reading it here would not re-key this on a strap
    // switch, so the copy could keep describing the previous device.
    //
    // The registry read is skipped for every other vital. Only the Blood Oxygen empty state consults the
    // family, and a DB round-trip that Resting HR / HRV / Skin Temp pay for and discard is the same waste
    // the candidateFlow above is shaped to avoid. The produceState CALL stays unconditional - gating the
    // call would put a composable in a conditionally-evaluated position and corrupt the slot table when
    // the key changes - so only the work inside it is conditional.
    val activeStrapId by vm.activeStrapIdFlow.collectAsStateWithLifecycle()
    val strapFamily by produceState<com.noop.protocol.DeviceFamily?>(null, activeStrapId, key) {
        value = if (key != "spo2" || activeStrapId == null) {
            null
        } else {
            val row = runCatching { vm.pairedDevices() }.getOrDefault(emptyList())
                .firstOrNull { it.id == activeStrapId }
            com.noop.protocol.DeviceFamily.forRegistryDevice(row?.model, row?.brand)
        }
    }

    // Series-backed metrics are loaded async from metricSeries; the plain daily vitals build synchronously
    // off the cached `days`. `seriesLoaded` guards the empty-state so a still-loading trend doesn't flash
    // "not enough history" before its rows arrive.
    var seriesDetail by remember(key) { mutableStateOf<VitalDetailModel?>(null) }
    var seriesLoaded by remember(key) { mutableStateOf(false) }
    // Manual-refresh plumbing for the Fitness Age not-ready state (readiness branch below): the refresh
    // button recomputes then bumps this tick, re-running the series read so a fresh value shows at once.
    var refreshTick by remember { mutableStateOf(0) }
    var refreshing by remember { mutableStateOf(false) }
    if (isSeriesBacked) {
        LaunchedEffect(key, refreshTick) {
            seriesDetail = buildSeriesVitalDetail(vm, key)
            seriesLoaded = true
        }
    }
    // #1846: read the preference OUTSIDE remember (a Composable call is not allowed in its calculation)
    // and make it a KEY, so flipping the setting rebuilds the model instead of serving a cached one.
    val skinTempPreferred = UnitPrefs.skinTempPreferred(LocalContext.current)
    val detail = if (isSeriesBacked) seriesDetail
    else remember(days, key, tempUnit, effortScale, spo2CandidateByDay, skinTempPreferred) {
        buildVitalDetail(days, key, tempUnit, effortScale, spo2CandidateByDay, skinTempPreferred)
    }
    var range by remember { mutableStateOf(ChartRange.MONTH) }
    // The only daily vital with a reading through the day behind it.
    val hourly by produceState(emptyList<com.noop.data.HrBucket>(), key) {
        if (key == "rhr") {
            val now = System.currentTimeMillis() / 1000
            value = runCatching { vm.repo.hrBucketsUnion(vm.activeStrapId, now - 86_400, now) }.getOrDefault(emptyList())
        }
    }

    // #430 parity: the detail carries the SAME backdrop as the screen that pushed it — the day-cycle sky
    // when the setting is on (full-viewport when "Sky behind cards" is also on, so the transparent cards
    // reveal it the whole way down; the top band otherwise), the plain canvas when off. Same gates the
    // Today screen uses.
    val showDayCycleBackground = remember { NoopPrefs.showDayCycleBackground(context) }
    val skyBehindCards = remember { NoopPrefs.skyBehindCards(context) }
    ScreenScaffold(
        title = detail?.title ?: if (isStepsDetail) uiString(R.string.l10n_health_screen_steps_cdde4f20) else "Vital Signs",
        subtitle = if (key == "fitness_age" && seriesLoaded && detail?.points.isNullOrEmpty()) "What your Fitness Age still needs." else null,
        topBackground = screenBackdropSlot(showDayCycleBackground, skyBehindCards),
        // Sky-behind-cards needs the full-viewport container too — the band container's status-bar
        // offset left the lower cards on plain canvas (tester report).
        fullBleedBackground = screenBackdropFullBleed(showDayCycleBackground, skyBehindCards),
    ) {
        if (isSeriesBacked && !seriesLoaded) {
            DataPendingNote(
                title = uiString(if (isStepsDetail) R.string.steps_loading_title else R.string.l10n_health_screen_loading_33ce4174),
                body = if (isStepsDetail) uiString(R.string.steps_loading) else "Fetching this metric's history.",
            )
            return@ScreenScaffold
        }
        if (detail == null || detail.points.isEmpty()) {
            if (isStepsDetail) {
                DataPendingNote(title = uiString(R.string.steps_empty_title), body = uiString(R.string.steps_empty_body))
                return@ScreenScaffold
            }
            // Fitness Age with NO value yet (zero points): show the readiness checklist + the "N more
            // nights of wear" countdown — what it actually needs — instead of the generic "needs two
            // readings to chart" note, which describes the trend line and left the Today card's tap-through
            // a dead end. (A single reading is handled below, generically, for every metric.)
            if (key == "fitness_age" && (detail?.points?.isEmpty() != false)) {
                val (rhrDays, readiness) = rememberFitnessReadiness(days, profile)
                FitnessReadinessCard(
                    readiness = readiness,
                    lead = fitnessReadyLead(rhrDays, profile.age > 0, profile.sex.isNotBlank()),
                    refreshing = refreshing,
                    onRefresh = {
                        refreshing = true
                        vm.refreshFitnessAgeNow { wrote ->
                            refreshing = false
                            refreshTick++
                            Toast.makeText(
                                context,
                                if (wrote) "Fitness Age updated."
                                else "Not enough wear yet — keep your strap on overnight.",
                                Toast.LENGTH_SHORT,
                            ).show()
                        }
                    },
                )
                return@ScreenScaffold
            }
            // ANY metric with exactly ONE reading: the Today card already shows this value, so the generic
            // "Not enough history yet" note read as a contradiction on tap-through — only the TREND CHART
            // needs a second point. Show the value + when the chart fills in, never a no-data dead end.
            // Matches iOS, which renders the value hero at a single point. First hit on Fitness Age, then
            // Vitality — both weekly-ish computed scores that sit at one reading for a while.
            if (!isStepsDetail && detail != null && detail.points.size == 1) {
                val one = detail.points.last()   // size 1: the single reading (last == the latest)
                NoopCard {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Overline("Latest")
                        Text(
                            text = uiString(R.string.l10n_health_screen_detail_format_one_second_detail_unit_6fde90d3, detail.format(one.second), detail.unit).trim(),
                            style = NoopType.chartValueLarge,
                            color = Palette.textPrimary,
                        )
                        Text(
                            text = uiString(R.string.l10n_health_screen_as_of_one_first_2b409612, one.first),
                            style = NoopType.footnote,
                            color = Palette.textTertiary,
                        )
                        Text(
                            text = uiString(R.string.l10n_health_screen_one_reading_so_far_your_trend_eaad57f2),
                            style = NoopType.subhead,
                            color = Palette.textSecondary,
                        )
                    }
                }
                return@ScreenScaffold
            }
            // #1617: "Not enough history yet" is a countdown, and on a WHOOP 4.0 Blood Oxygen is a
            // countdown that never completes. See spo2EmptyState for why. Copy only; nothing about what
            // is stored or scored moves.
            val emptyState = spo2EmptyState(
                key = key,
                family = strapFamily,
                candidateDisplayOn = NoopPrefs.spo2CandidateDisplay(context),
            )
            DataPendingNote(
                title = uiString(emptyState.titleRes),
                body = uiString(emptyState.bodyRes),
            )
            return@ScreenScaffold
        }

        val unlocked = remember(detail, hourly) {
            unlockedRanges(detail.readings, minPoints = if (isStepsDetail) 1 else 2) +
                listOf(ChartRange.HOURS).filter { hourly.size >= 2 }
        }
        val effectiveRange = if (range in unlocked) range else unlocked.lastOrNull() ?: ChartRange.DAY
        val showsHours = effectiveRange == ChartRange.HOURS
        // The chart and the table both come from this one windowed list (task #8).
        val filteredReadings = remember(detail, effectiveRange, isStepsDetail) {
            if (isStepsDetail) filterStepReadings(detail.readings, effectiveRange)
            else filterVitalReadings(detail.readings, effectiveRange)
        }
        val stepsSeries = remember(detail, effectiveRange, isStepsDetail) {
            if (isStepsDetail) projectStepsDetail(detail.readings, effectiveRange) else null
        }
        // VO2max keeps its raw readings: averaging would mix two estimators whose numbers do not compare.
        val chartReadings = remember(filteredReadings, key, effectiveRange) {
            if (key == "vo2max_est") filteredReadings
            else effectiveRange.points(filteredReadings.map { it.day to it.value }).map { VitalReading(it.first, it.second, "") }
        }
        val filteredPoints = stepsSeries?.points ?: chartReadings.map { it.day to it.value }
        if (!showsHours && (filteredPoints.isEmpty() || (!isStepsDetail && filteredPoints.size < 2))) {
            DataPendingNote(
                title = uiString(R.string.l10n_health_screen_not_enough_history_in_this_range_2da72f80),
                body = if (isStepsDetail) uiString(R.string.steps_empty_range) else uiString(R.string.chart_range_not_enough),
            )
            return@ScreenScaffold
        }

        val values = if (showsHours) hourly.map { it.avgBpm } else filteredPoints.map { it.second }
        // #1600: remembered, unlike the plain projections above it. `shortDayLabel` parses a LocalDate and
        // runs a DateTimeFormatter PER POINT, so leaving it inline would re-parse every day in the window
        // on every recomposition — and the recompositions that matter are the ones a finger dragging
        // across this chart produces. Keyed on `filteredPoints`, whose structural equality holds it stable
        // across recompositions that do not change the window.
        val dayLabels = remember(filteredPoints, effectiveRange) { filteredPoints.map { effectiveRange.axisLabel(it.first) } }
        // The newest reading itself, not the average of the week or month it falls in.
        val latest = if (isStepsDetail) filteredPoints.last() else filteredReadings.last().let { it.day to it.value }
        val latestLabel = stepsSeries?.selectionLabels?.lastOrNull() ?: vitalReadingDateLabel(latest.first)
        val min = values.minOrNull()
        val max = values.maxOrNull()
        val avg = values.average()

        NoopCard {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(verticalAlignment = Alignment.Top) {
                    Column(modifier = Modifier.weight(1f)) {
                        Overline(uiString(R.string.steps_latest))
                        Text(
                            text = uiString(R.string.l10n_health_screen_detail_format_latest_second_detail_unit_9664278b, detail.format(latest.second), detail.unit).trim(),
                            style = NoopType.chartValueLarge,
                            color = Palette.textPrimary,
                        )
                        Text(
                            text = uiString(if (isStepsDetail) R.string.steps_as_of else R.string.l10n_health_screen_as_of_latest_first_726f20bb, latestLabel),
                            style = NoopType.footnote,
                            color = Palette.textTertiary,
                        )
                        detail.fallbackNote?.let { note ->
                            Text(
                                text = note,
                                style = NoopType.footnote,
                                color = Palette.textTertiary,
                                modifier = Modifier.padding(top = 6.dp),
                            )
                        }
                    }
                }
                SegmentedPillControl(
                    items = ChartRange.entries.filter { it != ChartRange.HOURS || hourly.isNotEmpty() },
                    selection = effectiveRange,
                    label = { uiString(it.labelRes) },
                    onSelect = { range = it },
                    adaptsToAvailableWidth = true,
                    enabled = { it in unlocked },
                )
                Text(
                    uiString(if (showsHours) R.string.chart_range_heart_rate_24h else effectiveRange.longRes),
                    style = NoopType.footnote,
                    color = Palette.textTertiary,
                )
                // BARS or a line is the user's chart-style setting, and nothing else. #2008's follow-up
                // decided it per METRIC here, forcing bars for the daily scores because a line asserts a
                // continuity a daily score never travelled. That reasoning holds and the slot layout below
                // is unchanged, but this screen had never read the setting, so a chosen LINE drew bars and
                // a chosen BAR drew lines for every other metric. Trends applies the same preference to
                // every metric, so a detail chart reached from a Today ring now agrees with the trend chart
                // for that metric instead of contradicting it. See `vitalChartIsBars`.
                //
                // Read on recompose exactly as Trends reads it: SharedPreferences is not reactive, and
                // reaching Settings means leaving this screen, so returning re-reads it. `chartStyle` is a
                // remember key so flipping the setting rebuilds or drops the slots rather than serving the
                // previous shape.
                //
                // One slot per DAY positions bars by date and turns a missing day into an empty slot.
                // Remembered like `dayLabels` beside it: densifying rebuilds a slot per day and formats a
                // label for each, and on the ALL range that is hundreds of both. The slot count follows the
                // RANGE rather than the metric, so a sparse series costs no more than a daily one.
                val chartStyle = UnitPrefs.trendChartStyle(LocalContext.current)
                // Folded over the FULL history, not the visible window: the reference is the reader's
                // normal, which does not change because they narrowed the range to a week. Null for every
                // metric but HRV and resting HR, and null until the baseline is trusted.
                val baseline = remember(detail.readings, key) { vitalBaseline(key, detail.readings) }
                val bars = remember(chartReadings, stepsSeries, key, chartStyle, effectiveRange) {
                    when {
                        stepsSeries != null -> stepsSeries.points
                        showsHours || !vitalChartIsBars(key, chartStyle) -> null
                        // Weekly and monthly averages are already one bar each; only days can have gaps.
                        effectiveRange == ChartRange.WEEK || effectiveRange == ChartRange.YEAR -> filteredPoints
                        else -> densifyByDay(chartReadings)
                    }
                }
                val barValues = remember(bars) { bars?.map { it.second } }
                val barLabels = remember(bars, stepsSeries) {
                    stepsSeries?.selectionLabels ?: bars?.map { effectiveRange.axisLabel(it.first) }
                }
                if (barValues != null && barLabels != null) {
                    val chart: @Composable () -> Unit = {
                        BarChart(
                            baselineValue = baseline,
                            values = barValues,
                            modifier = Modifier.height(if (isStepsDetail) 300.dp else Metrics.chartHeight),
                            color = detail.color,
                            selectionEnabled = true,
                            selectionLabels = barLabels,
                            axisStep = if (isStepsDetail) 5000.0 else null,
                            showValueLabels = isStepsDetail && (effectiveRange == ChartRange.DAY || effectiveRange == ChartRange.WEEK),
                            largeSelectionReadout = isStepsDetail,
                            formatValue = { value ->
                                stepsSeries?.let {
                                    if (it.granularity == com.noop.analytics.StepsDetailGranularity.DAILY) stepsBucketValueLabel(value, it.granularity)
                                    else uiString(R.string.steps_chart_mean, java.text.NumberFormat.getIntegerInstance().format(value))
                                }
                                    ?: "${detail.format(value)} ${detail.unit}".trim()
                            },
                        )
                    }
                    if (stepsSeries != null) {
                        Box(
                            modifier = Modifier.clearAndSetSemantics {
                                contentDescription = stepsSeries.accessibilitySummary
                            },
                        ) { chart() }
                    } else {
                        chart()
                    }
                } else {
                LineChart(
                    values = values,
                    modifier = Modifier.height(Metrics.chartHeight),
                    color = detail.color,
                    fill = true,
                    selectionEnabled = true, // the Vital Signs detail chart is meant to be tappable
                    // #1600: name the DAY on the scrub readout. `lineChartSelectionLabel` prints
                    // "label · value" when given one and the bare value otherwise, so a chart that opts
                    // into selection without labels answers "96" — a number with nothing to say which day
                    // it belongs to, against a Trends chart that reads "16 Jul · 92" beside it.
                    //
                    // Derived from `filteredPoints`, the same (day, value) list `values` comes from, so the
                    // two are equal in length by construction rather than by luck — `LineChart` drops
                    // mismatched labels SILENTLY, which is a failure that looks exactly like doing nothing.
                    selectionLabels = if (showsHours) null else dayLabels,
                    // Position by DATE, not by reading index: a four-day gap now occupies four days of
                    // width, which is what makes the break across it read as "nothing measured here"
                    // rather than as a chopped line. Days that do not parse fall back to index spacing.
                    timestamps = if (showsHours) hourly.map { it.bucket } else dayEpochSeconds(chartReadings),
                    // #1662: the metric's OWN formatter AND unit — byte-for-byte what the Min/Avg/Max
                    // row below renders. Without it the scrub read-out falls back to LineChart's
                    // default, which prints a decimal for any non-integer, so a rounded metric answered
                    // "72.4" on tap with "72 ms" written directly underneath.
                    formatValue = { "${detail.format(it)} ${detail.unit}".trim() },
                    // VO2max breaks on an estimator change; every other metric breaks on a missing day,
                    // so the line stops asserting a value for days that were never measured.
                    // Only VO2max breaks, on an estimator change. Breaking on a missing DAY was tried and
                    // removed: with points positioned by date a gap already shows as a longer run between
                    // two readings, and breaking as well fragmented the line into pieces with the odd
                    // orphan dot, which reads as a rendering fault rather than as missing data.
                    segmentIds = if (key == "vo2max_est") vo2MaxTrendSegmentIds(filteredReadings) else null,
                    // Anchor the metrics whose natural range IS their interesting range, so a calm one
                    // stops being drawn as violently as a wild one.
                    yDomain = vitalChartYDomain(key),
                    baselineValue = if (showsHours) null else baseline,
                    // A daily trend has few enough readings for a marker each, and they are what say where
                    // the measurements actually are once gaps stretch the line between them.
                    showsPoints = !showsHours,
                )
                }
                // #1662: the VO2max line is SPLIT on purpose wherever the estimator changes, so two
                // non-adjacent Nes runs are never joined across an incompatible Uth stretch. Nothing said
                // so, and a silent gap in a trend is indistinguishable from a rendering fault - it was
                // reported as "something weird with a broken line". Shown only when a break actually
                // exists, so it explains the chart in front of the reader rather than describing a
                // behaviour they cannot see.
                if (key == "vo2max_est" && vo2MaxTrendHasBreak(filteredReadings)) {
                    Text(
                        text = uiString(R.string.vo2max_method_change_caption),
                        style = NoopType.footnote,
                        color = Palette.textTertiary,
                    )
                }
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(Metrics.divider)
                        .background(Palette.hairline),
                )
                Row(modifier = Modifier.fillMaxWidth()) {
                    listOf(
                        uiString(R.string.steps_min) to min,
                        uiString(R.string.steps_avg) to avg,
                        uiString(R.string.steps_max) to max,
                    ).forEach { (label, metric) ->
                        Column(modifier = Modifier.weight(1f)) {
                            Overline(label, color = Palette.textTertiary)
                            Text(
                                text = metric?.let { "${detail.format(it)} ${detail.unit}".trim() } ?: "—",
                                style = NoopType.bodyNumber,
                                color = Palette.textPrimary,
                            )
                        }
                    }
                }
            }
        }

        VitalReadingsCalendar(detail, vm.activeStrapId)
    }
}

/** Every reading behind a vital's chart, whatever window the chart shows. The chosen day names its source
 *  (tinted by [provenanceLabelTint], so the same source reads the same colour as the Today rings). */
@Composable
private fun VitalReadingsCalendar(detail: VitalDetailModel, strapId: String) {
    val byDay = remember(detail) { detail.readings.associateBy { it.day } }
    val marks = byDay.mapValues { (_, r) ->
        DayMark(
            dayCellValue(r.value, detail.format),
            when (detail.key) {
                "recovery" -> Palette.recoveryColor(r.value)
                "rest" -> sleepVerdict(r.value).fill
                else -> detail.color
            },
        )
    }
    SectionHeader(uiString(R.string.steps_readings))
    MonthCalendar(marks) { day ->
        val row = vitalReadingRow(byDay.getValue(day), detail.unit, strapId, detail.format)
        NoopCard {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    row.time,
                    style = NoopType.subhead,
                    color = Palette.textSecondary,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    row.value,
                    style = NoopType.bodyNumber,
                    color = Palette.textPrimary,
                )
                val sourceLabel = when (val source = row.source) {
                    is DisplayText.Resource -> uiString(source.id, *source.args.toTypedArray())
                    is DisplayText.Dynamic -> source.value
                }
                Text(
                    sourceLabel,
                    style = NoopType.footnote,
                    color = provenanceLabelTint(row.source),
                    textAlign = TextAlign.End,
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

@Composable
private fun RecentDaySelectorBar(selectedOffset: Int, onSelect: (Int) -> Unit) {
    ThreeDaySelectorBar(selectedOffset = selectedOffset, onSelect = onSelect)
}

private fun buildVitalDetail(
    days: List<DailyMetric>,
    key: String,
    tempUnit: TemperatureUnit,
    effortScale: EffortScale = EffortScale.HUNDRED,
    spo2CandidateByDay: Map<String, Double> = emptyMap(),
    // #1846: travels like tempUnit — read from prefs by the caller, never defaulted quietly here, so the
    // setting cannot look wired while doing nothing.
    skinTempPreferred: SkinTempDisplay.Kind = SkinTempDisplay.Kind.ABSOLUTE,
): VitalDetailModel? {
    return when (key) {
    // The Today Key-Metrics Recovery tile's drill-in: the Recovery (Charge) trend timeline, matching the
    // Sleep night-detail pattern. Today's DRIVERS stay on the hero ring's breakdown sheet; this is history.
    "recovery" -> VitalDetailModel(
        key = key,
        title = uiString(R.string.l10n_health_screen_recovery_ea924f72),
        unit = "%",
        color = Palette.chargeColor,
        readings = days.mapNotNull { row -> row.recovery?.let { VitalReading(row.day, it, row.deviceId) } },
        format = { it.roundToInt().toString() },
    )
    // The Today Key-Metrics Effort tile's drill-in: the day-strain trend, rendered per the user's Effort
    // display scale like the tile itself. Readings store the RAW 0-100 composite; only format() scales.
    "strain" -> VitalDetailModel(
        key = key,
        title = uiString(R.string.l10n_health_screen_effort_8c974bc6),
        unit = if (effortScale == EffortScale.HUNDRED) "%" else "",
        color = Palette.effortColor,
        readings = days.mapNotNull { row -> row.strain?.let { VitalReading(row.day, it, row.deviceId) } },
        format = { UnitFormatter.effortDisplay(it, effortScale) },
    )
    "resp" -> VitalDetailModel(
        key = key,
        title = uiString(R.string.l10n_health_screen_respiratory_rate_3fbb532f),
        unit = "rpm",
        color = Palette.metricCyan,
        readings = days.mapNotNull { row -> row.respRateBpm?.let { VitalReading(row.day, it, row.deviceId) } },
        format = { String.format(Locale.US, "%.1f", it) },
    )
    "spo2" -> {
        // #103/queue-11a follow-up: fill in the spo2 candidate fallback for any day with no calibrated
        // spo2Pct — the SAME fallback the Key Metrics tile already shows (found 2026-08-24: an
        // Oura-only or WHOOP-4.0-only install with the toggle ON saw a real number on the tile but an
        // empty/stale screen here, since this branch never got #1568's candidate wiring). Calibrated
        // days always win; this only ADDS days the calibrated column is missing, never overwrites one.
        val calibrated = days.mapNotNull { row -> row.spo2Pct?.let { row.day to VitalReading(row.day, it, row.deviceId) } }.toMap()
        val candidateOnly = spo2CandidateByDay
            .filterKeys { it !in calibrated }
            .map { (day, value) -> day to VitalReading(day, value, SPO2_CANDIDATE_ATTRIBUTION_SOURCE) }
        VitalDetailModel(
            key = key,
            title = uiString(R.string.l10n_health_screen_blood_oxygen_a8ad9ff5),
            unit = "%",
            color = Palette.metricCyan,
            readings = (calibrated.values + candidateOnly.map { it.second }).sortedBy { it.day },
            format = { String.format(Locale.US, "%.0f", it) },
        )
    }
    "rhr" -> VitalDetailModel(
        key = key,
        title = uiString(R.string.l10n_health_screen_resting_heart_rate_9700f4d8),
        unit = "bpm",
        color = Palette.metricRose,
        readings = days.mapNotNull { row -> row.restingHr?.toDouble()?.let { VitalReading(row.day, it, row.deviceId) } },
        format = { it.roundToInt().toString() },
    )
    "hrv" -> VitalDetailModel(
        key = key,
        title = uiString(R.string.l10n_health_screen_heart_rate_variability_20f0069e),
        unit = "ms",
        color = Palette.metricPurple,
        readings = days.mapNotNull { row -> row.avgHrv?.let { VitalReading(row.day, it, row.deviceId) } },
        format = { it.roundToInt().toString() },
    )
    "skin" -> {
        val fahrenheit = tempUnit == TemperatureUnit.FAHRENHEIT
        // #1850: the preference applies across the WINDOW, not just the newest row. Keying the whole
        // screen off the newest night meant a wearer with twenty stored temperatures and one recent night
        // without saw twenty-three deltas — the setting says Temperature and the app HAS temperatures.
        // `leadReading`'s rule lifted to the window: the chosen kind wins whenever any night carries it,
        // the other is still the fallback, so a choice can never empty the screen.
        //
        // An absolute may live in EITHER column (#622: a WHOOP CSV import writes absolute °C into
        // skinTempDevC), so both count here and in the series below.
        val anyAbsolute = days.any { row ->
            row.skinTempC != null || row.skinTempDevC?.let { VitalBands.isAbsoluteSkinTemp(it) } == true
        }
        val anyDeviation = days.any { row ->
            row.skinTempDevC?.let { !VitalBands.isAbsoluteSkinTemp(it) } == true
        }
        if (!anyAbsolute && !anyDeviation) return null
        val leadsAbsolute = when (skinTempPreferred) {
            SkinTempDisplay.Kind.ABSOLUTE -> anyAbsolute
            SkinTempDisplay.Kind.DEVIATION -> !anyDeviation && anyAbsolute
        }
        val kind = if (leadsAbsolute) SkinTempDisplay.Kind.ABSOLUTE else SkinTempDisplay.Kind.DEVIATION
        val unit = SkinTempDisplay.unitSymbol(kind, fahrenheit)
        val skinReadings = if (leadsAbsolute) {
            // An absolute-led series takes EVERY absolute reading, whichever column holds it. A WHOOP CSV
            // import writes absolute °C straight into skinTempDevC (`skin_temp_celsius`, #622 bimodal), so
            // reading skinTempC alone hid a wearer's imported temperatures from a temperature chart — and
            // made the shortened-series note call them "a baseline difference only", which they are not.
            // Mixing is only unsound ACROSS scales; these are the same scale.
            days.mapNotNull { row ->
                (row.skinTempC ?: row.skinTempDevC?.takeIf { VitalBands.isAbsoluteSkinTemp(it) })
                    ?.let { VitalReading(row.day, it, row.deviceId) }
            }
        } else {
            // Genuine deviations only — an imported absolute sitting in this column belongs to the other
            // scale and is excluded, exactly as before.
            days.mapNotNull { row ->
                row.skinTempDevC
                    ?.takeIf { !VitalBands.isAbsoluteSkinTemp(it) }
                    ?.let { value -> VitalReading(row.day, value, row.deviceId) }
            }
        }
        val title = if (kind == SkinTempDisplay.Kind.ABSOLUTE) {
            uiString(R.string.l10n_health_screen_skin_temperature_f59127f6)
        } else {
            uiString(R.string.skin_temp_delta_title)
        }
        VitalDetailModel(
            key = key,
            title = title,
            unit = unit,
            color = Palette.metricAmber,
            readings = skinReadings,
            format = { c -> SkinTempDisplay.numberString(c, kind, fahrenheit, decimals = 1) },
            // #1847: Settings asked for a temperature and none of these nights has one, so the screen shows
            // the deviation instead. Say so — silently falling back is why the setting reads as broken.
            // Nights scored before skinTempC shipped kept only the deviation; a scoring pass refills them.
            fallbackNote = when {
                shouldExplainSkinTempFallback(
                    skinTempPreferred, leadsAbsolute, anyAbsolute,
                ) ->
                    uiString(R.string.l10n_health_screen_no_measured_temperature_for_these_nights_showing_the_differe_69d4efae)
                // Leading with the absolute drops deviation-only nights from the series — which can now
                // include the most recent one. Say why rather than letting history look like it vanished.
                shouldExplainShortenedSkinTempSeries(
                    leadsAbsolute = leadsAbsolute,
                    shownReadings = skinReadings.size,
                    rowsWithEitherNumber = days.count { it.skinTempC != null || it.skinTempDevC != null },
                ) -> uiString(R.string.l10n_health_screen_only_nights_with_a_measured_temperature_are_shown_the_others_b6f7c45b)
                else -> null
            },
        )
    }
    else -> null
    }
}

/** Build a metric-detail trend for a [SERIES_BACKED_VITAL_KEYS] key by reading its persisted series from
 *  the repo (async): Fitness Age + Vitality off the computed strap the IntelligenceEngine writes, Steps
 *  off the resolved step series (imported ∪ estimated), Active Energy off the Apple-Health import. Colours
 *  match each card's dashboard tint. Returns null for an unknown key. */
internal suspend fun buildSeriesVitalDetail(vm: AppViewModel, key: String): VitalDetailModel? = when (key) {
    // The Today Key-Metrics Rest tile's drill-in: the Rest composite (sleep_performance) trend, read via
    // the SAME imported-wins resolvedSeries merge the tile's score/sparkline use, so the detail can never
    // disagree with the tile (#248 lineage). Each reading names its winning source for the caption.
    "rest" -> VitalDetailModel(
        key = key,
        title = uiString(R.string.l10n_health_screen_rest_b79e5f48),
        unit = "%",
        color = Palette.restColor,
        readings = vm.repo.resolvedSeries("sleep_performance", "my-whoop", "0000-00-00", "9999-99-99",
            strapDeviceId = vm.activeStrapId)
            .points.map { VitalReading(it.day, it.value, it.source) },
        format = { it.roundToInt().toString() },
    )
    "fitness_age" -> VitalDetailModel(
        key = key,
        title = uiString(R.string.l10n_health_screen_fitness_age_12383b4a),
        unit = "yrs",
        color = Palette.chargeColor,
        readings = vm.repo.metricSeriesComputedUnion(vm.activeStrapId, "fitness_age", "0000-01-01", "9999-12-31")
            .map { VitalReading(it.day, it.value, it.deviceId) },
        format = { it.roundToInt().toString() },
    )
    "vitality" -> VitalDetailModel(
        key = key,
        title = uiString(R.string.l10n_health_screen_vitality_be320b06),
        unit = "",
        color = Palette.metricPurple,
        readings = vm.repo.metricSeriesComputedUnion(vm.activeStrapId, "vitality", "0000-01-01", "9999-12-31")
            .map { VitalReading(it.day, it.value, it.deviceId) },
        format = { it.roundToInt().toString() },
    )
    // #1391: the VO₂max card (opt-in, #1393) taps through here. Like its sibling computed metrics
    // (fitness_age / vitality above), the weekly estimate is persisted under the "-biolog" computed spine
    // (IntelligenceEngine writes "vo2max_est"), so its trend reads the COMPUTED union — not the raw
    // resolvedSeries the imported vitals use, which carries no vo2max_est. Without this case the tap-through
    // fell to the default and the trend chart was empty (the reported bug). Parity with iOS, which handles
    // `.vo2max` alongside `.fitnessAge` / `.vitality` and reads `exploreSeries("vo2max_est")`.
    "vo2max_est" -> {
        val points = vm.repo.metricSeriesComputedUnion(
            vm.activeStrapId, "vo2max_est", "0000-01-01", "9999-12-31",
        )
        VitalDetailModel(
            key = key,
            title = uiString(R.string.l10n_health_screen_vo2max_21214fb6),
            unit = "ml/kg",
            color = Palette.chargeColor,
            readings = points.map { point ->
                val estimator = Vo2MaxEstimator.fromProvenanceId(
                    vm.repo.scoreInputSource(point.deviceId, point.day, point.key),
                )
                VitalReading(point.day, point.value, vo2MaxAttributionSource(estimator))
            },
            // #1662: ONE decimal, matching the iOS catalog's `decimals: 1` for this key. Android rounded
            // to an integer, so a chart plotted at full precision sat under labels that could not move
            // with it: VO2max shifts well under 1 ml/kg between weekly points, so the line visibly sloped
            // while every read-out, the Min/Avg/Max row and the readings table all printed the same
            // number. #1664 made those text surfaces agree with each other; it could not make them agree
            // with the LINE, because the precision was too coarse to express what the line draws.
            format = { String.format(Locale.US, "%.1f", it) },
        )
    }
    "steps_est" -> {
        // #377: the Today Steps tile resolves a REAL step count FIRST — the WHOOP 5/MG on-device @57
        // counter (DailyMetric.steps) ?: imported Health Connect / Apple Health ?: the motion-model
        // estimate (TodayScreen: `day?.steps ?: importedStepsForDay ?: estimatedStepsForDay`). This
        // detail read the estimate ALONE, so a WHOOP 5.0 with a real count saw the estimate history —
        // clamped flat at StepsEstimateEngine.MAX_DAILY_STEPS = 60,000 when the motion fit over-shoots —
        // instead of its real steps. Resolve per day with the SAME precedence so the graph + Readings
        // match the card. iOS already routes this detail through the real "steps" metric (not the
        // estimate); this brings Android to parity. Real strap steps live in DailyMetric.steps; imported
        // steps in AppleDaily; the estimate in the "steps_est" series — three disjoint stores, so the
        // per-day `?:` chain never double-counts.
        val real = vm.repo.resolvedSeries("steps", "my-whoop", "0000-00-00", "9999-99-99",
            strapDeviceId = vm.activeStrapId)
            .points.asSequence()
            .filter { it.value.isFinite() && it.value >= 0.0 }
            .associateBy({ it.day }, { VitalReading(it.day, it.value, it.source) })
        val imported = LinkedHashMap<String, VitalReading>()
        for (r in vm.repo.appleDaily("apple-health", "0000-01-01", "9999-12-31") +
            vm.repo.appleDaily("health-connect", "0000-01-01", "9999-12-31")) {
            val s = r.steps
            if (s != null && s >= 0) imported.putIfAbsent(r.day, VitalReading(r.day, s.toDouble(), r.deviceId))
        }
        val est = vm.repo.resolvedSeries("steps_est", "my-whoop", "0000-00-00", "9999-99-99",
            strapDeviceId = vm.activeStrapId)
            .points.asSequence()
            .filter { it.value.isFinite() && it.value >= 0.0 }
            .associateBy({ it.day }, { VitalReading(it.day, it.value, it.source) })
        VitalDetailModel(
            key = key,
            title = uiString(R.string.l10n_health_screen_steps_cdde4f20),
            unit = uiString(R.string.steps_unit),
            color = Palette.metricCyan,
            readings = mergeStepsReadings(real, imported, est),
            format = { java.text.NumberFormat.getIntegerInstance().format(it.roundToInt()) },
        )
    }
    "active_kcal" -> {
        // #616: calories, like steps (#377), come from TWO disjoint stores — the on-device HR estimate
        // (DailyMetric.activeKcalEst, exposed by resolvedSeries("active_kcal")) and imported Apple/Health-
        // Connect active energy (AppleDaily.activeKcal, where Health Connect writes it — NOT an active_kcal
        // metricSeries row). Reading imports ALONE opened an empty / HealthConnect-only detail for a WHOOP
        // 5.0 user whose calories are on-device, and disagreed with the Key-Metrics tile. Resolve per day
        // IMPORTED-FIRST (the phone's activeKcal, else NOOP's on-device estimate) — matching the tile + card
        // so the chart + Readings agree, while keeping every imported day in the union.
        val real = vm.repo.resolvedSeries("active_kcal", "my-whoop", "0000-00-00", "9999-99-99",
            strapDeviceId = vm.activeStrapId)
            .points.associateBy({ it.day }, { VitalReading(it.day, it.value, it.source) })
        val imported = LinkedHashMap<String, VitalReading>()
        for (r in vm.repo.appleDaily("apple-health", "0000-01-01", "9999-12-31") +
            vm.repo.appleDaily("health-connect", "0000-01-01", "9999-12-31")) {
            val k = r.activeKcal
            if (k != null && k > 0) imported.putIfAbsent(r.day, VitalReading(r.day, k, r.deviceId))
        }
        VitalDetailModel(
            key = key,
            title = uiString(R.string.l10n_health_screen_active_energy_2d3288f9),
            unit = "kcal",
            color = Palette.metricAmber,
            readings = mergeReadings(imported, real),   // imported wins its day, else on-device estimate
            format = { it.roundToInt().toString() },
        )
    }
    else -> null
}

// MARK: - Empty state

@Composable
private fun HealthEmptyState() {
    DataPendingNote(
        title = uiString(R.string.l10n_health_screen_no_biometrics_yet_7c594a6c),
        body = "No biometrics yet. Import your WHOOP export (and Apple Health if you " +
            "have it) in Data Sources to fill this in.",
    )
}
