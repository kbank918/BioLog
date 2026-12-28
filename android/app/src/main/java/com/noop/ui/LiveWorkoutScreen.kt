package com.noop.ui

import com.noop.R
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.noop.analytics.HrZones
import com.noop.ble.StandardHrSource
import kotlinx.coroutines.delay

/**
 * Live workout mode (#238) — the in-exercise screen: a big live heart rate, the current HR zone,
 * elapsed time, and live effort building, all from the SAME live feed and scorers the rest of the
 * app uses (no invented numbers). Shown full-screen while a manual workout is active, entered from
 * the Start-workout control. End stops the workout and dismisses.
 *
 * Live HR is the smoothed [AppViewModel.bpm]; the zone is derived from the user's HR-max via the
 * shared [HrZones] model; elapsed time ticks from the workout's start; effort is the running
 * [AppViewModel.ActiveWorkout.liveStrain] (StrainScorer over the captured window). Keeps the realtime
 * HR stream on while visible, ref-counted in the ViewModel so it hands off cleanly with Live/Health.
 */
@Composable
fun LiveWorkoutScreen(vm: AppViewModel, onClose: () -> Unit) {
    val context = LocalContext.current
    val profile = remember { ProfileStore.from(context.applicationContext) }
    // Effort display scale (#268) — routes the live Effort read-out so it matches every other surface.
    val effortScale = UnitPrefs.effortScale(context)
    val unitSystem = UnitPrefs.distanceSystem(context)
    val bpm by vm.bpm.collectAsStateWithLifecycle()
    val activeWorkout by vm.activeWorkout.collectAsStateWithLifecycle()
    // Additive: instantaneous speed/cadence/power from a connected standard fitness sensor (RSC/CSC/CPS),
    // read ALONGSIDE HR by the SourceCoordinator's isolated StandardHrSource. Empty (all-null) when no such
    // sensor is feeding, so the readout below hides entirely — a plain HR-only workout looks unchanged. HR
    // / zone / effort above are untouched.
    val sensor by remember(context) {
        (context.applicationContext as com.noop.NoopApplication).sourceCoordinator.sensorMetrics
    }.collectAsStateWithLifecycle()

    // Keep the live HR stream on for the duration of the workout screen (ref-counted with Live/Health).
    DisposableEffect(Unit) {
        vm.requestRealtimeHr()
        onDispose { vm.releaseRealtimeHr() }
    }

    // Keep the screen awake while recording (#703). Opt-in, default off; the toggle lives in Settings.
    // Read the same pref key the iOS @AppStorage uses ("workoutKeepScreenOn") and flag the view's window
    // only while this screen is up, clearing it on the way out so normal screen-timeout resumes. Mirrors
    // iOS calling ScreenIdle.keepAwake(true) on appear and false on disappear.
    val view = LocalView.current
    DisposableEffect(Unit) {
        val on = NoopPrefs.of(context).getBoolean("workoutKeepScreenOn", false)
        if (on) view.keepScreenOn = true
        onDispose { view.keepScreenOn = false }
    }

    val w = activeWorkout
    // If the workout ended elsewhere (e.g. process restart cleared it), close out.
    LaunchedEffect(w == null) { if (w == null) onClose() }
    if (w == null) return

    val zoneSet = profile.hrZoneSet
    val zone = bpm?.let { zoneSet.zoneNumber(it.toDouble()) } ?: 0

    // Guards the destructive End action behind a confirm (#517) — a stray tap on the full-width
    // button used to end the workout instantly with no way back.
    var showEndConfirm by remember { mutableStateOf(false) }
    var showDeleteConfirm by remember { mutableStateOf(false) }

    var nowMs by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedEffect(w.startMs) {
        while (true) { nowMs = System.currentTimeMillis(); delay(1000) }
    }
    val elapsedS = ActiveWorkoutClock.activeElapsedSeconds(
        startMs = w.startMs, pausedAtMs = w.pausedAtMs,
        pausedDurationMs = w.pausedDurationMs, nowMs = nowMs,
    )

    Box(modifier = Modifier.fillMaxSize().background(Palette.surfaceBase)) {
        // #845: the in-exercise content is fixed-height (HR hero + effort gauge + zone rail + stat row +
        // End button). On a tall, content-dense screen it ran PAST the available height: the old layout was a
        // plain fillMaxSize Column with a weighted Spacer pushing End down, so when content overflowed the
        // Spacer collapsed to nothing and the bottom Avg/Peak/Effort stat row got squeezed against the edge
        // with its values clipped. Make the column scrollable so the whole stack stays fully readable when it
        // doesn't fit, and add navigationBarsPadding so the bottom row/button clear the Android 15 gesture
        // inset. When everything DOES fit there's nothing to scroll, so it looks unchanged.
        Column(Modifier.fillMaxSize().navigationBarsPadding()) {
        Column(
            modifier = Modifier
                .weight(1f)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 28.dp, vertical = 28.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text(
                    w.sport.name, style = NoopType.title1, color = Palette.textPrimary,
                    maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                StatePill(
                    if (w.pausedAtMs != null) uiString(R.string.workout_action_paused)
                    else uiString(R.string.workout_action_recording),
                    tone = if (w.pausedAtMs != null) StrandTone.Neutral else StrandTone.Accent,
                )
            }

            Text(
                // The same clock as the cards that open this screen: M:SS up to an hour, H:MM:SS past it.
                elapsedClock(elapsedS),
                style = NoopType.clock(56f), color = Palette.textPrimary,
                textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth(),
            )

            NoopCard(padding = Metrics.space18) {
                Column(verticalArrangement = Arrangement.spacedBy(Metrics.space16)) {
                    Row(verticalAlignment = Alignment.Bottom, modifier = Modifier.fillMaxWidth()) {
                        Text(
                            if (bpm != null) "Zone $zone · ${zoneName(zone)}" else "No heart rate yet",
                            style = NoopType.headline, color = Palette.textPrimary, modifier = Modifier.weight(1f),
                        )
                        Text(
                            bpm?.toString() ?: "–", style = NoopType.display(72f).copy(lineHeight = 72.sp),
                            color = if (bpm != null) Palette.textPrimary else Palette.textTertiary,
                        )
                        Text(
                            uiString(R.string.today_unit_bpm), style = NoopType.subhead, color = Palette.textSecondary,
                            modifier = Modifier.padding(start = Metrics.space4, bottom = Metrics.space12),
                        )
                    }
                    ZoneRail(zone = zone.takeIf { bpm != null }, zoneSet = zoneSet)
                }
            }

            Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap), modifier = Modifier.fillMaxWidth()) {
                StatTile(modifier = Modifier.weight(1f), label = uiString(R.string.l10n_live_workout_screen_avg_cdc93143), value = if (w.avgHr > 0) "${w.avgHr}" else "—")
                StatTile(modifier = Modifier.weight(1f), label = uiString(R.string.l10n_live_workout_screen_peak_c83dbbd3), value = if (w.peakHr > 0) "${w.peakHr}" else "—")
                StatTile(modifier = Modifier.weight(1f), label = uiString(R.string.l10n_live_workout_screen_effort_8c974bc6), value = UnitFormatter.effortDisplay(w.liveStrain, effortScale))
            }

            // Live GPS distance + average pace for distance sports (#1195). The values are already computed
            // and published on every accepted fix (mirrored from GpsSession into ActiveWorkout) — this only
            // surfaces them live, where before they appeared solely in the post-workout detail. Hidden until
            // the first accepted fix, so a denied-permission session shows no empty tiles. Reuses the already
            // localized "Distance"/"Pace" labels. Mirrors the iOS DistancePaceRowIfPresent leaf.
            if (w.gpsEnabled && w.track.isNotEmpty()) {
                Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap), modifier = Modifier.fillMaxWidth()) {
                    StatTile(modifier = Modifier.weight(1f), label = uiString(R.string.l10n_live_screen_distance_42320809),
                        value = UnitFormatter.distanceFromMeters(w.distanceM, unitSystem), accent = Palette.effortColor)
                    StatTile(modifier = Modifier.weight(1f), label = uiString(R.string.l10n_live_screen_pace_7a9a6226),
                        value = UnitFormatter.paceFromSecPerKm(w.paceSecPerKm, unitSystem), accent = Palette.effortColor)
                }
            }

            // Additive sensor readout — only renders when a connected standard fitness sensor is feeding.
            SensorRow(sensor)
        }
            // Outside the scroll, so End is always in view.
            Row(
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier.fillMaxWidth().padding(horizontal = 28.dp, vertical = 12.dp),
            ) {
                NoopButton(
                    if (w.pausedAtMs != null) uiString(R.string.workout_action_resume) else uiString(R.string.workout_action_pause),
                    kind = NoopButtonKind.Secondary, modifier = Modifier.weight(1f),
                ) { vm.toggleWorkoutPause() }
                NoopButton(uiString(R.string.workout_action_delete), kind = NoopButtonKind.Secondary, modifier = Modifier.weight(1f)) {
                    showDeleteConfirm = true
                }
                NoopButton(uiString(R.string.workout_action_end), modifier = Modifier.weight(1f)) { showEndConfirm = true }
            }
        }
    }

    // Confirm before ending (#517): a stray tap on "End workout" used to stop the session and
    // discard the in-progress recording with no way back.
    if (showEndConfirm) {
        AlertDialog(
            onDismissRequest = { showEndConfirm = false },
            containerColor = Palette.surfaceOverlay,
            title = {
                Text(
                    uiString(R.string.l10n_live_workout_screen_end_this_workout_4869c76a),
                    style = NoopType.title2, color = Palette.textPrimary,
                )
            },
            text = {
                Text(
                    uiString(R.string.l10n_live_workout_screen_this_stops_recording_and_saves_what_3e17a23e),
                    style = NoopType.subhead, color = Palette.textSecondary,
                )
            },
            confirmButton = {
                TextButton(onClick = { showEndConfirm = false; vm.endWorkout(); onClose() }) {
                    Text(
                        uiString(R.string.l10n_live_workout_screen_end_workout_3e8d6238),
                        style = NoopType.body, color = Palette.statusCritical,
                    )
                }
            },
            dismissButton = {
                TextButton(onClick = { showEndConfirm = false }) {
                    Text(
                        uiString(R.string.l10n_live_workout_screen_cancel_77dfd213),
                        style = NoopType.body, color = Palette.textSecondary,
                    )
                }
            },
        )
    }

    if (showDeleteConfirm) {
        AlertDialog(
            onDismissRequest = { showDeleteConfirm = false },
            containerColor = Palette.surfaceOverlay,
            title = { Text(uiString(R.string.workout_delete_title), style = NoopType.title2, color = Palette.textPrimary) },
            text = { Text(uiString(R.string.workout_delete_message), style = NoopType.subhead, color = Palette.textSecondary) },
            confirmButton = {
                TextButton(onClick = { showDeleteConfirm = false; vm.discardWorkout(); onClose() }) {
                    Text(uiString(R.string.workout_action_delete), style = NoopType.body, color = Palette.statusCritical)
                }
            },
            dismissButton = {
                TextButton(onClick = { showDeleteConfirm = false }) {
                    Text(uiString(R.string.l10n_live_workout_screen_cancel_77dfd213), style = NoopType.body, color = Palette.textSecondary)
                }
            },
        )
    }
}

