package com.noop.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bedtime
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.noop.R
import com.noop.analytics.SleepMarkType
import com.noop.data.DailyMetric
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import kotlinx.coroutines.delay

/** The taps behind Today's sleep card, in unix seconds (0 = none). [bedAt] is "Going to sleep", [askedAt] the
 *  latest "End sleep", [handledDay] the last day whose card was closed. */
internal data class SleepTaps(val bedAt: Long = 0L, val askedAt: Long = 0L, val handledDay: String = "")

internal enum class SleepProcessStep { ASLEEP, READY, READING, SCORING, STRAP_NEEDED, NOT_FOUND, DONE }

internal data class SleepProcess(val step: SleepProcessStep, val bedAt: Long, val sleep: DayActivity.Sleep?)

/**
 * Where ending a sleep stands, or null when Today has nothing to show. [sleepEnd] is when today's latest sleep
 * ended, [linked] whether the strap can be read now, [reading]/[scoring] the two steps that follow a tap.
 */
internal fun sleepProcessStep(
    taps: SleepTaps, now: Long, hour: Int, today: String, sleepEnd: Long?,
    linked: Boolean, reading: Boolean, scoring: Boolean, lastReadAt: Long?,
): SleepProcessStep? {
    if (now - taps.askedAt < 6 * 3600L) return when {
        reading -> SleepProcessStep.READING
        scoring -> SleepProcessStep.SCORING
        (lastReadAt ?: 0L) >= taps.askedAt ->
            if (sleepEnd != null && sleepEnd > taps.bedAt) SleepProcessStep.DONE else SleepProcessStep.NOT_FOUND
        // The strap takes a moment to answer; only then is silence a problem.
        linked && now - taps.askedAt < 30L -> SleepProcessStep.READING
        else -> SleepProcessStep.STRAP_NEEDED
    }
    if (taps.bedAt > taps.askedAt && now - taps.bedAt < 16 * 3600L) return SleepProcessStep.ASLEEP
    // Never tapped: offer it in the morning, until a night that ended a while ago is on the page.
    if ((lastReadAt == null && !linked) || taps.handledDay == today || hour !in 4..13) return null
    return SleepProcessStep.READY.takeIf { sleepEnd == null || now - sleepEnd < 90 * 60L }
}

/** Today's sleep card, or null for none. Reads the ~1 Hz strap state without recomposing the caller. */
@Composable
internal fun rememberSleepProcess(vm: AppViewModel, days: List<DailyMetric>): SleepProcess? {
    val taps by vm.sleepTaps.collectAsStateWithLifecycle()
    val live by vm.live.collectAsStateWithLifecycle()
    val latestSleepEnd by vm.latestSleepEnd.collectAsStateWithLifecycle()
    val scoring by remember { derivedStateOf { live.analyzingHistory } }
    var now by remember { mutableLongStateOf(System.currentTimeMillis() / 1000L) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(10_000)
            now = System.currentTimeMillis() / 1000L
        }
    }
    // The sleep read for the current data; until it is in, the night still counts as being worked out.
    val dataKey = remember(days, latestSleepEnd, scoring) { Any() }
    var loaded by remember { mutableStateOf<Pair<Any, DayActivity.Sleep?>?>(null) }
    LaunchedEffect(dataKey) {
        val day = LocalDate.now()
        val zone = ZoneId.systemDefault()
        val start = day.atStartOfDay(zone).toEpochSecond()
        val next = day.plusDays(1).atStartOfDay(zone).toEpochSecond()
        val sleeps = dayActivities(
            workouts = emptyList(),
            sleeps = vm.repo.allSleepSessionsUnion(vm.activeStrapId, start - 18 * 3600L, next),
            dayStart = start,
            nextDayStart = next,
            habitualMidsleepSec = vm.repo.habitualMidsleepSec(vm.activeStrapId),
            nightAsleepMin = days.lastOrNull { it.day == day.toString() }?.totalSleepMin,
        )
        loaded = dataKey to sleeps.filterIsInstance<DayActivity.Sleep>().maxByOrNull { it.endTs }
    }
    val step by remember(dataKey) {
        derivedStateOf {
            sleepProcessStep(
                taps = taps, now = now, hour = LocalTime.now().hour, today = LocalDate.now().toString(),
                sleepEnd = loaded?.second?.endTs,
                linked = live.connected && live.bonded,
                // Between two passes over a long backlog the strap is briefly idle with more still to come.
                reading = live.backfilling || (live.historyPendingSync && now - (live.lastSyncAt ?: 0L) < 60L),
                scoring = live.analyzingHistory || loaded?.first !== dataKey,
                lastReadAt = listOfNotNull(live.lastSyncAt, live.historyReadEndedAt).maxOrNull(),
            )
        }
    }
    return step?.let { SleepProcess(it, taps.bedAt, loaded?.second) }
}

