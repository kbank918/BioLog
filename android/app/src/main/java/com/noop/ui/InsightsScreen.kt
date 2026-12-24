package com.noop.ui

import com.noop.R
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.material3.TextButton
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.noop.data.DailyMetric
import com.noop.data.JournalEntry
import com.noop.data.WorkoutRow
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt
import com.noop.analytics.BehaviorEffect
import com.noop.analytics.EffectRanker

// MARK: - Insights
//
// The "interrogate what affects what" screen, ported from the macOS InsightsView.
// Two halves:
//
//  1. BEHAVIOUR EFFECTS, split logged journal answers (the days each behaviour was
//     logged "yes" vs the days it was logged "no" — a day it was not logged at all
//     is in neither group) and compare a chosen outcome metric (Charge / HRV /
//     Rest / RHR) between the two groups. Ranked by effect size (Cohen's d), with
//     significant effects first. Each card carries a plain-English sentence, the
//     with/without means, group counts, a significance pill, and the magnitude word.
//     Tint is sign-aware: a behaviour that moves the outcome the "good" way (respecting
//     higherIsBetter) reads positive/green, the "bad" way reads critical/red.
//
//  2. METRIC RELATIONSHIPS, a curated set of Pearson correlations between daily series
//     (HRV ↔ charge, rest ↔ charge, RHR ↔ charge, charge → next-day charge),
//     each rendered as a one-line insight with r and a plain-English reading.
//
// Data note vs macOS: the Swift app computes these via the StrandAnalytics package
// (BehaviorInsights / CorrelationEngine) over a metricSeries store. On Android the
// analytics package isn't ported, and the guaranteed outcome source is the cached
// DailyMetric rows (vm.recentDays). So the outcome series here are read straight off
// those rows (recovery / avgHrv / sleep-efficiency / restingHr) and the simple, honest
// math (group means + Cohen's d, Pearson r) is computed inline below. No fabricated
// values: a behaviour or relationship only appears when there is real overlapping data.

// MARK: - Outcome (segmented selection)

/** One interrogable outcome metric: how to read it off a DailyMetric, its label,
 *  units, and whether higher is the "good" direction (drives sign-aware tint). */
private enum class Outcome(
    val label: String,
    val outcomeName: String,
    val higherIsBetter: Boolean,
    /** The Bevel colour world the outcome belongs to, drives the card wash so the
     *  Behaviour Effects section sits in one world (Charge→green, HRV/Rest→indigo,
     *  RHR→Stress teal), mirroring the Swift Outcome.domain. */
    val domain: DomainTheme,
    /** The day's value. The second argument is [insightsRestByDay]: the Rest score is not a column. */
    val pick: (DailyMetric, Map<String, Double>) -> Double?,
    val format: (Double) -> String,
) {
    Recovery(
        label = uiString(R.string.l10n_insights_screen_charge_d4e1aee4), outcomeName = "Recovery", higherIsBetter = true, domain = DomainTheme.Charge,
        pick = { d, _ -> d.recovery }, format = { "${it.roundToInt()}%" },
    ),
    Hrv(
        label = "HRV", outcomeName = "HRV", higherIsBetter = true, domain = DomainTheme.Rest,
        pick = { d, _ -> d.avgHrv }, format = { "${it.roundToInt()} ms" },
    ),
    Sleep(
        label = uiString(R.string.l10n_insights_screen_rest_b79e5f48), outcomeName = "Sleep", higherIsBetter = true, domain = DomainTheme.Rest,
        pick = { d, restByDay -> restByDay[d.day] }, format = { "${it.roundToInt()}%" },
    ),
    Rhr(
        label = uiString(R.string.l10n_insights_screen_rhr_04edf9b3), outcomeName = "Resting HR", higherIsBetter = false, domain = DomainTheme.Stress,
        pick = { d, _ -> d.restingHr?.toDouble() }, format = { "${it.roundToInt()} bpm" },
    ),
}

// MARK: - Computed shapes (plain data; behaviour effects come from the analytics package)

