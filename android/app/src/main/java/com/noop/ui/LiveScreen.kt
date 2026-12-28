package com.noop.ui

import com.noop.R
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Bluetooth
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Sync
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import kotlinx.coroutines.delay
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.heightIn
import com.noop.analytics.HrZones
import com.noop.analytics.SpotHrvReading
import com.noop.ble.LiveState
import com.noop.oura.OuraWearState
import com.noop.ble.WhoopModel
import androidx.lifecycle.compose.LifecycleStartEffect

/**
 * Live — the real-time strap view + hardware-test surface. A big smoothed HR number,
 * a connection pill, a battery/last-event status grid, and connect/disconnect/buzz
 * controls. Ports LiveView.swift to Compose. Toggles the strap's real-time HR stream
 * on/off as the screen enters/leaves composition.
 */

@Composable
fun LiveScreen(viewModel: AppViewModel, onManageDevices: () -> Unit = {}) {
    val live by viewModel.live.collectAsStateWithLifecycle()
    // #2075: the console must read out the ACTIVE device, not whichever LiveState field is populated.
    val activeIsWhoop by viewModel.activeIsWhoop.collectAsStateWithLifecycle()
    // #2305: a ring gets its own status line + reconnect in the slots the WHOOP picker / Connect row used
    // to fill regardless of the active device.
    val activeIsOura by viewModel.activeIsOura.collectAsStateWithLifecycle()
    val ringPhase by viewModel.ouraLinkPhase.collectAsStateWithLifecycle()
    val bpm by viewModel.bpm.collectAsStateWithLifecycle()
    val selectedModel by viewModel.selectedModel.collectAsStateWithLifecycle()
    val activeWorkout by viewModel.activeWorkout.collectAsStateWithLifecycle()
    val lastWorkout by viewModel.lastWorkout.collectAsStateWithLifecycle()

    // Exercise-distance preference (#1913). Stored workout data remains SI.
    val context = LocalContext.current
    val unitSystem = UnitPrefs.distanceSystem(context)
    // Effort display scale (#268) — routes the live + saved workout Effort read-outs. Display-only.
    val effortScale = UnitPrefs.effortScale(context)

    // The runtime Bluetooth permission gates scanning. If it isn't granted, the Connect button
    // REQUESTS it (rather than silently doing nothing), then connects once allowed. Shared with
    // Settings → Re-scan via rememberRequestScan so no entry point can forget the gate (issue #1).
    val requestConnect = rememberRequestScan { viewModel.connect() }

    // Keep the realtime HR stream on while this screen is visible (ref-counted in the ViewModel, so
    // navigating to Health Monitor — which also wants it — doesn't stop it). Refresh battery on bond.
    LiveHrWhileVisible(viewModel)
    LaunchedEffect(live.bonded) {
        if (live.bonded) viewModel.getBattery()
    }

    // Gated on the active device actually BEING a WHOOP (#2075). LiveState is one object every live
    // source writes into, so `connected && bonded` stays true for a bonded strap while an Oura ring is
    // the device on screen. That showed the WHOOP pill, the WHOOP charge and WHOOP-only controls under
    // the ring's name, and made the pill's own ring branch unreachable, because this one is tested first.
    val activeConnection = activeIsWhoop && live.connected && live.bonded

    // Live HR zone for the focal readout's colour world (presentation only — same shared HrZones model
    // the live-workout screen uses). 0 = below Zone 1 / no HR yet.
    val profile = remember { ProfileStore.from(context.applicationContext) }
    val zoneSet = profile.hrZoneSet
    val hr = displayHr(bpm, live).takeIf { live.connected }
    val liveZone = hr?.let { zoneSet.zoneNumber(it.toDouble()) } ?: 0

    // PERF (#707): the eager ScreenScaffold built (and accessibility-walked) every section up front; on a
    // live-ticking console that long column is what the Compose semantics copy hits each scroll frame.
    // Hoisting these two presentation-only sheet toggles out of the (now-lazy) content lambda — they were
    // shared across sibling sections — and rendering the sheets at body level (an overlay either way, so
    // appearance/behaviour-identical) lets the body migrate to LazyScreenScaffold below. Each former
    // top-level child becomes one `item { }` in the SAME order/spacing, so only on-screen sections compose
    // and semanticize. The live/bpm body reads are intentionally LEFT as-is (this screen's whole purpose is
    // the live readout); see the report note.
    var showSportPicker by remember { mutableStateOf(false) }
    var showHrvSnapshot by remember { mutableStateOf(false) }
    // Live workout mode (#238): the full-screen in-exercise overlay. Normally opened at workout START
    // (StartWorkoutSheet); this lets the Today "workout in progress" indicator re-open it for a session
    // already in flight by consuming the ViewModel's one-shot on appear (iOS parity:
    // LiveView.consumeActiveWorkoutRequest). Closing just hides it; the workout keeps recording.
    var showLiveWorkout by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        // consumeActiveWorkoutRequest() returns true exactly once per raise, and only while a workout is
        // active, so a stale flag can never open an empty overlay.
        if (viewModel.consumeActiveWorkoutRequest()) showLiveWorkout = true
    }

    // GPS workout sport picker — the shared sheet (also used on the Workouts screen, #115). Rendered at
    // body level so it floats over Live as an overlay regardless of list position (unchanged behaviour).
    if (showSportPicker) {
        StartWorkoutSheet(vm = viewModel, onDismiss = { showSportPicker = false })
    }

    // Manual HRV snapshot (#127) — a still, seated 60s R-R reading. A plain full-screen Dialog so it floats
    // over Live; gated on a bonded connection (the reading needs the live R-R stream).
    if (showHrvSnapshot) {
        Dialog(
            onDismissRequest = { showHrvSnapshot = false },
            properties = DialogProperties(usePlatformDefaultWidth = false),
        ) {
            // Tell the reading where its R-R is coming from so the caveat is honest: every WHOOP strap
            // (4.0, 5.0, MG) derives R-R from the optical pulse signal (noisier than an electrical chest
            // strap). Driven off the picked strap model.
            val hrvSource = when (selectedModel) {
                WhoopModel.WHOOP5_MG, WhoopModel.WHOOP4 -> SpotHrvReading.Source.OPTICAL_PPG
            }
            HrvSnapshotScreen(
                viewModel = viewModel,
                source = hrvSource,
                onClose = { showHrvSnapshot = false },
            )
        }
    }

    // The full-screen live-workout overlay (#238). A plain full-screen Dialog so it floats over Live, the
    // same idiom WorkoutStartSection uses; opened by the Today indicator's one-shot above (or a future
    // in-screen re-open). Guarded on an active workout so it never shows an empty overlay. Dismiss hides it;
    // End (inside) stops the workout.
    if (showLiveWorkout && activeWorkout != null) {
        Dialog(
            onDismissRequest = { showLiveWorkout = false },
            properties = DialogProperties(usePlatformDefaultWidth = false),
        ) {
            LiveWorkoutScreen(vm = viewModel, onClose = { showLiveWorkout = false })
        }
    }

    LazyScreenScaffold(
        title = uiString(R.string.nav_live),
    ) {

        item {
            LiveHrCard(
                hr, liveZone, profile.hrMax,
                // A ring reads its OWN phase (#2305, #2304): `live.connected` is whichever source last wrote it.
                status = when {
                    activeIsOura -> ringStatusCopy(ringPhase, streaming = ringStreaming(live))
                    hr != null -> null
                    live.connected -> uiString(R.string.l10n_live_screen_connected_waiting_for_live_heart_rate_01d216bb)
                    else -> uiString(R.string.live_hr_offline)
                },
            )
        }

        // Manual workout — start/stop a session yourself; records HR + strain until you end it.
        if (activeWorkout != null || activeConnection || lastWorkout != null) item {
        Column(modifier = Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(Metrics.space12)) {
        val w = activeWorkout
        if (w != null) {
            var confirmingEnd by remember(w.startMs) { mutableStateOf(false) }
            var nowMs by remember { mutableStateOf(System.currentTimeMillis()) }
            LaunchedEffect(w.startMs) {
                while (true) { nowMs = System.currentTimeMillis(); delay(1000) }
            }
            val elapsedS = ActiveWorkoutClock.activeElapsedSeconds(
                startMs = w.startMs, pausedAtMs = w.pausedAtMs,
                pausedDurationMs = w.pausedDurationMs, nowMs = nowMs,
            )
            NoopCard {
                Column(verticalArrangement = Arrangement.spacedBy(Metrics.space12)) {
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                        Text(w.sport.name, style = NoopType.headline, color = Palette.textPrimary)
                        // A frozen clock alone is ambiguous with a STALLED one, so say which it is. Reuses
                        // the string #1533 already localized rather than minting new copy for a tag.
                        if (w.pausedAtMs != null) {
                            Spacer(Modifier.width(Metrics.space8))
                            Text(uiString(R.string.workout_action_paused), style = NoopType.subhead, color = Palette.textSecondary)
                        }
                        Spacer(Modifier.weight(1f))
                        Text(
                            // Shared clock: M:SS up to an hour, H:MM:SS past it (so a long session reads
                            // "1:30:00", not "90:00"), the same format the Today indicator uses.
                            elapsedClock(elapsedS),
                            style = NoopType.clock(22f), color = Palette.textPrimary,
                        )
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap)) {
                        StatTile(modifier = Modifier.weight(1f), label = uiString(R.string.l10n_live_screen_avg_cdc93143), value = if (w.avgHr > 0) "${w.avgHr}" else "—")
                        StatTile(modifier = Modifier.weight(1f), label = uiString(R.string.l10n_live_screen_peak_c83dbbd3), value = if (w.peakHr > 0) "${w.peakHr}" else "—")
                        StatTile(modifier = Modifier.weight(1f), label = uiString(R.string.l10n_live_screen_effort_8c974bc6), value = UnitFormatter.effortDisplay(w.liveStrain, effortScale))
                    }
                    if (w.gpsEnabled) {
                        Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap)) {
                            StatTile(modifier = Modifier.weight(1f), label = uiString(R.string.l10n_live_screen_distance_42320809), value = liveDistance(w.distanceM, unitSystem))
                            StatTile(modifier = Modifier.weight(1f), label = uiString(R.string.l10n_live_screen_pace_7a9a6226), value = w.paceSecPerKm?.let { livePace(it, unitSystem) } ?: "—")
                        }
                    }
                    // The card used to offer End and nothing else, so the only IRREVERSIBLE control was the
                    // one reachable without opening the live overlay, while Pause — the reversible one —
                    // was not. One toggle: a paused session has exactly one sensible next action.
                    Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap), modifier = Modifier.fillMaxWidth()) {
                        NoopButton(
                            if (w.pausedAtMs != null) uiString(R.string.workout_action_resume)
                            else uiString(R.string.workout_action_pause),
                            kind = NoopButtonKind.Secondary, modifier = Modifier.weight(1f),
                        ) { viewModel.toggleWorkoutPause() }
                        NoopButton(
                            uiString(R.string.l10n_live_screen_end_workout_3e8d6238),
                            kind = NoopButtonKind.Destructive, modifier = Modifier.weight(1f),
                        ) { confirmingEnd = true }
                    }
                }
            }
            if (confirmingEnd) {
                EndWorkoutConfirmationDialog(
                    onConfirm = {
                        confirmingEnd = false
                        viewModel.endWorkout()
                    },
                    onDismiss = { confirmingEnd = false },
                )
            }
        } else {
            // The reading needs the live R-R stream (#127), so both wait for a connected strap.
            if (activeConnection) {
                NoopButton(uiString(R.string.l10n_live_screen_start_workout_d0f3f2cd), fullWidth = true) { showSportPicker = true }
                NoopButton(
                    uiString(R.string.l10n_live_screen_take_an_hrv_reading_20ecb2d2),
                    kind = NoopButtonKind.Secondary, fullWidth = true,
                ) { showHrvSnapshot = true }
            }
            lastWorkout?.let { row ->
                val mins = ((row.durationS ?: 0.0) / 60).toInt()
                val parts = listOfNotNull(
                    "$mins min",
                    row.distanceM?.let { liveDistance(it, unitSystem) },
                    row.avgHr?.let { "$it avg bpm" },
                    row.strain?.let { "strain ${UnitFormatter.effortDisplay(it, effortScale)}" },
                )
                Text(
                    uiString(R.string.live_workout_saved_summary, row.sport, parts.joinToString(" · ")),
                    style = NoopType.footnote, color = Palette.textSecondary,
                )
                row.routePolyline?.let { RouteCanvas(it, modifier = Modifier.padding(top = 8.dp)) }
            }
        }
        }
        }

        item {
            StrapCard(viewModel, live, activeConnection, onConnect = requestConnect, onManageDevices = onManageDevices)
        }

        // Foolproof connection walkthrough — detects each blocker (WHOOP app, Bluetooth,
        // permission) and offers a one-tap fix. Hidden once the strap is bonded.
        if (activeIsWhoop && !live.bonded) {
            item {
            ConnectionHelp(viewModel, modifier = Modifier.fillMaxWidth())
            }
        }
    }
}

