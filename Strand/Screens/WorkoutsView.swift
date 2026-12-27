import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore
import Foundation

// MARK: - Workouts
//
// Start or add a workout, a month calendar of every session, the sessions of the chosen day, and one
// summary card for the last 7 days / 30 days / 90 days / year / all.

struct WorkoutsView: View {
    @EnvironmentObject var repo: Repository
    // `AppModel` publishes about once a second, so only `WorkoutStartControl` below observes it.
    @EnvironmentObject var intelligence: IntelligenceEngine

    @State private var rows: [WorkoutRow]
    @State private var loaded: Bool
    @State private var range: Range = .all
    private let usesPreviewRows: Bool

    /// The first read covers this many days, so a long imported history never delays the first paint. The
    /// rest is read right after it.
    static let firstPaintWindowDays = 400

    @State private var sheet: SheetTarget?
    @State private var detail: DetailTarget?
    /// "Sessions like this usually …", shown for a few seconds after a workout is saved or renamed.
    @State private var postLogNote: String?

    @State private var selectionMode = false
    @State private var selected: Set<String> = []
    @State private var mergeSportPrompt: MergeTarget?

    /// `editing == nil` adds a workout. `isCopy` pre-fills from an imported row but saves a new one: the
    /// imported row must never travel on as `replacing:`, or the save would retire it.
    private struct SheetTarget: Identifiable {
        let editing: WorkoutRow?
        var isCopy = false
        let id = UUID()
    }

    private struct DetailTarget: Identifiable {
        let row: WorkoutRow
        let id = UUID()
    }

    private struct MergeTarget: Identifiable {
        let rows: [WorkoutRow]
        let id = UUID()
    }

    init(previewRows: [WorkoutRow]? = nil) {
        _rows = State(initialValue: previewRows ?? [])
        _loaded = State(initialValue: previewRows != nil)
        usesPreviewRows = previewRows != nil
    }

    var body: some View {
        ScreenScaffold(title: "Workouts", onRefresh: { await repo.refresh() }, lazy: true) {
            WorkoutStartControl { sheet = SheetTarget(editing: nil) }
            if !rows.isEmpty {
                if let postLogNote { postLogBanner(postLogNote) }
                sessionsSection
                summarySection
            } else if loaded {
                DataPendingNote(title: "No workouts yet",
                                message: "They come from your WHOOP and Apple Health history. Import in Data Sources to bring them in, or add one you tracked elsewhere.")
            } else {
                ComingSoon(what: "Loading your sessions…")
            }
            #if os(iOS)
            NavigationLink(value: TabRoute.liftLog) {
                NoopCard(padding: 0) { SettingsLinkLabel("Lift log", icon: "dumbbell.fill") }
            }
            .buttonStyle(.plain)
            #endif
        }
        .task(id: repo.refreshSeq) {
            guard !usesPreviewRows else { return }
            if !loaded {
                rows = await repo.workoutRows(days: Self.firstPaintWindowDays)
                range = defaultRange
                loaded = true
            }
            await reload()
        }
        .sheet(item: $sheet) { target in
            ManualWorkoutSheet(editing: target.editing) { row, replacing in
                Task {
                    await repo.saveManualWorkout(row, replacing: target.isCopy ? nil : replacing)
                    await intelligence.analyzeRecent()
                    await reload()
                    await showPostLogNote(forSport: WorkoutSource.displaySport(row.sport))
                }
            }
        }
        .sheet(item: $detail) { target in
            NavigationStack {
                WorkoutDetailView(row: target.row).environmentObject(repo)
            }
            #if os(iOS)
            .noopSheetPresentation(largeFirst: true)
            #else
            .frame(width: 620, height: 720)
            #endif
        }
        .workoutSelectionCover(item: $mergeSportPrompt) { target in
            StartWorkoutSheet(title: String(localized: "Name the merged session"),
                              subtitle: String(localized: "These sessions have no sport label yet. Pick one for the merged session."),
                              actionVerb: String(localized: "Merge")) { name in
                performMerge(target.rows, sport: name)
            }
        }
    }

    // MARK: - Actions

    private func reload() async { rows = await repo.workoutRows() }

    private func showPostLogNote(forSport sport: String) async {
        let costs = InsightsView.computeActivityCosts(workouts: rows, days: repo.days)
        guard let match = costs.first(where: { $0.sport == sport }) else { postLogNote = nil; return }
        let sentence = match.sentence()
        withAnimation(.easeOut(duration: 0.2)) { postLogNote = sentence }
        try? await Task.sleep(nanoseconds: 7_000_000_000)
        if postLogNote == sentence { withAnimation(.easeOut(duration: 0.2)) { postLogNote = nil } }
    }