/** The fully-computed insight inputs for the current data, recomputed off recentDays. */
private data class InsightModel(
    /** behaviour question → set of days it was answered "yes". */
    val behaviours: Map<String, Set<String>>,
    /** Per behaviour, the days it was logged NO — the only legitimate control group. A day with no
     *  journal row for the question is in neither map and takes part in no comparison. */
    val controls: Map<String, Set<String>>,
    /** day → value, per outcome. */
    val outcomeByDay: Map<Outcome, Map<String, Double>>,
)

// MARK: - Screen

/**
 * Insights, behaviour effects + metric relationships over cached history.
 *
 * Loads the journal (all days) and the per-day outcome series from `vm.recentDays`,
 * then presents the ranked behaviour effects for the selected outcome and the curated
 * Pearson relationships. Empty/sparse states explain what's missing rather than faking
 * numbers, matching the macOS data-display contract.
 */
@Composable
fun InsightsScreen(vm: AppViewModel) {
    val days by vm.recentDays.collectAsStateWithLifecycle()

    // Journal answers (all history): imported "my-whoop" rows UNIONED with native "noop-journal"
    // rows (native wins per (day, question)). Keyed on journalSeq so the logging card's saves and
    // clears refresh the effects immediately; re-loaded too when the cached days change underneath.
    var behaviours by remember { mutableStateOf<Map<String, Set<String>>>(emptyMap()) }
    var controls by remember { mutableStateOf<Map<String, Set<String>>>(emptyMap()) }
    // #322: numeric journal item (question) -> [day: value]. A numeric journal series is a daily series
    // the effect ranker consumes exactly like a metric series (EffectRanker.effect already takes a
    // Map<String, Double> outcome), so "caffeine mg" / "alcohol units" can rank as a numeric outcome.
    var journalLoaded by remember { mutableStateOf(false) }
    var journalSeq by remember { mutableStateOf(0) }
    var dayOffset by remember { mutableStateOf(0L) }
    // #656: honour a day the Today journal widget deep-linked to (tapping a bar opens the journal at THAT
    // day). Consumed once on arrival, then cleared so it doesn't re-apply on the next recomposition.
    val pendingJournalDay by vm.pendingJournalDayOffset.collectAsStateWithLifecycle()
    androidx.compose.runtime.LaunchedEffect(pendingJournalDay) {
        pendingJournalDay?.let { dayOffset = it; vm.requestJournalDay(null) }
    }
    var importedQuestions by remember { mutableStateOf<List<String>>(emptyList()) }
    var dayAnswers by remember { mutableStateOf<Map<String, Boolean>>(emptyMap()) }
    // #322: the selected day's native numeric values (question -> value), drives the numeric fields.
    var dayNumeric by remember { mutableStateOf<Map<String, Double>>(emptyMap()) }
    var fromYesterday by remember { mutableStateOf<List<JournalEntry>>(emptyList()) }
    val ctx = androidx.compose.ui.platform.LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    // #322: the v2 catalog (rename + numeric type + group + order), folding the legacy custom/hidden
    // arrays on first run. Held in state so edits (rename/regroup/convert/add/remove) recompose.
    var catalogItems by remember { mutableStateOf(loadJournalCatalogItems(ctx)) }

    // The day chips are relative to the current date, so a new day must load its own, empty, answers.
    val currentDayKey = rememberTodayKey()

    androidx.compose.runtime.LaunchedEffect(journalSeq, dayOffset, currentDayKey) {
        val imported = vm.repo.journal("my-whoop", "0000-01-01", "9999-12-31")
        val native = vm.repo.journal(JOURNAL_DEVICE_ID, "0000-01-01", "9999-12-31")
        val entries = mergeJournalEntries(imported, native)
        val byBehaviour = mutableMapOf<String, MutableSet<String>>()
        val controlsByBehaviour = mutableMapOf<String, MutableSet<String>>()
        for (e in entries) {
            val bucket = if (e.answeredYes) byBehaviour else controlsByBehaviour
            bucket.getOrPut(e.question) { mutableSetOf() }.add(e.day)
        }
        behaviours = byBehaviour.mapValues { it.value.toSet() }
        controls = controlsByBehaviour.mapValues { it.value.toSet() }
        importedQuestions = imported.map { it.question }.distinct()
        val key = journalDayKey(dayOffset)
        dayAnswers = native.filter { it.day == key }.associate { it.question to it.answeredYes }
        // #322: the selected day's numeric values (native-only; imported WHOOP rows carry none).
        dayNumeric = native.filter { it.day == key && it.numericValue != null }
            .associate { it.question to it.numericValue!! }
        fromYesterday = if (dayOffset == 0L) unansweredFrom(native, from = journalDayKey(1L), to = key) else emptyList()
        journalLoaded = true
    }

    // Selected outcome metric for the behaviour-effects half.
    var outcome by remember { mutableStateOf(Outcome.Recovery) }

    // The Rest outcome is a metricSeries, not a DailyMetric column, so it is read beside `days`.
    var restByDay by remember { mutableStateOf<Map<String, Double>>(emptyMap()) }
    androidx.compose.runtime.LaunchedEffect(days) {
        restByDay = insightsRestByDay(vm.repo, vm.activeStrapId)
    }

    // Build outcome day-maps + ordered series off the cached daily metrics. Cheap and
    // recomputed only when an input changes (not on every recomposition).
    val model = remember(days, restByDay, behaviours, controls) {
        buildModel(days, restByDay, behaviours, controls)
    }

    // Ranked behaviour effects for the current outcome (recomputed when outcome/data change).
    val ranked = remember(model, outcome) { rankEffects(model, outcome) }
    // PERF (#707): migrate to the lazy scaffold so only on-screen sections compose + get
    // accessibility-walked. Each eager child becomes its own `item { }`, INCLUDING the standalone
    // `Spacer(sectionGap - 20)` separators, which are real Column children that already sat inside the
    // eager `spacedBy(20.dp)`; a LazyColumn with the same `spacedBy(20.dp)` flanks each item identically,
    // so the rendered spacing is byte-for-byte unchanged. Conditional sections use `if (cond) { item {} }`
    // (never `item { if (cond) }`) so a hidden section emits NO item, an unconditional empty item would
    // otherwise insert a 0-height row that the 20dp arrangement flanks, shifting layout. The one
    // composable-only block (`run { … remember(snapshot) … }`) moves inside its `item { }` (which is
    // @Composable). Order is preserved exactly.
    // LIQUID SKY BACKDROP (the pilot pattern — LiquidScreenSky.kt): the static time-of-day liquid sky
    // settles into the theme canvas behind the header + the first cards (and bleeds full-width up behind the
    // status bar via the scaffold's topBackground plumbing), top-aligned, so the analysis cards float OVER
    // the sky on the flat surface below. The Android equivalent of the iOS
    // `ScreenScaffold(topBackground: liquidScaffoldSky())`; reuses the shared LiquidScreenSky() slot verbatim.
    // Insights has no day-cycle gate of its own, so the sky is always drawn (matching the liquid explorer).
    // Day-cycle sky + sky-behind-cards: the SAME two Appearance gates every other screen honours.
    // (This screen previously drew the sky unconditionally - it now matches Today/Trends/Sleep,
    // including turning OFF with the day-cycle setting.) Read once; SharedPreferences isn't reactive.
    val skyCtx = androidx.compose.ui.platform.LocalContext.current
    val showDayCycleBackground = remember { NoopPrefs.showDayCycleBackground(skyCtx) }
    val skyBehindCards = remember { NoopPrefs.skyBehindCards(skyCtx) }
    LazyScreenScaffold(
        title = uiString(R.string.nav_insights),
        topBackground = screenBackdropSlot(showDayCycleBackground, skyBehindCards),
        // Sky-behind-cards fills the viewport so the transparent cards reveal the sky the whole way
        // down (Today / Trends / Sleep / metric-detail parity - same two prefs, same two behaviours).
        fullBleedBackground = screenBackdropFullBleed(showDayCycleBackground, skyBehindCards),
    ) {

        // --- Native journal logging (always reachable, the account-free way in) ---
        item {
        // Persist a mutated catalog list and refresh state (the pure edit helpers never touch the
        // canonical key, so a rename/regroup/convert keeps history joined; #322).
        fun applyCatalog(next: List<JournalCatalogItem>) {
            saveJournalCatalogItems(ctx, next)
            catalogItems = next
        }
        val journalItems = resolveJournalItems(importedQuestions, catalogItems, includeHidden = false)
        val copyable = fromYesterday.filter { row -> journalItems.any { it.canonical == row.question } }
        JournalLogCard(
            items = journalItems,
            shortList = shortJournalList(
                journalItems, behaviours, dayAnswers.keys + dayNumeric.keys,
                since = LocalDate.now().minusDays(90).toString(),
            ),
            answers = dayAnswers,
            numericAnswers = dayNumeric,
            dayOffset = dayOffset,
            onDayOffset = { dayOffset = it },
            onUseYesterday = if (copyable.isEmpty()) null else ({
                scope.launch {
                    vm.repo.upsertJournal(copyable)
                    journalSeq++
                }
            }),
            onAnswer = { q, yes ->
                scope.launch {
                    vm.repo.upsertJournal(
                        listOf(JournalEntry(JOURNAL_DEVICE_ID, journalDayKey(dayOffset), q, yes)),
                    )
                    journalSeq++
                }
            },
            onNumeric = { q, value ->
                scope.launch {
                    // A numeric log writes answeredYes=true AND the value (#322), so the effects engine
                    // counts the day as logged and the with/without split is unchanged.
                    vm.repo.upsertJournal(
                        listOf(JournalEntry(JOURNAL_DEVICE_ID, journalDayKey(dayOffset), q,
                            answeredYes = true, numericValue = value)),
                    )
                    journalSeq++
                }
            },
            onClear = { q ->
                scope.launch {
                    vm.repo.deleteJournalEntry(JOURNAL_DEVICE_ID, journalDayKey(dayOffset), q)
                    journalSeq++
                }
            },
            onAddCustom = { q, kind, group -> applyCatalog(addCustomJournalItem(catalogItems, q, kind, group)) },
            onRename = { q, name -> applyCatalog(renameJournalItem(catalogItems, q, name)) },
            onSetGroup = { q, group -> applyCatalog(setJournalItemGroup(catalogItems, q, group)) },
            onSetKind = { q, kind -> applyCatalog(setJournalItemKind(catalogItems, q, kind)) },
            onRemoveQuestion = { q -> applyCatalog(removeJournalItem(catalogItems, q)) },
            onRestoreQuestion = { q -> applyCatalog(restoreJournalItem(catalogItems, q)) },
        )
        }

        item { Spacer(Modifier.height(Metrics.sectionGap - 20.dp)) }

        // --- Mind: daily mood check-in + mood ↔ body correlations (Swift Mind-lane
        //     mirror; storage contract + footnote shared verbatim across platforms) ---
        item { MindSection(vm) }

        item { Spacer(Modifier.height(Metrics.sectionGap - 20.dp)) }

        // --- Behaviour effects -------------------------------------------------
        // (Always emits one of three branches → one unconditional item, never empty.)
        item {
        if (!journalLoaded) {
            NoopCard {
                Text(
                    uiString(R.string.l10n_insights_screen_reading_your_journal_and_outcomes_4a59af69),
                    style = NoopType.subhead,
                    color = Palette.textTertiary,
                )
            }
        } else if (behaviours.isEmpty()) {
            // No journal yet, explain, without dead-ending on a paid export.
            DataPendingNote(
                title = uiString(R.string.l10n_insights_screen_insights_read_your_journal_and_outcomes_6ec8aaf9),
                body = "Log behaviours above. After a few days of answers, BioLog ranks how each " +
                    "one moves your recovery, HRV and sleep. Importing a WHOOP export (which " +
                    "includes its journal) backfills history instantly.",
            )
        } else {
            BehaviourSection(
                outcome = outcome,
                onOutcome = { outcome = it },
                ranked = ranked,
            )
        }
        }
    }
}