// MARK: - Heart rate

@Composable
private fun LiveHrCard(hr: Int?, zone: Int, hrMax: Int, status: String?) {
    val tint = Palette.hrZoneColor(zone.coerceAtLeast(1))
    NoopCard(padding = Metrics.space18) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space16)) {
            if (hr == null) {
                Text(status.orEmpty(), style = NoopType.subhead, color = Palette.textSecondary)
            } else {
                ScoreHero(hr.toDouble(), hr / hrMax.toDouble(), tint, unit = uiString(R.string.today_unit_bpm)) {
                    Text(uiString(R.string.l10n_live_screen_zone_zone_b8e9c0f9, zone), style = NoopType.headline, color = Palette.textPrimary)
                    if (status != null) Text(status, style = NoopType.subhead, color = Palette.textSecondary)
                }
                LiveHrTrace(hr, tint)
            }
        }
    }
}

// MARK: - Strap

/** Everything about the connected device: what it is, whether it is connected, and the few things to do with it. */
@Composable
private fun StrapCard(
    viewModel: AppViewModel,
    live: LiveState,
    activeConnection: Boolean,
    onConnect: () -> Unit,
    onManageDevices: () -> Unit,
) {
    val name by viewModel.activeDeviceName.collectAsStateWithLifecycle()
    val activeIsWhoop by viewModel.activeIsWhoop.collectAsStateWithLifecycle()
    val activeIsOura by viewModel.activeIsOura.collectAsStateWithLifecycle()
    // #628: the ring's own wear state, so taking it off or charging it flips "Worn" (null for WHOOP).
    val ouraWear by viewModel.ouraWearState.collectAsStateWithLifecycle()
    val ouraBatteryPct by viewModel.ouraBatteryPct.collectAsStateWithLifecycle()
    val selectedModel by viewModel.selectedModel.collectAsStateWithLifecycle()
    val (state, tone) = when {
        live.encryptedBond && live.connected -> "Connected" to StrandTone.Positive
        live.bonded && live.connected -> "Live HR (not fully paired)" to StrandTone.Warning
        ringStreaming(live) -> "Streaming" to StrandTone.Positive   // #56: trusted non-WHOOP stream
        live.connected -> "Connecting…" to StrandTone.Warning
        live.scanning -> "Searching…" to StrandTone.Warning
        else -> "Disconnected" to StrandTone.Critical
    }
    NoopCard {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space14)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .clickable(onClickLabel = uiString(R.string.l10n_live_screen_manage_devices_e5c277ff), onClick = onManageDevices),
            ) {
                Text(
                    name ?: "WHOOP", style = NoopType.headline, color = Palette.textPrimary,
                    maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f),
                )
                StatePill(state, tone = tone)
                Icon(
                    Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null,
                    tint = Palette.textTertiary, modifier = Modifier.padding(start = Metrics.space4).size(22.dp),
                )
            }
            Row(modifier = Modifier.fillMaxWidth()) {
                HeaderStat(
                    "Battery",
                    // The ACTIVE device's charge, never the strap's under a ring's name (#2075).
                    LiveConsoleReadout.batteryPercent(activeIsWhoop, live.batteryPct, ouraBatteryPct)?.let { "$it%" } ?: "–",
                    Modifier.weight(1f), charging = live.charging == true,
                )
                HeaderStat("Worn", wornLabel(live, activeConnection, ouraWear), Modifier.weight(1f))
                HeaderStat("Last sync", live.lastSyncAt?.let { relativeAgo(it) } ?: "Never", Modifier.weight(1f))
            }

            // Why it is in this state and what to try. The guide is the wiped-bond case: forget and pair again.
            live.reconnectGuide?.let { guide ->
                VerdictNote(uiString(R.string.l10n_live_screen_can_t_connect_your_strap_s_cf78be83), Verdict.WATCH, NoopType.subhead)
                Text(guide, style = NoopType.footnote, color = Palette.textSecondary)
            }
            live.statusNote?.let { Text(it, style = NoopType.footnote, color = Palette.textSecondary) }
            if (live.backfilling) {
                // No percent: the strap never says how many records remain (#93).
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    CircularProgressIndicator(modifier = Modifier.size(13.dp), strokeWidth = 2.dp, color = Palette.accent)
                    Text(
                        if (live.syncChunksThisSession > 0)
                            "Syncing your strap history… ${live.syncChunksThisSession} chunks pulled"
                        else "Syncing your strap history…",
                        style = NoopType.footnote, color = Palette.textSecondary,
                    )
                }
            } else {
                live.lastSyncError?.let { Text(it, style = NoopType.footnote, color = Palette.statusWarning) }
            }

            // Connect, sync and buzz are the WHOOP path (#2305); a ring has only its own reconnect.
            if (activeIsWhoop && !activeConnection) {
                SegmentedPillControl(
                    items = WhoopModel.entries.toList(),
                    selection = selectedModel,
                    label = { it.displayName },
                    onSelect = { viewModel.setSelectedModel(it) },
                )
                NoopButton(
                    when {
                        live.scanning -> "Searching…"
                        live.connected -> "Re-scan"
                        else -> "Connect"
                    },
                    fullWidth = true, enabled = !live.scanning, onClick = onConnect,
                )
            } else if (activeIsWhoop) {
                Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap), modifier = Modifier.fillMaxWidth()) {
                    // historyReady is the sync's own precondition: without it the tap would be declined in silence.
                    if (live.historyReady) {
                        NoopButton(
                            "Sync now", kind = NoopButtonKind.Secondary, enabled = !live.backfilling, modifier = Modifier.weight(1f),
                        ) { viewModel.syncNow() }
                    }
                    NoopButton(
                        uiString(R.string.l10n_live_screen_buzz_edbd47b2), kind = NoopButtonKind.Secondary, modifier = Modifier.weight(1f),
                    ) { viewModel.buzzStrapOnce() }
                }
            } else if (activeIsOura) {
                Text(
                    uiString(R.string.l10n_live_screen_reconnect_drops_the_current_link_if_afc27801),
                    style = NoopType.footnote, color = Palette.textSecondary,
                )
                // In every phase: a ring parked in AUTHENTICATING (#2303) is the case this exists for.
                NoopButton(uiString(R.string.l10n_live_screen_reconnect_ring_3111ab8f), fullWidth = true) { viewModel.reconnectOuraRing() }
            }
        }
    }
}