/**
 * Additive readout for a connected standard fitness sensor (a footpod / bike speed-cadence sensor / power
 * meter) feeding RSC/CSC/CPS ALONGSIDE heart rate. Only the fields the sensor actually sent render — each
 * tile is dropped when its value is absent, and the whole row is hidden when nothing is present, so a plain
 * HR-only workout looks exactly as before. Speed follows the exercise-distance preference; cadence stays
 * per-minute and power in watts. Reuses the same metric tile as the HR stats grid; tinted with the Effort
 * world so it reads as part of the hero. Nothing here touches HR / zone / effort.
 */
@Composable
private fun SensorRow(sensor: StandardHrSource.SensorMetrics) {
    val unitSystem = UnitPrefs.distanceSystem(LocalContext.current)
    val speed = UnitFormatter.speedFromKilometersPerHour(sensor.speedKmh, unitSystem)
    val cadence = StandardHrSource.formatCadence(sensor.cadence)
    val power = StandardHrSource.formatPowerWatts(sensor.powerWatts)
    if (speed == null && cadence == null && power == null) return
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Overline("Sensor")
        Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap), modifier = Modifier.fillMaxWidth()) {
            if (speed != null) {
                StatTile(modifier = Modifier.weight(1f), label = uiString(R.string.l10n_live_workout_screen_speed_2d2cb022), value = speed, accent = Palette.effortColor)
            }
            if (cadence != null) {
                StatTile(modifier = Modifier.weight(1f), label = uiString(R.string.l10n_live_workout_screen_cadence_68af11f0), value = "$cadence/min", accent = Palette.effortColor)
            }
            if (power != null) {
                StatTile(modifier = Modifier.weight(1f), label = uiString(R.string.l10n_live_workout_screen_power_7548ab52), value = "$power W", accent = Palette.effortColor)
            }
        }
    }
}