// MARK: - "What moves you" deep-link
//
// A single NoopCard row into the v5 Insights Hub, the ranked, lag-aware "which of your habits actually
// move your Charge" feed plus the personal alcohol/caffeine dose-response. Charge-world wash (chargeColor
// tint), an accent auto_awesome glyph in a soft rounded chip, a short lag-aware blurb, and a trailing
// chevron. One combined accessibility label so screen readers announce it as a single link. Mirrors the
// Swift InsightsView.whatMovesYouLink.

// MARK: - Activity Cost section (#439)
//
// "What each activity costs your recovery": one ranked NoopCard per sport that cleared the engine's
// minSessions gate, each carrying next-morning Charge vs rest baseline, days-to-baseline, the sample
// count + confidence pill, and the engine's plain-English sentence. Sign-aware tint: a positive cost
// (recovery dipped) reads warm/critical, a recovery-POSITIVE delta reads green. Mirrors the Swift
// InsightsView.activityCostSection exactly.

/**
 * Shape the [ActivityCostEngine] inputs from the loaded sessions + cached daily metrics, then rank.
 * [workouts] → [sport: Set<localDayKey>] (displaySport collapses detected/"Activity" into one bucket
 * and de-camelCases WHOOP names; manual/imported labels pass through), keyed by the LOCAL calendar
 * day the session STARTED via the SAME AnalyticsEngine.dayString path [DailyMetric.day] uses, so the
 * engine's D+1 next-morning alignment is honest. [days] → [localDayKey: Charge] off DailyMetric.recovery.
 */