/** End the night and see it: the sleep counterpart of the workout-in-progress card. */
@Composable
internal fun SleepProcessCard(vm: AppViewModel, process: SleepProcess, onOpenSleep: () -> Unit) {
    val sleep = process.sleep
    val is24h = ClockPrefs.uses24Hour(LocalContext.current)
    val (title, body) = when (process.step) {
        SleepProcessStep.ASLEEP -> uiString(R.string.sleep_process_asleep_title) to
            uiString(R.string.sleep_process_since, clockTimeLabel(process.bedAt, is24h))
        SleepProcessStep.READY -> uiString(R.string.today_greeting_morning) to uiString(R.string.sleep_process_ready_body)
        SleepProcessStep.READING -> uiString(R.string.sleep_process_reading_title) to uiString(R.string.sleep_process_reading_body)
        SleepProcessStep.SCORING -> uiString(R.string.sleep_status_calculating_title) to uiString(R.string.sleep_status_calculating_body)
        SleepProcessStep.STRAP_NEEDED -> uiString(R.string.sleep_process_strap_title) to uiString(R.string.sleep_process_strap_body)
        SleepProcessStep.NOT_FOUND -> uiString(R.string.sleep_status_not_detected_title) to uiString(R.string.sleep_process_none_body)
        SleepProcessStep.DONE -> uiString(
            R.string.sleep_process_done_title,
            sleep?.let { hoursMinutes(it.asleepMin ?: ((it.endTs - it.startTs) / 60.0)) }.orEmpty(),
        ) to sleep?.let { "${clockTimeLabel(it.startTs, is24h)} - ${clockTimeLabel(it.endTs, is24h)}" }.orEmpty()
    }
    NoopCard(padding = Metrics.space16) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space12)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(Metrics.space12),
            ) {
                Icon(Icons.Filled.Bedtime, contentDescription = null, tint = Palette.accent, modifier = Modifier.size(24.dp))
                Column(Modifier.weight(1f)) {
                    Text(title, style = NoopType.headline, color = Palette.textPrimary)
                    Text(body, style = NoopType.subhead, color = Palette.textSecondary)
                }
            }
            when (process.step) {
                SleepProcessStep.ASLEEP, SleepProcessStep.READY -> NoopButton(
                    text = uiString(R.string.sleep_process_end), kind = NoopButtonKind.Primary, fullWidth = true,
                    onClick = { vm.markSleep(SleepMarkType.WAKE) },
                )
                SleepProcessStep.READING, SleepProcessStep.SCORING ->
                    LinearProgressIndicator(Modifier.fillMaxWidth(), color = Palette.accent, trackColor = Palette.surfaceInset)
                SleepProcessStep.STRAP_NEEDED, SleepProcessStep.NOT_FOUND -> Row(
                    horizontalArrangement = Arrangement.spacedBy(Metrics.space8),
                ) {
                    NoopButton(
                        text = uiString(R.string.l10n_today_screen_dismiss_70afe9ef), kind = NoopButtonKind.Secondary,
                        onClick = vm::closeSleepProcess, modifier = Modifier.weight(1f),
                    )
                    NoopButton(
                        text = uiString(R.string.l10n_add_device_wizard_try_again_042c862e), kind = NoopButtonKind.Primary,
                        onClick = vm::processSleep, modifier = Modifier.weight(1f),
                    )
                }
                SleepProcessStep.DONE -> NoopButton(
                    text = uiString(R.string.today_action_show_sleep), kind = NoopButtonKind.Primary, fullWidth = true,
                    onClick = { vm.closeSleepProcess(); onOpenSleep() },
                )
            }
        }
    }
}