@Composable
private fun HeaderStat(title: String, value: String, modifier: Modifier = Modifier, charging: Boolean = false) {
    Column(modifier) {
        Text(title, style = NoopType.footnote, color = Palette.textTertiary)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(
                value, style = NoopType.headline, color = Palette.textPrimary,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            if (charging) {
                Icon(
                    Icons.Filled.Bolt,
                    contentDescription = uiString(R.string.l10n_live_screen_charging_5f99fe21),
                    tint = Palette.statusPositive,
                    modifier = Modifier.size(14.dp),
                )
            }
        }
    }
}

// MARK: - Ring status (#2305)

/**
 * One line per ring link phase. Twin of Swift `LiveRingCopy`.
 */
private fun ringStatusCopy(phase: com.noop.ble.OuraLiveSource.LinkPhase, streaming: Boolean): String = when (phase) {
    com.noop.ble.OuraLiveSource.LinkPhase.DISCONNECTED -> uiString(R.string.l10n_live_screen_ring_not_connected_c2418ea8)
    com.noop.ble.OuraLiveSource.LinkPhase.CONNECTING -> uiString(R.string.l10n_live_screen_connecting_to_the_ring_af2900ea)
    com.noop.ble.OuraLiveSource.LinkPhase.AUTHENTICATING -> uiString(R.string.l10n_live_screen_connected_authenticating_fa9da040)
    com.noop.ble.OuraLiveSource.LinkPhase.AUTHENTICATED ->
        if (streaming) uiString(R.string.l10n_live_screen_live_heart_rate_is_flowing_from_f7f6c4fe)
        else uiString(R.string.l10n_live_screen_connected_waiting_for_live_heart_rate_01d216bb)
}