internal fun computeActivityCosts(
    workouts: List<WorkoutRow>,
    days: List<DailyMetric>,
): List<com.noop.analytics.ActivityCost> {
    // Single "now" offset for every session, the SAME tz-offset basis IntelligenceEngine.kt uses to
    // key DailyMetric.day (getOffset(now)/1000 applied across the run), via the SAME
    // AnalyticsEngine.dayString(ts, offsetSec) path, so the engine's D+1 next-morning lookups align
    // byte-for-byte with the recovery keys (and match the Swift TimeZone.current.secondsFromGMT path).
    val offsetSec = java.util.TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 1_000L
    val activityDaysBySport = HashMap<String, MutableSet<String>>()
    for (w in workouts) {
        val sport = WorkoutEditing.displaySport(w.sport)
        if (sport.isEmpty()) continue
        val day = com.noop.analytics.AnalyticsEngine.dayString(w.startTs, offsetSec)
        activityDaysBySport.getOrPut(sport) { mutableSetOf() }.add(day)
    }
    val recoveryByDay = HashMap<String, Double>()
    for (d in days) {
        d.recovery?.let { recoveryByDay[d.day] = it }
    }
    return com.noop.analytics.ActivityCostEngine.evaluate(
        activityDaysBySport = activityDaysBySport.mapValues { it.value.toSet() },
        recoveryByDay = recoveryByDay,
    )
}