    private func postLogBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(StrandPalette.effortColor)
                .accessibilityHidden(true)
            Text(text).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(NoopMetrics.space3)
        .background(StrandPalette.effortColor.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func relabel(_ row: WorkoutRow, to sport: String) {
        Task {
            await repo.relabelDetected(row, sport: sport)
            await reload()
            await showPostLogNote(forSport: WorkoutSource.displaySport(sport))
        }
    }

    private func delete(_ row: WorkoutRow) {
        // The route lives outside the database, so it goes with the row.
        RouteStore.remove(startTs: row.startTs, sport: row.sport)
        Task { await repo.deleteWorkout(row); await reload() }
    }

    /// Stable English names: they are stored and matched, and shown through `displaySport`.
    private static let relabelSports = ["Running", "Walking", "Cycling", "Strength Training",
                                        "Swimming", "Rowing", "Yoga", "HIIT",
                                        "CrossFit", "Hiking", "Tennis"]

    private func asManualCopy(_ row: WorkoutRow) -> WorkoutRow {
        WorkoutRow(startTs: row.startTs, endTs: row.endTs, sport: WorkoutSource.editableSport(row.sport),
                   source: "manual", durationS: row.durationS, energyKcal: row.energyKcal,
                   avgHr: row.avgHr, maxHr: row.maxHr, strain: row.strain, distanceM: row.distanceM,
                   zonesJSON: row.zonesJSON, notes: row.notes, steps: row.steps)
    }

    // MARK: - All sessions

    private func selectionKey(_ row: WorkoutRow) -> String { "\(row.startTs)|\(row.sport)" }

    private var sessionsSection: some View {
        let byDay = Dictionary(grouping: rows) {
            Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.startTs)))
        }
        let marks = byDay.mapValues { sessions -> DayMark in
            let seconds = sessions.reduce(0.0) { $0 + ($1.durationS ?? Double($1.endTs - $1.startTs)) }
            return DayMark(text: String(localized: "\(Int(seconds / 60))m"), color: StrandPalette.effortColor)
        }
        return VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            HStack(alignment: .firstTextBaseline) {
                SectionHeader("All Sessions", overline: "Log", trailing: String(localized: "\(rows.count) total"))
                if rows.contains(where: WorkoutMerge.isMergeable) { selectPill }
            }
            if selectionMode { selectionToolbar }
            MonthCalendar(marks: marks) { day in dayTable(byDay[day] ?? []) }
        }
    }

    private func endSelection() {
        withAnimation(.easeOut(duration: 0.15)) { selectionMode = false; selected.removeAll() }
    }

    private var selectPill: some View {
        Button {
            if selectionMode { endSelection() } else { withAnimation(.easeOut(duration: 0.15)) { selectionMode = true } }
        } label: {
            Text(selectionMode ? "Done" : "Select")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.accent)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(StrandPalette.surfaceInset, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(selectionMode ? "Finish selecting" : "Select sessions to merge or delete")
    }

    private var selectionToolbar: some View {
        let chosen = rows.filter { selected.contains(selectionKey($0)) }
        let canMerge = WorkoutMerge.canMerge(chosen)
        return HStack(spacing: 12) {
            Button { beginMerge(chosen) } label: {
                Label("Merge (\(chosen.count))", systemImage: "arrow.triangle.merge").frame(minHeight: 44)
            }
            .disabled(!canMerge)
            .foregroundStyle(canMerge ? StrandPalette.effortColor : StrandPalette.textTertiary)
            Button(role: .destructive) {
                endSelection()
                Task { await repo.bulkDeleteWorkouts(chosen); await reload() }
            } label: {
                Label("Delete (\(chosen.count))", systemImage: "trash").frame(minHeight: 44)
            }
            .disabled(chosen.isEmpty)
            .foregroundStyle(chosen.isEmpty ? StrandPalette.textTertiary : StrandPalette.statusCritical)
            Spacer(minLength: 0)
            Button("Cancel") { endSelection() }.foregroundStyle(StrandPalette.textSecondary)
        }
        .font(StrandFont.subhead)
        .buttonStyle(.plain)
        .padding(.horizontal, NoopMetrics.space3)
        .background(StrandPalette.effortColor.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous))
    }

    private func beginMerge(_ chosen: [WorkoutRow]) {
        guard WorkoutMerge.canMerge(chosen) else { return }
        if WorkoutMerge.resolvedSport(chosen) == nil {
            mergeSportPrompt = MergeTarget(rows: chosen)
        } else {
            performMerge(chosen, sport: nil)
        }
    }

    private func performMerge(_ chosen: [WorkoutRow], sport: String?) {
        guard let merged = WorkoutMerge.merge(chosen, sport: sport) else { return }
        endSelection()
        mergeSportPrompt = nil
        Task {
            await repo.mergeWorkouts(chosen, into: merged)
            await intelligence.analyzeRecent()
            await reload()
        }
    }

    // MARK: - The chosen day

    private enum Col {
        static let duration: CGFloat = 48
        static let hr: CGFloat = 32
        static let kcal: CGFloat = 44
        static let source: CGFloat = 52
        static let menu: CGFloat = 40
    }

    private func dayTable(_ sessions: [WorkoutRow]) -> some View {
        NoopCard(padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if selectionMode { Color.clear.frame(width: 30, height: 1) }
                    Text("SPORT").strandOverline().frame(maxWidth: .infinity, alignment: .leading)
                    Text("DUR").strandOverline().frame(width: Col.duration, alignment: .trailing)
                    Text("HR").strandOverline().frame(width: Col.hr, alignment: .trailing)
                    Text("KCAL").strandOverline().frame(width: Col.kcal, alignment: .trailing)
                    Text("SRC").strandOverline().frame(width: Col.source, alignment: .trailing)
                    Color.clear.frame(width: Col.menu, height: 1)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.leading, NoopMetrics.cardPadding)
                .frame(height: 34)
                .accessibilityHidden(true)
                Divider().overlay(StrandPalette.hairline)
                ForEach(Array(sessions.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Divider().overlay(StrandPalette.hairline.opacity(0.5)) }
                    sessionRow(row)
                }
            }
        }
    }

    private func sessionRow(_ row: WorkoutRow) -> some View {
        let selectable = WorkoutMerge.isMergeable(row)
        let isSelected = selected.contains(selectionKey(row))
        return Button {
            guard selectionMode else { detail = DetailTarget(row: row); return }
            guard selectable else { return }
            if isSelected { selected.remove(selectionKey(row)) } else { selected.insert(selectionKey(row)) }
        } label: {
            HStack(spacing: 0) {
                if selectionMode { selectionGlyph(selectable: selectable, isSelected: isSelected) }
                Image(systemName: sportSymbol(row.sport))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(StrandPalette.textSecondary)
                    .frame(width: 18)
                    .padding(.trailing, 6)
                VStack(alignment: .leading, spacing: 1) {
                    Text(WorkoutSource.displaySport(row.sport)).font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text(timeRange(row)).font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                cell(durationLabel(row.durationS), width: Col.duration, color: StrandPalette.textPrimary)
                cell(row.avgHr.map(String.init), width: Col.hr, color: StrandPalette.metricRose)
                cell(row.energyKcal.map(grouped), width: Col.kcal, color: StrandPalette.metricAmber)
                // The stack keeps the column when there is no badge to show.
                ZStack { WorkoutSourceBadge(source: row.source) }.frame(width: Col.source, alignment: .trailing)
                Color.clear.frame(width: Col.menu, height: 1)
            }
            .lineLimit(1)
            .padding(.leading, NoopMetrics.cardPadding)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle())
        // Outside the row button: a menu inside a button's label is never reachable by VoiceOver.
        .overlay(alignment: .trailing) {
            if !selectionMode {
                Menu { rowMenu(row) } label: {
                    Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
                        .rotationEffect(.degrees(90))
                        .foregroundStyle(StrandPalette.textTertiary)
                        .frame(width: Col.menu, height: 56)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Workout actions")
            }
        }
        .contextMenu { if !selectionMode { rowMenu(row) } }
        .accessibilityLabel(rowLabel(row, selectable: selectable, isSelected: isSelected))
        .accessibilityHint(selectionMode ? "" : "Opens workout detail")
    }

    private func cell(_ text: String?, width: CGFloat, color: Color) -> some View {
        Text(text ?? "–")
            .font(StrandFont.number(13, weight: .regular))
            .foregroundStyle(text == nil ? StrandPalette.textTertiary : color)
            .minimumScaleFactor(0.7)
            .frame(width: width, alignment: .trailing)
    }

    private func selectionGlyph(selectable: Bool, isSelected: Bool) -> some View {
        Image(systemName: !selectable ? "lock.fill" : isSelected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: selectable ? 20 : 14))
            .foregroundStyle(isSelected ? StrandPalette.effortColor : StrandPalette.textTertiary)
            .frame(width: 30, alignment: .leading)
    }

    private func rowLabel(_ row: WorkoutRow, selectable: Bool, isSelected: Bool) -> String {
        var parts = [WorkoutSource.displaySport(row.sport), timeRange(row)]
        if let d = durationLabel(row.durationS) { parts.append(d) }
        if let hr = row.avgHr { parts.append(String(localized: "\(hr) bpm")) }
        if let k = row.energyKcal { parts.append(String(localized: "\(grouped(k)) kcal")) }
        if selectionMode {
            parts.append(!selectable ? String(localized: "Imported, can't be merged")
                         : isSelected ? String(localized: "Selected") : String(localized: "Not selected"))
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func rowMenu(_ row: WorkoutRow) -> some View {
        switch WorkoutSource.classify(row.source) {
        case .detected:
            Menu("Re-label as") {
                ForEach(Self.relabelSports, id: \.self) { sport in
                    Button(WorkoutSource.displaySport(sport)) { relabel(row, to: sport) }
                }
            }
            Button("Edit details…") { sheet = SheetTarget(editing: row) }
            Divider()
            Button("Dismiss (not a workout)", role: .destructive) {
                Task { await repo.dismissDetected(row); await reload() }
            }
        case .manual:
            Button("Edit…") { sheet = SheetTarget(editing: row) }
            Divider()
            Button("Delete", role: .destructive) { delete(row) }
        case .whoop, .apple, .lifting, .activityFile:
            // Imported history is read-only: offer a manual copy instead.
            Button("Duplicate as manual…") { sheet = SheetTarget(editing: asManualCopy(row), isCopy: true) }
        }
    }

    // MARK: - Summary

    private var summarySection: some View {
        let shown = effectiveRange
        let windowRows = sessions(in: shown)
        return VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SegmentedPillControl(Range.allCases, selection: $range, fillsAvailableWidth: true) { $0.label }
            if shown != range {
                Text("Few sessions, so this shows \(shown.caption)")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.statusWarning)
            }
            NoopCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 0) {
                        stat("SESSIONS", "\(windowRows.count)")
                        stat("TIME", hours(windowRows.compactMap(\.durationS).reduce(0, +)))
                        stat("KCAL", grouped(windowRows.compactMap(\.energyKcal).reduce(0, +)))
                    }
                    ForEach(sportGroups(windowRows)) { group in
                        Divider().overlay(StrandPalette.hairline)
                        HStack(spacing: 10) {
                            Image(systemName: group.symbol).font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(StrandPalette.effortColor).frame(width: 22)
                                .accessibilityHidden(true)
                            Text(group.id).font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text("\(group.count) · \(hours(group.seconds)) · \(grouped(group.kcal)) kcal")
                                .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textSecondary)
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func stat(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).strandOverline()
            Text(value).font(StrandFont.number(17)).foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private struct SportGroup: Identifiable {
        let id: String
        let symbol: String
        let count: Int
        let seconds: Double
        let kcal: Double
    }

    /// Grouped by the name on screen, so a detected bout and one saved as "Activity" share a row.
    private func sportGroups(_ rows: [WorkoutRow]) -> [SportGroup] {
        Dictionary(grouping: rows) { WorkoutSource.displaySport($0.sport) }
            .map { name, list in
                SportGroup(id: name, symbol: sportSymbol(list[0].sport), count: list.count,
                           seconds: list.compactMap(\.durationS).reduce(0, +),
                           kcal: list.compactMap(\.energyKcal).reduce(0, +))
            }
            .sorted { ($0.count, $0.seconds) > ($1.count, $1.seconds) }
    }

    // MARK: - Range

    private enum Range: CaseIterable, Hashable {
        case week, month, quarter, year, all

        var label: String {
            switch self {
            case .week:    return String(localized: "7D")
            case .month:   return String(localized: "30D")
            case .quarter: return String(localized: "90D")
            case .year:    return String(localized: "1Y")
            case .all:     return String(localized: "All")
            }
        }

        var caption: String {
            switch self {
            case .week:    return String(localized: "last 7 days")
            case .month:   return String(localized: "last 30 days")
            case .quarter: return String(localized: "last 90 days")
            case .year:    return String(localized: "last year")
            case .all:     return String(localized: "all time")
            }
        }

        /// nil = no cutoff.
        var days: Int? {
            switch self {
            case .week:    return 7
            case .month:   return 30
            case .quarter: return 90
            case .year:    return 365
            case .all:     return nil
            }
        }
    }

    /// Counted back from the newest session, so an old import still opens on something.
    private func sessions(in range: Range) -> [WorkoutRow] {
        guard let days = range.days, let last = rows.map(\.startTs).max() else { return rows }
        return rows.filter { $0.startTs >= last - days * 86_400 }
    }

    /// The chosen range, or the next wider one that has a session.
    private var effectiveRange: Range {
        let wider = Range.allCases.drop { $0 != range }
        return wider.first { !sessions(in: $0).isEmpty } ?? .all
    }

    /// The tightest range with at least two sessions.
    private var defaultRange: Range {
        Range.allCases.first { $0.days != nil && sessions(in: $0).count >= 2 } ?? .all
    }

    // MARK: - Formatting

    private func timeRange(_ row: WorkoutRow) -> String {
        let start = AppClock.hourMinute(Date(timeIntervalSince1970: TimeInterval(row.startTs)))
        guard row.endTs > row.startTs else { return start }
        return "\(start) - \(AppClock.hourMinute(Date(timeIntervalSince1970: TimeInterval(row.endTs))))"
    }

    private func durationLabel(_ s: Double?) -> String? {
        guard let s, s > 0 else { return nil }
        let h = Int(s.rounded()) / 3600, m = Int(s.rounded()) % 3600 / 60
        return h > 0 ? String(localized: "\(h)h \(m)m") : String(localized: "\(m)m")
    }

    private func hours(_ seconds: Double) -> String {
        let value = String(format: "%.1f", seconds / 3600)
        return String(localized: "\(value)h")
    }

    private func grouped(_ v: Double) -> String { Int(v.rounded()).formatted() }
}

/// Where a session came from. WHOOP history is the normal source, so only the exceptions get a badge.
struct WorkoutSourceBadge: View {
    let source: String

    var body: some View {
        switch WorkoutSource.classify(source) {
        case .whoop:        EmptyView()
        case .apple:        badge("APL", "Source Apple Health", StrandPalette.accent)
        case .detected:     badge("AUTO", "Source on-device detected", StrandPalette.accent)
        case .manual:       badge("MAN", "Source manual entry", StrandPalette.textSecondary)
        case .lifting:      badge("LIFT", "Source imported lifting log", StrandPalette.accent)
        case .activityFile: badge("FILE", "Source imported activity file", StrandPalette.accent)
        }
    }

    private func badge(_ text: LocalizedStringKey, _ spoken: LocalizedStringKey, _ tint: Color) -> some View {
        SourceBadge(text, tint: tint).fixedSize().accessibilityLabel(spoken)
    }
}

#if DEBUG
@MainActor
private func previewWorkoutRows() -> [WorkoutRow] {
    let now = Int(Date().timeIntervalSince1970)
    let day = 86_400
    return [
        WorkoutRow(startTs: now - 3600, endTs: now,
                   sport: "Running", source: "whoop", durationS: 3600, energyKcal: 712,
                   avgHr: 152, maxHr: 178, strain: 14.2, distanceM: 10_400,
                   zonesJSON: #"{"z1":12.5,"z2":28.0,"z3":33.5,"z4":18.0,"z5":6.0}"#, notes: nil, steps: nil),
        WorkoutRow(startTs: now - day - 2700, endTs: now - day,
                   sport: "Strength Training", source: "manual", durationS: 2700, energyKcal: 388,
                   avgHr: 118, maxHr: 156, strain: 9.4, distanceM: nil,
                   zonesJSON: nil, notes: nil, steps: nil),
        WorkoutRow(startTs: now - day * 2 - 1800, endTs: now - day * 2,
                   sport: "Cycling", source: "apple_health", durationS: 1800, energyKcal: 240,
                   avgHr: nil, maxHr: nil, strain: nil, distanceM: 12_800,
                   zonesJSON: nil, notes: nil, steps: nil),
    ]
}

#Preview("Workouts") {
    let repo = Repository(deviceId: "preview")
    let model = AppModel()
    return WorkoutsView(previewRows: previewWorkoutRows())
        .environmentObject(repo)
        .environmentObject(model)
        .environmentObject(model.live)
        .environmentObject(IntelligenceEngine(repo: repo, profile: ProfileStore(), deviceId: "preview"))
}
#endif