/** #56: a non-WHOOP live source (the Oura ring, and on Android any external HR source that drives
 *  [LiveState.streamingLiveHR]) that is connected and actively streaming live HR. It streams without a
 *  WHOOP encrypted bond, so `bonded`/`activeConnection` never trip — which left the console reading
 *  "stream not yet trusted" for a perfectly good stream. The status copy treats this as a trusted stream;
 *  the bond-only feature gates (buzz, alarm, HRV snapshot) keep keying off `activeConnection`. Twin of the
 *  iOS LiveView.ringStreaming. */
private fun ringStreaming(live: LiveState): Boolean = live.connected && live.streamingLiveHR

/** The "Worn" stat text. An Oura ring reports a precise live wear/charge state (live-HR presence + charger
 *  STATE + a removal watchdog), so prefer it — it flips to not-worn the moment the ring is off the finger
 *  or on the charger, unlike the WHOOP wrist boolean which lingers. WHOOP has no such signal ([ouraWear]
 *  stays null) so it keeps the wrist-event read. "—" off a live link; because an Oura ring streams WITHOUT
 *  bonding, a live stream counts as a link too (not just [activeConnection]). Mirrors iOS LiveView.wornNow
 *  (#628 / #218). */
private fun wornLabel(live: LiveState, activeConnection: Boolean, ouraWear: OuraWearState?): String {
    val liveLink = activeConnection || ringStreaming(live)
    return when {
        !liveLink -> "—"
        ouraWear != null -> if (ouraWear == OuraWearState.WORN) "Yes" else "No"
        else -> if (live.worn) "Yes" else "No"
    }
}