// MARK: - Behaviour effects section

@Composable
private fun BehaviourSection(
    outcome: Outcome,
    onOutcome: (Outcome) -> Unit,
    ranked: List<BehaviorEffect>,
) {
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        TitleWithInfo(
            "What moves your ${outcome.outcomeName.lowercase(Locale.US)}",
            info = "Your average on the days you answered Yes, against the days you answered No. It shows a pattern, not the cause.",
            style = NoopType.title2,
        )
        SegmentedPillControl(
            items = Outcome.entries.toList(),
            selection = outcome,
            label = { it.label },
            onSelect = onOutcome,
        )

        if (ranked.isEmpty()) {
            NoopCard {
                Text(
                    uiString(R.string.l10n_insights_screen_not_enough_overlap_between_your_journal_0ebdd7a2, outcome.outcomeName.lowercase(Locale.US)),
                    style = NoopType.subhead,
                    color = Palette.textTertiary,
                )
            }
        } else {
            // The certain ones first; the rest, often from one or two days, wait behind a tap.
            var showAll by rememberSaveable { mutableStateOf(false) }
            val certain = ranked.filter { it.significant }
            val shown = if (showAll) ranked else certain
            NoopCard {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (shown.isEmpty()) {
                        Text("Nothing certain yet.", style = NoopType.subhead, color = Palette.textSecondary)
                    }
                    shown.forEachIndexed { i, e ->
                        if (i > 0) HorizontalDivider(color = Palette.hairline)
                        EffectRow(e, outcome)
                    }
                    if (certain.size < ranked.size) {
                        TextButton(onClick = { showAll = !showAll }) {
                            Text(
                                if (showAll) "Show less" else "Show ${ranked.size - certain.size} less certain",
                                style = NoopType.subhead,
                                color = Palette.accent,
                            )
                        }
                    }
                }
            }
        }
    }
}