@Composable
private fun ZoneRail(zone: Int?, zoneSet: com.noop.analytics.HrZoneSet) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
            (0..5).forEach { z ->
                val active = z == zone
                val color = Palette.hrZoneColor(z)
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .height(if (active) 44.dp else 34.dp)
                        .background(
                            if (active) color else color.copy(alpha = 0.18f),
                            RoundedCornerShape(8.dp),
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        uiString(R.string.l10n_live_workout_screen_z_z_d3991a28, z),
                        style = NoopType.captionNumber,
                        color = if (!active) Palette.textTertiary else if (color.luminance() > 0.3f) Color.Black else Color.White,
                    )
                }
            }
        }
        // The bpm band of the current zone, so the rail reads as concrete, not abstract.
        val band = zoneSet.zones.firstOrNull { it.number == zone }
        Text(
            if (band != null) "Zone $zone: ${band.lower.toInt()} - ${band.upper.toInt()} bpm"
            else "Zone 1 starts at ${zoneSet.zones.first().lower.toInt()} bpm",
            style = NoopType.footnote,
            color = Palette.textTertiary,
        )
    }
}

private fun zoneName(zone: Int): String = when (zone) {
    0 -> "Very light"
    1 -> "Recovery"
    2 -> "Fat burn"
    3 -> "Aerobic"
    4 -> "Threshold"
    5 -> "Maximum"
    else -> ""
}
