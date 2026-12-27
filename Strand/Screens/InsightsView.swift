import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

/// The journal: the day's questions, today's mood, and which answers go with better or worse scores.

/// The load runs again after new data and when the date changes.
private struct InsightsLoadKey: Equatable {
    let seq: Int
    let dayKey: String
}

/// What the page last read, so opening it again without new data does not read the journal again.
struct InsightsLoadCache {
    /// The days each question was answered Yes.
    let behaviours: [String: Set<String>]
    /// The days each question was answered No. Only these count as "without", never the unanswered ones.
    let controls: [String: Set<String>]
    let importedQuestions: [String]
    let dayAnswers: [String: Bool]
    let dayNumeric: [String: Double]
    let fromYesterday: [JournalEntry]
    /// The day the answers belong to.
    let journalDayOffset: Int
    let outcomeByKey: [String: [String: Double]]
}

struct InsightsView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var router: NavRouter
    @EnvironmentObject private var ble: BLEManager
    @Environment(\.scenePhase) private var scenePhase

    enum Outcome: String, CaseIterable, Identifiable {
        case recovery, hrv, sleep, rhr
        var id: String { rawValue }

        var label: String {
            switch self {
            case .recovery: return String(localized: "Recovery")
            case .hrv: return "HRV"
            case .sleep: return String(localized: "Sleep")
            case .rhr: return "RHR"
            }
        }

        var key: String {
            switch self {
            case .recovery: return "recovery"
            case .hrv: return "hrv"
            case .sleep: return "sleep_performance"
            case .rhr: return "rhr"
            }
        }

        /// The name inside a sentence.
        var spoken: String {
            switch self {
            case .recovery: return String(localized: "recovery")
            case .hrv: return "HRV"
            case .sleep: return String(localized: "sleep")
            case .rhr: return String(localized: "resting HR")
            }
        }

        var higherIsBetter: Bool { self != .rhr }

        func text(_ value: Double) -> String {
            let whole = Int(value.rounded())
            switch self {
            case .recovery, .sleep: return "\(whole)%"
            case .hrv: return "\(whole) ms"
            case .rhr: return "\(whole) bpm"
            }
        }
    }

    @State private var outcome: Outcome = .recovery
    @State private var data: InsightsLoadCache?
    @State private var ranked: [BehaviorEffect] = []
    @State private var showAll = false
    @State private var journalDayOffset = 0
    @State private var currentDayKey = Repository.localDayKey(Date())

    var body: some View {
        ScreenScaffold(title: "Journal", onRefresh: { ble.syncNow(); await repo.refresh() }, lazy: true) {
            if let data {
                VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
                    JournalLogCard(importedQuestions: data.importedQuestions, yesDays: data.behaviours,
                                   answers: data.dayAnswers, numericAnswers: data.dayNumeric,
                                   fromYesterday: data.fromYesterday, dayOffset: $journalDayOffset,
                                   onChanged: { Task { await load() } })
                    MindSection()
                    if data.behaviours.isEmpty {
                        DataPendingNote(title: "Insights read your journal and outcomes",
                                        message: "Log behaviours above. After a few days of answers, BioLog ranks how each one moves your recovery, HRV and sleep. Importing a WHOOP export (which includes its journal) backfills history instantly.")
                    } else {
                        effects
                    }
                }
            } else {
                ComingSoon(what: "Reading your journal and outcomes…")
            }
        }
        .task(id: InsightsLoadKey(seq: repo.refreshSeq, dayKey: currentDayKey)) { await load(allowCache: true) }
        .onChangeCompat(of: outcome) { _ in rank() }
        .onAppear {
            refreshCurrentDayKey()
            // Today can ask for a certain day.
            if let day = router.pendingJournalDayOffset {
                journalDayOffset = day
                router.pendingJournalDayOffset = nil
                Task { await load() }
            }
        }
        .onChangeCompat(of: scenePhase) { if $0 == .active { refreshCurrentDayKey() } }
    }

    private func refreshCurrentDayKey() {
        let key = Repository.localDayKey(Date())
        if key != currentDayKey { currentDayKey = key }
    }

    // MARK: Loading

    private func load(allowCache: Bool = false) async {
        if allowCache, repo.insightsLoadedSeq == repo.refreshSeq, repo.insightsLoadedDayKey == currentDayKey,
           let cached = repo.insightsCache, cached.journalDayOffset == journalDayOffset {
            data = cached
            rank()
            return
        }
        let seq = repo.refreshSeq, today = currentDayKey, offset = journalDayOffset
        let entries = await repo.journalEntries()
        var yes: [String: Set<String>] = [:], no: [String: Set<String>] = [:]
        for e in entries {
            if e.answeredYes { yes[e.question, default: []].insert(e.day) } else { no[e.question, default: []].insert(e.day) }
        }
        var seen = Set<String>()
        let imported = await repo.importedJournalEntries().map(\.question).filter { seen.insert($0).inserted }
        let day = WeeklyDigestEngine.addDays(Repository.localDayKey(Date()), -offset)
        let answers = await repo.nativeJournalAnswers(day: day)
        let numbers = await repo.nativeJournalNumeric(day: day)
        let yesterday = offset == 0
            ? await repo.unansweredJournal(from: WeeklyDigestEngine.addDays(day, -1), to: day) : []
        let mergedDays = repo.days
        var outcomes: [String: [String: Double]] = [:]
        for key in Outcome.allCases.map(\.key) {
            outcomes[key] = await repo.insightsOutcomeDays(key: key, mergedDays: mergedDays)
        }
        // Another day was picked while this one was read.
        guard offset == journalDayOffset else { return }
        let loaded = InsightsLoadCache(behaviours: yes, controls: no, importedQuestions: imported, dayAnswers: answers,
                                       dayNumeric: numbers, fromYesterday: yesterday, journalDayOffset: offset,
                                       outcomeByKey: outcomes)
        data = loaded
        rank()
        repo.insightsCache = loaded
        repo.insightsLoadedSeq = seq
        repo.insightsLoadedDayKey = today
    }

    private func rank() {
        guard let data else { return }
        ranked = BehaviorInsights.rank(behaviors: data.behaviours, controls: data.controls,
                                       outcomeByDay: data.outcomeByKey[outcome.key] ?? [:], outcome: outcome.spoken)
    }

    // MARK: - Activity Cost input shaping (#439)
    //
    // The engine is pure + unit-tested; ALL the DB→input shaping lives here in the view. Sessions
    // become [sport: Set<localDayKey>] and the merged daily metrics become [localDayKey: Charge], then
    // ActivityCostEngine.evaluate ranks the per-sport recovery cost. Keying both sides on the LOCAL
    // calendar day (DailyMetric.day's calendar) keeps the engine's D+1 next-morning lookups aligned.

    // `internal` (not private) so the Workouts post-log note (#439) reuses the exact same input
    // shaping rather than duplicating it, one source of truth for [sport: days] / [day: Charge].
    static func computeActivityCosts(workouts: [WorkoutRow], days: [DailyMetric]) -> [ActivityCost] {
        // Local-day offset so the activity day key lands on the SAME calendar as DailyMetric.day
        // (which IntelligenceEngine/WhoopImporter both bucket by local midnight, #277).
        let tzOffset = TimeZone.current.secondsFromGMT()
        var activityDaysBySport: [String: Set<String>] = [:]
        for w in workouts {
            // displaySport collapses the detector's "detected" token into one "Activity" bucket and
            // de-camelCases WHOOP sport names; manual/imported labels pass through unchanged.
            let sport = WorkoutSource.displaySport(w.sport)
            guard !sport.isEmpty else { continue }
            let day = AnalyticsEngine.dayString(w.startTs, offsetSec: tzOffset)
            activityDaysBySport[sport, default: []].insert(day)
        }
        var recoveryByDay: [String: Double] = [:]
        for d in days {
            if let r = d.recovery { recoveryByDay[d.day] = r }
        }
        return ActivityCostEngine.evaluate(activityDaysBySport: activityDaysBySport,
                                           recoveryByDay: recoveryByDay)
    }

    // MARK: What moves you

    private var effects: some View {
        let certain = ranked.filter(\.significant)
        let shown = showAll ? ranked : certain
        return VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            TitleWithInfo("What moves your \(outcome.spoken)",
                          info: String(localized: "Your average on the days you answered Yes, against the days you answered No. It shows a pattern, not the cause."),
                          font: StrandFont.title2)
            SegmentedPillControl(Outcome.allCases, selection: $outcome, adaptsToAvailableWidth: true) { $0.label }
                .accessibilityLabel("Outcome metric")
            NoopCard {
                VStack(alignment: .leading, spacing: 12) {
                    if ranked.isEmpty {
                        note("Not enough overlap between your journal answers and \(outcome.spoken) to measure an effect yet. Keep logging. Effects need days both with and without each behaviour.")
                    } else if shown.isEmpty {
                        note("Nothing certain yet.")
                    }
                    ForEach(Array(shown.enumerated()), id: \.element.behavior) { place, effect in
                        if place > 0 { Divider().overlay(StrandPalette.hairline) }
                        effectRow(effect)
                    }
                    if certain.count < ranked.count {
                        Button { showAll.toggle() } label: {
                            Text(showAll ? "Show less" : "Show \(ranked.count - certain.count) less certain")
                                .font(StrandFont.subhead).foregroundStyle(StrandPalette.accent)
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func effectRow(_ e: BehaviorEffect) -> some View {
        let tone: StrandTone = !e.significant || e.delta == 0 ? .neutral
            : (e.delta > 0) == outcome.higherIsBetter ? .positive : .critical
        let arrow = e.delta > 0 ? "↑" : e.delta < 0 ? "↓" : "→"
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: e.behavior).font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                Text("\(outcome.text(e.meanWith)) on \(e.nWith) days · \(outcome.text(e.meanWithout)) without")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            StatePill("\(arrow) \(String(format: "%.1f", abs(e.delta)))", tone: tone, showsDot: false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: BehaviorInsights.sentence(e)))
    }
}

// MARK: - Preview

#if DEBUG
@MainActor
private func insightsPreviewRepo() -> Repository {
    let repo = Repository(deviceId: "preview")
    repo.loaded = true
    return repo
}

#Preview("Journal") {
    InsightsView()
        .environmentObject(insightsPreviewRepo())
        .environmentObject(NavRouter())
        .environmentObject(AppModel().ble)
        .frame(width: 920, height: 900)
        .preferredColorScheme(.dark)
}
#endif
