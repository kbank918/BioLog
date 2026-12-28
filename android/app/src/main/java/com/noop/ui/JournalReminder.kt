package com.noop.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.Icon
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.data.JournalEntry
import com.noop.data.MoodStore
import kotlin.math.roundToInt
import kotlinx.coroutines.launch

/** The check-in's four toggles, each saved as the answer to an existing journal question. */
private val CHECK_IN_TAGS = listOf(
    R.string.checkin_magnesium to "Did you take magnesium?",
    R.string.checkin_hydrated to "Did you stay hydrated?",
    R.string.checkin_fatigue to "Did you feel fatigued?",
    R.string.checkin_headache to "Did you have a headache?",
)

/** Five words over the 1–10 scale, two steps each. */
internal fun energyWordRes(value: Int): Int = listOf(
    R.string.checkin_energy_drained, R.string.checkin_energy_low, R.string.checkin_energy_okay,
    R.string.checkin_energy_good, R.string.checkin_energy_great,
)[(value.coerceIn(1, 10) + 1) / 2 - 1]

/**
 * Today's optional check-in: energy from 1 to 10, plus four journal answers. No score reads any of it. One
 * line until tapped, so it asks without taking over the page.
 * Off with [NoopPrefs.journalReminderEnabled], the same switch that gates the morning journal sheet.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun EnergyCheckInCard(viewModel: AppViewModel, onOpenJournal: () -> Unit) {
    val context = LocalContext.current
    if (!remember { NoopPrefs.journalReminderEnabled(context) }) return

    val scope = rememberCoroutineScope()
    val store = remember { MoodStore(viewModel.repo) }
    val day = rememberTodayKey()
    var energy by remember(day) { mutableStateOf<Int?>(null) }
    var open by rememberSaveable { mutableStateOf(false) }
    var yes by remember(day) { mutableStateOf<Set<String>>(emptySet()) }
    var imported by remember { mutableStateOf<Set<String>>(emptySet()) }
    LaunchedEffect(day) {
        imported = runCatching { viewModel.repo.journalQuestions("my-whoop") }.getOrDefault(emptyList()).toSet()
        energy = runCatching { store.energy(day) }.getOrNull()
        yes = runCatching { viewModel.repo.journal(JOURNAL_DEVICE_ID, day, day) }.getOrDefault(emptyList())
            .filter { it.answeredYes }.map { it.question }.toSet()
    }

    val title = uiString(R.string.checkin_title)
    val word = energy?.let { uiString(energyWordRes(it)) } ?: uiString(R.string.checkin_not_rated)
    NoopCard(padding = Metrics.space16) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(
                modifier = Modifier
                    .clickable { open = !open }
                    .semantics {
                        if (open) collapse { open = false; true } else expand { open = true; true }
                    },
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Filled.Bolt, contentDescription = null, tint = Palette.accent, modifier = Modifier.size(24.dp))
                Spacer(Modifier.width(Metrics.space12))
                Text(title, style = NoopType.headline, color = Palette.textPrimary, modifier = Modifier.weight(1f))
                Text(
                    energy?.let { "$it/10 · $word" } ?: word,
                    style = NoopType.bodyNumber,
                    color = if (energy == null) Palette.accent else Palette.textPrimary,
                )
                Icon(
                    if (open) Icons.Filled.KeyboardArrowUp else Icons.Filled.KeyboardArrowDown,
                    contentDescription = null, tint = Palette.textTertiary, modifier = Modifier.size(20.dp),
                )
            }
            if (!open) return@Column
            Slider(
                value = (energy ?: 5).toFloat(),
                onValueChange = { energy = it.roundToInt() },
                // A tap on the resting 5 changes no value, so it is the finish that counts as a rating.
                onValueChangeFinished = {
                    val rated = energy ?: 5
                    energy = rated
                    scope.launch { store.setEnergy(day, rated) }
                },
                valueRange = 1f..10f,
                steps = 8,
                colors = SliderDefaults.colors(
                    thumbColor = Palette.accent,
                    // A grey track until it is rated: the thumb rests on 5, but nothing is saved yet.
                    activeTrackColor = if (energy == null) Palette.surfaceInset else Palette.accent,
                    activeTickColor = if (energy == null) Palette.textTertiary else Palette.surfaceRaised,
                    inactiveTrackColor = Palette.surfaceInset, inactiveTickColor = Palette.textTertiary,
                ),
                modifier = Modifier
                    .fillMaxWidth()
                    .semantics { contentDescription = title; stateDescription = energy?.let { "$it/10, $word" } ?: word },
            )
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text("1", style = NoopType.captionNumber, color = Palette.textSecondary)
                Text("10", style = NoopType.captionNumber, color = Palette.textSecondary)
            }
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                CHECK_IN_TAGS.forEach { (label, starter) ->
                    val question = whoopWording(starter, imported)
                    val on = question in yes
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(14.dp))
                            .background(if (on) Palette.textPrimary else Palette.surfaceInset)
                            .toggleable(value = on, role = Role.Checkbox) { checked ->
                                yes = if (checked) yes + question else yes - question
                                scope.launch {
                                    viewModel.repo.upsertJournal(
                                        listOf(JournalEntry(JOURNAL_DEVICE_ID, day, question, checked)),
                                    )
                                }
                            }
                            .heightIn(min = 44.dp)
                            .padding(horizontal = 16.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(uiString(label), style = NoopType.subhead, color = if (on) Palette.surfaceRaised else Palette.textPrimary)
                    }
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    uiString(R.string.checkin_note), style = NoopType.caption, color = Palette.textSecondary,
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = onOpenJournal) {
                    Text(uiString(R.string.checkin_full_journal), style = NoopType.subhead, color = Palette.accent)
                }
            }
        }
    }
}