/** One behaviour: its name, the outcome with and without it, and the difference. */
@Composable
private fun EffectRow(e: BehaviorEffect, outcome: Outcome) {
    val tone = when {
        e.delta == 0.0 || !e.significant -> StrandTone.Neutral
        (e.delta > 0) == outcome.higherIsBetter -> StrandTone.Positive
        else -> StrandTone.Critical
    }
    val arrow = if (e.delta > 0) "↑" else if (e.delta < 0) "↓" else "→"
    val sentence = effectSentence(e, outcome)
    Row(
        modifier = Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = sentence },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(e.behavior, style = NoopType.body, color = Palette.textPrimary)
            Text(
                "${outcome.format(e.meanWith)} on ${uiPlural(R.plurals.trends_n_days, e.nWith, e.nWith)} · ${outcome.format(e.meanWithout)} without",
                style = NoopType.footnote,
                color = Palette.textSecondary,
            )
        }
        StatePill("$arrow ${String.format(Locale.US, "%.1f", abs(e.delta))}", tone = tone, showsDot = false)
    }
}

// MARK: - Model building + math (simple, honest, no external analytics)

/** Build the per-outcome day maps from cached daily metrics. */
private fun buildModel(
    days: List<DailyMetric>,
    restByDay: Map<String, Double>,
    behaviours: Map<String, Set<String>>,
    controls: Map<String, Set<String>>,
): InsightModel {
    val outcomeByDay = mutableMapOf<Outcome, Map<String, Double>>()
    for (o in Outcome.entries) {
        outcomeByDay[o] = days.mapNotNull { d -> o.pick(d, restByDay)?.let { d.day to it } }.toMap()
    }
    return InsightModel(behaviours, controls, outcomeByDay)
}

/** Rank behaviour effects for one outcome by |Cohen's d|, significant first. */
private fun rankEffects(model: InsightModel, outcome: Outcome): List<BehaviorEffect> {
    val outcomeDays = model.outcomeByDay[outcome] ?: emptyMap()
    if (outcomeDays.isEmpty()) return emptyList()
    // Through the shared engine, not a local copy. This screen used to carry its own with/without split,
    // its own pooled-SD Cohen's d and a "crude significance" (|d| >= 0.5 with >= 3 a side) where iOS's
    // same screen ran a Welch p — so identical journals could flag different behaviours on the two
    // platforms. EffectRanker.rankNoLag is the byte-identical twin of Swift's BehaviorInsights.rank,
    // which is what iOS calls here.
    return EffectRanker.rankNoLag(model.behaviours, model.controls, outcomeDays, outcome.outcomeName)
}

// MARK: - Statistics (pooled-SD Cohen's d, Pearson r)

// MARK: - Text + colour helpers

private fun effectSentence(e: BehaviorEffect, outcome: Outcome): String {
    val dir = when {
        e.delta > 0 -> "higher"
        e.delta < 0 -> "lower"
        else -> "no different"
    }
    val name = outcome.outcomeName.lowercase(Locale.US)
    if (e.delta == 0.0) {
        return "On days you logged ${e.behavior.lowercase(Locale.US)}, your $name was no different."
    }
    val withStr = outcome.format(e.meanWith)
    val withoutStr = outcome.format(e.meanWithout)
    return "On days you logged ${e.behavior.lowercase(Locale.US)}, your $name averaged " +
        "$withStr, $dir than the $withoutStr on days you didn't."
}