/**
 * Coarse relative-time label for the "History synced N ago" sync-status line. Pure + unit-tested
 * (RelativeAgoTest); [nowSec] is injectable for determinism. Buckets to just-now / min / h / d. (PR #85)
 */
internal fun relativeAgo(epochSec: Long, nowSec: Long = System.currentTimeMillis() / 1000L): String {
    val d = (nowSec - epochSec).coerceAtLeast(0)
    return when {
        d < 60L -> "just now"
        d < 3600L -> "${d / 60L} min ago"
        d < 86_400L -> "${d / 3600L} h ago"
        else -> "${d / 86_400L} d ago"
    }
}

/** Live workout distance from metres, 2-decimal precision, re-labelled to the active system (km / mi). */
private fun liveDistance(distanceM: Double, system: UnitSystem): String = when (system) {
    UnitSystem.METRIC -> java.lang.String.format(java.util.Locale.US, "%.2f km", distanceM / 1000.0)
    UnitSystem.IMPERIAL ->
        java.lang.String.format(java.util.Locale.US, "%.2f mi", UnitFormatter.kmToMiles(distanceM / 1000.0))
}

/** Live pace from seconds-per-km, re-labelled to minutes per km / per mile. A per-mile pace is per-km
 *  divided by miles-per-km (a mile is longer, so the time per unit is larger). */
private fun livePace(secPerKm: Double, system: UnitSystem): String {
    val sec = if (system == UnitSystem.IMPERIAL) secPerKm / UnitFormatter.MILES_PER_KILOMETER else secPerKm
    val unit = if (system == UnitSystem.IMPERIAL) "/mi" else "/km"
    return java.lang.String.format(java.util.Locale.US, "%d:%02d %s", (sec / 60).toInt(), (sec % 60).toInt(), unit)
}

/**
 * Holds the strap's live stream while this page is on screen, and lets it go when the phone is locked or another
 * app is in front: a page left open would otherwise drain the strap all night.
 */
@Composable
internal fun LiveHrWhileVisible(viewModel: AppViewModel, enabled: Boolean = true) {
    LifecycleStartEffect(viewModel, enabled) {
        if (enabled) viewModel.requestRealtimeHr()
        onStopOrDispose { if (enabled) viewModel.releaseRealtimeHr() }
    }
}
