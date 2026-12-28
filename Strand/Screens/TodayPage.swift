//  TodayPage.swift
//  BioLog's first page: the three scores, the health monitor, live heart rate, the day's activities and one
//  question. Each card opens the page that holds the full numbers. The Mac app keeps LiquidTodayView.

#if os(iOS)
import StrandAnalytics
import StrandDesign
import SwiftUI
import WhoopProtocol
import WhoopStore

/// Everything the cards read for the chosen day, swapped in as one value so no card shows two days at once.
private struct TodayData {
    var dayKey = ""
    var row: DailyMetric?
    var charge = LiquidTodayView.ChargeDisplay.noData
    /// The recovery the strain target is built on: today's, or last night's while it is still fresh.
    var targetRecovery: Double?
    /// The row the recovery number came from, for its explanation.
    var recoveryRow: DailyMetric?
    var rest: Double?
    /// 0–100 as stored.
    var strain: Double?
    var lastStrain: (day: String, value: Double)?
    var tiles: [HealthTile] = []
    var vitals: [Verdict] = []
    var stepsRoute: TabRoute?
    var caloriesRoute: TabRoute?
    var activities: [DayActivity] = []
    var legacyRRGap = false

    var latestSleep: DaySleep? {
        activities.compactMap { if case .sleep(let s) = $0 { return s } else { return nil } }.max { $0.endTs < $1.endTs }
    }
}

struct TodayPage: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var router: NavRouter
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var ble: BLEManager

    @AppStorage(TodayCard.storageKey) private var cardsRaw = ""
    @AppStorage(HealthTile.storageKey) private var tilesRaw = ""
    @AppStorage(DayCycleMode.storageKey) private var dayCycleModeRaw = DayCycleMode.sleepOnset.rawValue
    @AppStorage(HydrationStore.enabledKey) private var hydrationEnabled = false
    @AppStorage("noop.coachEnabled") private var coachEnabled = true
    @AppStorage(PuffinExperiment.journalReminderKey) private var energyCardOn = true
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.whoop.rawValue
    /// The note the user closed, by its own title, so a new situation is told again.
    @AppStorage("today.closedNote") private var closedNote = ""

    @State private var offset = 0
    @State private var data: TodayData?
    @State private var showDayPicker = false
    @State private var showRecovery = false
    @State private var showCoach = false
    @State private var guide: ScoreSection?
    @State private var editing: LayoutEditor?
    @State private var heroWidth: CGFloat = 0

    private enum LayoutEditor: String, Identifiable { case cards, tiles; var id: String { rawValue } }

    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }
    private var selectedDay: Date {
        let today = Repository.logicalDay(Date())
        return Calendar.current.date(byAdding: .day, value: -offset, to: today) ?? today
    }
    private var selectedDayKey: String {
        if offset == 0, let today = repo.today?.day { return today }
        return Repository.localDayKey(selectedDay)
    }
    private var maxOffset: Int {
        LiquidTodayView.maxDayOffset(earliestDayKey: repo.freshness.earliestDay,
                                     todayKey: Repository.logicalDayKey(Date()))
    }

    var body: some View {
        ScreenScaffold(title: nil, onRefresh: { ble.syncNow(); await repo.refresh() }) {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let data {
                    ActiveWorkoutIndicatorSection()
                    if offset == 0 { SleepProcessSection(sleep: data.latestSleep) }
                    if data.row?.recovery == nil { notes(data) }
                    if offset == 0 { HealthAlertBanner() }
                    ForEach(TodayCard.decode(cardsRaw)) { card($0, data) }
                    CustomizeFooter("Customize Today") { editing = .cards }
                } else {
                    ProgressView().tint(StrandPalette.accent).frame(maxWidth: .infinity, minHeight: 240)
                }
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(daySwipe)
        .liquidSelectionHaptic(trigger: offset)
        .task(id: "\(repo.refreshSeq)-\(offset)-\(repo.hydrationSeq)-\(hydrationEnabled)-\(coachEnabled)-\(dayCycleModeRaw)-\(tilesRaw)") {
            await load()
        }
        .sheet(item: $guide) { section in
            NavigationStack { ScoringGuideView(initialSection: section, onClose: { guide = nil }) }
        }
        .sheet(isPresented: $showRecovery) { recoverySheet }
        .sheet(isPresented: $showCoach) { CoachLauncherSheet() }
        .sheet(item: $editing) { editor in
            switch editor {
            case .cards:
                LayoutEditSheet(title: "Customize Today", items: TodayCard.decode(cardsRaw), all: TodayCard.allCases,
                                defaults: TodayCard.allCases, name: \.title, icon: \.icon) {
                    cardsRaw = TodayCard.encode($0)
                }
            case .tiles:
                LayoutEditSheet(title: "Health monitor", items: HealthTile.decode(tilesRaw), all: HealthTile.choices,
                                defaults: HealthTile.defaults, name: \.title, icon: \.icon) {
                    tilesRaw = HealthTile.encode($0)
                }
            }
        }
    }

    @ViewBuilder private func card(_ card: TodayCard, _ data: TodayData) -> some View {
        switch card {
        case .scores: scores(data)
        case .health: health(data)
        case .heartRate: if offset == 0 { HeartRateRow() }
        case .activities: activities(data)
        case .energy: if offset == 0 && energyCardOn { EnergyCheckInCard() }
        case .cycle: if offset == 0 { MenstrualCycleHomeCard() }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            if offset < maxOffset { arrow("chevron.left", "Previous day") { move(1) } }
            Button { showDayPicker = true } label: {
                Text(verbatim: dayTitle).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Choose a day")
            .popover(isPresented: $showDayPicker) {
                DatePicker("", selection: Binding(get: { selectedDay }, set: {
                    offset = LiquidTodayView.pickedDayOffset(pickedDate: $0, anchorLogicalDay: Repository.logicalDay(Date()))
                    showDayPicker = false
                }), in: ...Repository.logicalDay(Date()), displayedComponents: [.date])
                    .datePickerStyle(.graphical).labelsHidden().tint(StrandPalette.accent)
                    .padding(12).frame(minWidth: 320, minHeight: 360)
                    .liquidPopoverAdaptation()
            }
            if offset > 0 { arrow("chevron.right", "Next day") { move(-1) } }
            Spacer(minLength: 0)
            LiquidBatteryButton()
            Button { router.openMore() } label: {
                ProfileAvatarView(imageData: profile.avatarImageData, size: 36)
                    .frame(width: 44, height: 44).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More")
        }
    }

    private var dayTitle: String {
        let date = selectedDay.formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.activeLocale))
        switch offset {
        case 0: return String(localized: "Today, \(date)")
        case 1: return String(localized: "Yesterday, \(date)")
        default: return selectedDay.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)
            .locale(AppLanguage.activeLocale))
        }
    }

    private func arrow(_ symbol: String, _ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: 36, height: 36)
                .background(StrandPalette.surfaceRaised, in: Circle())
                .overlay(Circle().strokeBorder(StrandPalette.hairline, lineWidth: 1))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    private func move(_ delta: Int) {
        let next = LiquidTodayView.clampedDayOffset(current: offset, delta: delta, maxOffset: maxOffset)
        guard next != offset else { return }
        withAnimation(StrandMotion.interactive) { offset = next }
    }

    private var daySwipe: some Gesture {
        DragGesture(minimumDistance: 24).onEnded { value in
            let dx = value.translation.width
            // A slider or a chart needs its own sideways drag, so only a clear, long swipe changes the day.
            guard abs(dx) > 80, abs(dx) > abs(value.translation.height) * 2, value.startLocation.x > 32 else { return }
            move(TodayView.daySwipeDelta(dx: dx))
        }
    }

    // MARK: Notes above the scores

    @ViewBuilder private func notes(_ data: TodayData) -> some View {
        if data.legacyRRGap {
            ChargeLegacyRRGapNote()
        } else if offset > 0 {
            note("No recovery for this day", "The strap was not worn overnight, or the night is still on the strap.",
                 icon: "moon.zzz", key: nil)
        } else {
            switch data.charge {
            case .carried(_, let caption):
                note("\(caption)", "This is your last scored session. Wear the strap overnight for a fresh score.",
                     icon: "clock.arrow.circlepath", key: caption)
            case .calibrating(let nights):
                note("Building your baseline",
                     "Recovery needs \(Baselines.minNightsSeed) nights. You have \(nights).",
                     icon: "chart.line.uptrend.xyaxis", key: "calibrating")
            case .noData:
                note("Your scores are building", "Wear the strap tonight. Your scores appear after the first synced sleep.",
                     icon: "sparkles", key: "building")
            case .scored: EmptyView()
            }
        }
    }

    @ViewBuilder
    private func note(_ title: LocalizedStringKey, _ message: LocalizedStringKey, icon: String, key: String?) -> some View {
        if key == nil || key != closedNote {
            NoopCard(padding: 16) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: icon).font(.system(size: 18)).foregroundStyle(StrandPalette.textSecondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        Text(message).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if let key {
                        Button { closedNote = key } label: {
                            Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(StrandPalette.textSecondary)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).padding(-12).accessibilityLabel("Dismiss")
                    }
                }
            }
        }
    }

    // MARK: Scores

    private func scores(_ data: TodayData) -> some View {
        let columnWidth = max(0, (heroWidth - 28) / 3)
        let size = min(max((heroWidth - 28) / 3.1, 90), 112, max(columnWidth, 60))
        let strain21 = data.strain.map { UnitFormatter.effortValue($0, scale: .whoop) }
        let band = CoupledView.optimalStrainRange(recovery: data.targetRecovery)
        return NoopCard(padding: 0) {
            VStack(spacing: 10) {
                HStack(alignment: .top, spacing: 14) {
                    column("Recovery", caption: recoveryWord(data), guide: .charge) {
                        Button { showRecovery = true } label: { recoveryRing(data, size: size) }
                    }
                    column("Sleep", caption: sleepWord(data), guide: .rest) {
                        NavigationLink(value: TabRoute.metric(HeroRingMetric.rest)) {
                            ScoreRing(value: data.rest, text: data.rest.map { "\(Int($0.rounded()))" }, fraction: (data.rest ?? 0) / 100,
                                      verdict: Verdict.sleep(data.rest), size: size)
                        }
                    }
                    column("Strain", caption: band.map { String(localized: "Target \($0.lowerBound)–\($0.upperBound)") },
                           guide: .effort) {
                        NavigationLink(value: TabRoute.metric(HeroRingMetric.effort)) {
                            ScoreRing(value: data.strain,
                                      text: data.strain.map { UnitFormatter.effortDisplay($0, scale: effortScale) },
                                      fraction: (data.strain ?? 0) / 100,
                                      verdict: strainVerdict(strain21, recovery: data.targetRecovery), size: size,
                                      target: band.map { Double($0.lowerBound) / 21...Double($0.upperBound) / 21 },
                                      emptyText: data.lastStrain.map { UnitFormatter.effortDisplay($0.value, scale: effortScale) },
                                      emptyNote: data.lastStrain.map { shortDate($0.day) })
                        }
                    }
                }
                .buttonStyle(.plain)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { heroWidth = $0 }
                if offset == 0, let strain21, strain21 < 1 {
                    Text("No cardio load yet. Strain rises when your heart rate stays up.")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 16)
        }
    }

    private func column<Ring: View>(_ title: LocalizedStringKey, caption: String?, guide section: ScoreSection,
                                    @ViewBuilder ring: () -> Ring) -> some View {
        VStack(spacing: 6) {
            ring()
            Button { guide = section } label: {
                VStack(spacing: 2) {
                    HStack(spacing: 4) {
                        Text(title).font(StrandFont.overline).tracking(1).textCase(.uppercase)
                            .lineLimit(1).minimumScaleFactor(0.7)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                    if let caption {
                        Text(verbatim: caption).font(StrandFont.caption).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .foregroundStyle(StrandPalette.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .top).contentShape(Rectangle())
            }
            .accessibilityHint("Explains this score")
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func recoveryRing(_ data: TodayData, size: CGFloat) -> some View {
        let pct = data.charge.pct
        if case .calibrating(let nights) = data.charge {
            ScoreRing(value: nil, text: nil, fraction: 0, verdict: nil, size: size,
                      emptyText: String(localized: "\(nights) of \(Baselines.minNightsSeed)"),
                      emptyNote: String(localized: "nights"))
        } else {
            let carried: Bool = { if case .carried = data.charge { return true } else { return false } }()
            ScoreRing(value: pct, text: pct.map { "\(Int($0.rounded()))" }, fraction: (pct ?? 0) / 100,
                      verdict: Verdict.recovery(pct), size: size)
                .opacity(carried ? 0.8 : 1)
        }
    }

    private func recoveryWord(_ data: TodayData) -> String? {
        if case .calibrating = data.charge { return String(localized: "Calibrating") }
        switch Verdict.recovery(data.row?.recovery) {
        case .good?: return String(localized: "Peak")
        case .watch?: return String(localized: "Balanced")
        case .bad?: return String(localized: "Rest advised")
        case nil: return nil
        }
    }

    private func sleepWord(_ data: TodayData) -> String? {
        guard let rest = data.rest else { return nil }
        if TodayView.restPendingSync(restScore: rest, backfilling: ble.state.backfilling,
                                     historyPendingSync: ble.state.historyPendingSync, isTodaySelected: offset == 0) {
            return String(localized: "Pending sync")
        }
        switch rest {
        case ..<50: return String(localized: "Poor")
        case ..<70: return String(localized: "Fair")
        case ..<85: return String(localized: "Good")
        default: return String(localized: "Optimal")
        }
    }

    @ViewBuilder private var recoverySheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let data, let row = data.recoveryRow, let baselines = repo.chargeBaselines,
                       let shaped = ChargeBreakdownWiring.breakdown(baselines: baselines, row: row, sleepPerfPercent: data.rest) {
                        ChargeBreakdownSection(drivers: shaped.drivers, confidence: shaped.confidence,
                                               skinTempRel: RecoveryScorer.skinTempRelative(deviationC: row.skinTempDevC))
                    } else {
                        Text("What shaped it appears once a night with heart rate variability has been scored.")
                            .font(StrandFont.body).foregroundStyle(StrandPalette.textSecondary)
                    }
                    NavigationLink(value: TabRoute.metric(HeroRingMetric.charge)) {
                        NoopCard(padding: 0) { SettingsLinkLabel("Recovery over time", icon: "chart.xyaxis.line") }
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
            }
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
            .navigationTitle("Recovery")
            .tabRouteDestinations()
            .liquidSheetDoneChrome { showRecovery = false }
        }
    }

    // MARK: Health monitor

    private func health(_ data: TodayData) -> some View {
        let judged = data.tiles.compactMap(\.verdict) + data.vitals
        let normal = judged.filter { $0 == .good }.count
        return NoopCard(padding: 16) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Button { router.openVitals() } label: {
                        HStack(spacing: 4) {
                            Text("Health monitor").font(StrandFont.title2).foregroundStyle(StrandPalette.textPrimary)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(StrandPalette.textTertiary).accessibilityHidden(true)
                        }
                        .frame(minHeight: 48).contentShape(Rectangle())
                    }
                    Spacer(minLength: 0)
                    if !judged.isEmpty {
                        StatePill("\(normal)/\(judged.count) Normal",
                                  tone: normal == judged.count ? .positive : judged.contains(.bad) ? .critical : .warning)
                            .fixedSize()
                    }
                    Button { editing = .tiles } label: {
                        Image(systemName: "slider.horizontal.3").font(.system(size: 16))
                            .foregroundStyle(StrandPalette.textSecondary)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Customize the health monitor")
                }
                .buttonStyle(.plain)
                HealthTileRows(tiles: data.tiles, route: { card in
                    switch card {
                    case .stress: return .stress
                    case .steps: return data.stepsRoute
                    case .stepsAverage30: return .metricSourced(key: "steps", source: MetricCatalog.combinedStepsSource)
                    case .calories: return data.caloriesRoute
                    case .hydration: return .hydration
                    default: return nil
                    }
                }, onOpen: { if $0 == .coach { showCoach = true } })
            }
        }
    }

    // MARK: Activities

    private func activities(_ data: TodayData) -> some View {
        NoopCard(padding: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(offset == 0 ? "Today's activities" : "Activities")
                        .font(StrandFont.title2).foregroundStyle(StrandPalette.textPrimary)
                    Spacer(minLength: 8)
                    NavigationLink(value: TabRoute.workouts) {
                        Text("See all").font(StrandFont.subhead).foregroundStyle(StrandPalette.accent)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                }
                if data.activities.isEmpty {
                    Text("Nothing recorded for this day yet.")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                }
                ForEach(data.activities) { activity in
                    switch activity {
                    case .sleep(let sleep):
                        Button { router.openSleep() } label: { sleepRow(sleep) }
                    case .workout(let row):
                        NavigationLink(value: TabRoute.workout(row)) { workoutRow(row) }
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func sleepRow(_ s: DaySleep) -> some View {
        activityRow(icon: s.isNap ? "zzz" : "moon.fill",
                    title: s.isNap ? String(localized: "Nap") : String(localized: "Sleep"),
                    detail: "\(clock(s.startTs)) - \(clock(s.endTs))",
                    value: hoursMinutesText(s.asleepMin ?? Double(s.endTs - s.startTs) / 60),
                    unit: s.asleepMin == nil ? String(localized: "In bed") : String(localized: "asleep"))
    }

    private func workoutRow(_ w: WorkoutRow) -> some View {
        let parts = ["\(clock(w.startTs)) - \(clock(w.endTs))",
                     hoursMinutesText((w.durationS ?? Double(w.endTs - w.startTs)) / 60),
                     w.energyKcal.map { "\(Int($0.rounded())) kcal" }]
        return activityRow(icon: sportSymbol(w.sport), title: WorkoutSource.displaySport(w.sport),
                           detail: parts.compactMap { $0 }.joined(separator: " · "),
                           value: w.strain.map { UnitFormatter.effortDisplay($0, scale: effortScale) },
                           unit: w.strain == nil ? nil : String(localized: "Strain"))
    }

    private func activityRow(icon: String, title: String, detail: String, value: String?, unit: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(StrandPalette.accent)
                .frame(width: 40, height: 40)
                .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary).lineLimit(1)
                Text(verbatim: detail).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            if let value {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(verbatim: value).font(StrandFont.number(17)).foregroundStyle(StrandPalette.textPrimary)
                    if let unit {
                        Text(verbatim: unit).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                .fixedSize()
            }
        }
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func clock(_ ts: Int) -> String { AppClock.hourMinute(Date(timeIntervalSince1970: TimeInterval(ts))) }

    private func shortDate(_ day: String) -> String { BodyVitalReading.dayLabel(day) }
}

// MARK: - Loading

private extension TodayPage {
    func load() async {
        // Until the first read is done an empty store looks like a new user: "0 of 4 nights", "No data".
        guard repo.loaded else { return }
        let isToday = offset == 0
        let key = selectedDayKey
        let days = repo.days
        let row = isToday ? repo.today ?? days.last(where: { $0.day == key }) : days.last(where: { $0.day == key })
        var next = TodayData(dayKey: key, row: row)

        // Recovery: this day's, or an earlier night's with its date, or how far the baseline is.
        let history = repo.chargeBaselines?.hrvHistory
        let calibration = isToday ? RecoveryScorer.calibrationNights(
            nightlyHrv: history?.values ?? [], dayKeys: history?.dayKeys ?? [], hasRecovery: row?.recovery != nil) : nil
        let prior = TodayView.lastScoredRecoveryDay(days: days, selectedDayKey: key, isToday: isToday,
                                                    todayScored: row?.recovery != nil, isCalibrating: calibration != nil)
        next.charge = .resolve(todayRecovery: row?.recovery, priorScored: prior, calibrationNights: calibration, todayKey: key)
        next.recoveryRow = prior ?? row
        let carried = prior.flatMap { TodayView.isCarryStale(priorDayKey: $0.day, todayKey: key) ? nil : $0.recovery }
        next.targetRecovery = row?.recovery ?? carried
        next.legacyRRGap = await legacyRRGap(row)

        // The day's span: from falling asleep to falling asleep, or midnight to midnight.
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: selectedDay)
        let nextMidnight = calendar.date(byAdding: .day, value: 1, to: midnight) ?? midnight.addingTimeInterval(86_400)
        let onsets = DayCycleMode.persisted(dayCycleModeRaw) == .sleepOnset
            ? await repo.exploreSeries(key: DayCycleIntelligenceIntegration.onsetKey, source: "my-whoop") : []
        let from = onsets.last { $0.day == key }.map { Int($0.value) } ?? Int(midnight.timeIntervalSince1970)
        next.strain = row?.strain
        if isToday {
            let hr = await repo.hrSamples(from: from, to: max(from, Int(Date().timeIntervalSince1970)), limit: 200_000)
            let maxHR = profile.effortHRmax, sex = profile.sex, method = PuffinExperiment.effortMethod
            let restingHR = row?.restingHr.map(Double.init) ?? StrainScorer.defaultRestingHR
            let activities = await repo.storedWorkouts(from: from, to: Int(Date().timeIntervalSince1970))
            let live = await Task.detached(priority: .utility) {
                StrainScorer.dayStrain(hr, activities: activities, maxHR: maxHR, restingHR: restingHR,
                                       method: method, sex: sex)
            }.value
            next.strain = StrainScorer.effectiveEffort(live: live, stored: row?.strain)
            if next.strain == nil, let last = days.last(where: { $0.day < key && $0.strain != nil }), let value = last.strain {
                next.lastStrain = (last.day, value)
            }
        }

        async let restSeries = repo.exploreSeries(key: "sleep_performance", source: "my-whoop")
        async let workoutRows = repo.workoutRows()
        async let sleepRows = repo.allSleepSessions()
        async let habitual = repo.habitualMidsleepSec()
        let rest = await restSeries
        next.rest = TodayView.freshRestScore(todayValue: rest.last { $0.day == key }?.value, lastDay: rest.last?.day,
                                             lastValue: rest.last?.value, isTodaySelected: isToday, todayKey: key)
        next.activities = dayActivities(workouts: await workoutRows, sleeps: await sleepRows,
                                        dayStart: Int(midnight.timeIntervalSince1970),
                                        nextDayStart: Int(nextMidnight.timeIntervalSince1970),
                                        habitualMidsleepSec: await habitual, nightAsleepMin: row?.totalSleepMin)
        await loadTiles(&next, isToday: isToday)

        // Vitals shows these numbers. Here they only feed the "5/6 Normal" count.
        let noon = calendar.date(byAdding: .hour, value: 12, to: midnight) ?? midnight
        next.vitals = BodyVitalSigns.readings(sourceRows: repo.vitalMetricRows.filter { $0.metric.day <= key },
                                              temperatureUnit: .celsius, now: isToday ? Date() : noon)
            .filter { isToday || $0.day == key }.compactMap(\.verdict)

        guard !Task.isCancelled else { return }
        data = next
        if isToday { await MeasuredProfile.sync(profile, repo: repo) }
    }

    func loadTiles(_ next: inout TodayData, isToday: Bool) async {
        let key = next.dayKey, row = next.row
        let apple = await repo.appleDailyRows().filter { $0.day == key }
        let importedSteps = apple.compactMap(\.steps).max(), importedKcal = apple.compactMap(\.activeKcal).max()
        let estimate = await repo.exploreSeries(key: "steps_est", source: "my-whoop").last { $0.day == key }?.value
        next.stepsRoute = MetricCatalog.todayStepsMetric(hasMeasuredSteps: row?.steps != nil,
                                                         hasImportedSteps: importedSteps != nil)
            .map { .metricSourced(key: $0.key, source: $0.source) }
        next.caloriesRoute = MetricCatalog.todayCaloriesMetric(hasImportedKcal: importedKcal != nil,
                                                               hasOnDeviceKcal: row?.activeKcalEst != nil)
            .map { .metricSourced(key: $0.key, source: $0.source) }

        var tiles: [HealthTile] = []
        for card in HealthTile.decode(tilesRaw) {
            // A past day keeps only what was measured that day.
            guard isToday || card == .steps || card == .calories else { continue }
            switch card {
            case .steps:
                let counted = row?.steps ?? importedSteps
                tiles.append(HealthTile(card: card, value: (counted ?? estimate.map { Int($0.rounded()) }).map(Self.grouped),
                                        note: counted == nil && estimate != nil ? String(localized: "Estimated") : nil))
            case .calories:
                tiles.append(HealthTile(card: card, value: (importedKcal ?? row?.activeKcalEst)
                    .map { "\(Self.grouped(Int($0.rounded()))) kcal" }))
            case .stress:
                let days = repo.days, stored = await repo.series(key: "stress", source: "my-whoop")
                let score = await Task.detached(priority: .utility) { StressModel(days: days, stored: stored)?.score }.value
                tiles.append(.stress(score))
            case .stepsAverage30:
                let start = RollingStepsAverage.startDay(ending: key) ?? key
                let points = await repo.resolvedSteps(from: start, to: key).points
                let mean = RollingStepsAverage.calculate(readings: points.map { ($0.day, $0.value) }, ending: key).mean
                tiles.append(HealthTile(card: card, value: mean.map { Self.grouped(Int($0.rounded())) }))
            case .hydration where hydrationEnabled:
                let total = await repo.hydrationTotal(day: Repository.localDayKey(Date())) / 1000
                let goal = Double(repo.hydrationGoalML(profileSex: profile.sex)) / 1000
                tiles.append(HealthTile(card: card, value: String(format: "%.1f / %.1f L", total, goal)))
            case .coach where coachEnabled:
                tiles.append(HealthTile(card: card, value: nil))
            default: break
            }
        }
        next.tiles = tiles
    }

    static func grouped(_ n: Int) -> String { n.formatted(.number.locale(AppLanguage.activeLocale)) }

    /// Whether this night has no recovery because the strap's beat times were in a unit BioLog could not trust yet.
    func legacyRRGap(_ row: DailyMetric?) async -> Bool {
        guard let row, row.recovery == nil, let store = await repo.storeHandle() else { return false }
        let owner = repo.deviceId
        func day(_ ts: Int?) -> String? {
            ts.map { Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0))) }
        }
        return Whoop5RR.legacyUnscorableNight(
            strictWhoop5: (try? await store.isWhoop5RRSource(deviceId: owner)) ?? false, day: row.day,
            firstRecordedDay: day((try? await store.firstRecordedRRTimestamp(deviceId: owner)) ?? nil),
            firstScorableDay: day((try? await store.firstScorableWhoop5RRTimestamp(deviceId: owner)) ?? nil),
            avgHrv: row.avgHrv, totalSleepMin: row.totalSleepMin)
    }
}

// MARK: - Pieces

/// One of the three rings. Without a value it is an empty track with a short text in the middle.
private struct ScoreRing: View {
    let value: Double?
    let text: String?
    let fraction: Double
    let verdict: Verdict?
    let size: CGFloat
    var target: ClosedRange<Double>? = nil
    var emptyText: String? = nil
    var emptyNote: String? = nil

    var body: some View {
        ZStack {
            GlowRing(fraction: value == nil ? 0 : fraction, value: value ?? 0, format: { _ in "" }, color: verdict.fill,
                     diameter: size, lineWidth: size * 0.1, showsLabel: false, targetRange: target)
            VStack(spacing: 0) {
                Text(verbatim: text ?? emptyText ?? String(localized: "No data"))
                    .font(StrandFont.rounded(size * (text != nil ? 0.34 : emptyText != nil ? 0.22 : 0.17)))
                    .foregroundStyle(text == nil ? StrandPalette.textTertiary : StrandPalette.textPrimary)
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                if text == nil, let emptyNote {
                    Text(verbatim: emptyNote).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .padding(.horizontal, size * 0.16)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [text ?? emptyText ?? String(localized: "No data"),
                                            text == nil ? emptyNote : verdict.spoken]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")))
    }
}

/// Live heart rate in one line. Its own view, so a new beat redraws this row and not the page.
private struct HeartRateRow: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var profile: ProfileStore

    var body: some View {
        let bpm = live.connected && live.worn ? (model.bpm ?? live.heartRate).flatMap { $0 > 0 ? $0 : nil } : nil
        NavigationLink(value: TabRoute.fullDayChart) {
            NoopCard(padding: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "heart.fill").font(.system(size: 20))
                        .foregroundStyle(bpm == nil ? StrandPalette.textTertiary : StrandPalette.metricRose)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Heart Rate").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        Text(verbatim: detail(bpm)).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                    Spacer(minLength: 8)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(verbatim: bpm.map(String.init) ?? "—").font(StrandFont.number(22))
                            .foregroundStyle(StrandPalette.textPrimary)
                        Text("bpm").font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(StrandPalette.textTertiary).accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func detail(_ bpm: Int?) -> String {
        if !live.connected { return String(localized: "Not connected") }
        if !live.worn { return String(localized: "Off wrist") }
        guard let bpm else { return String(localized: "Waiting for a reading") }
        return String(localized: "Zone \(profile.hrZoneSet.zoneNumber(forBPM: Double(bpm)))")
    }
}

/// From "End sleep" to the night's result.
private struct SleepProcessSection: View {
    let sleep: DaySleep?
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var router: NavRouter
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var ble: BLEManager
    @EnvironmentObject private var intelligence: IntelligenceEngine
    @AppStorage(SleepTaps.bedKey) private var bedAt = 0
    @AppStorage(SleepTaps.askedKey) private var askedAt = 0
    @AppStorage(SleepTaps.handledKey) private var handledDay = ""

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            let now = Int(context.date.timeIntervalSince1970)
            let lastRead = live.lastSyncedAt.map { Int($0) }
            let step = sleepProcessStep(
                taps: SleepTaps(bedAt: bedAt, askedAt: askedAt, handledDay: handledDay), now: now,
                hour: Calendar.current.component(.hour, from: context.date), today: Repository.localDayKey(context.date),
                sleepEnd: sleep?.endTs, linked: live.connected && live.bonded, reading: live.backfilling,
                // Scoring starts a moment after the last record is in.
                scoring: intelligence.computing || lastRead.map { (0..<20).contains(now - $0) } == true,
                lastReadAt: lastRead)
            if let step { card(step) }
        }
    }

    private func card(_ step: SleepProcessStep) -> some View {
        NoopCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "moon.fill").font(.system(size: 20)).foregroundStyle(StrandPalette.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: title(step)).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        Text(verbatim: detail(step)).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                switch step {
                case .asleep, .ready:
                    NoopButton("End sleep", kind: .primary, fullWidth: true) { endSleep() }
                case .reading, .scoring:
                    ProgressView().progressViewStyle(.linear).tint(StrandPalette.accent)
                case .strapNeeded, .notFound:
                    HStack(spacing: 8) {
                        NoopButton("Dismiss", kind: .secondary, fullWidth: true) { close() }
                        NoopButton("Try again", kind: .primary, fullWidth: true) { ask() }
                    }
                case .done:
                    NoopButton("Show sleep", kind: .primary, fullWidth: true) { close(); router.openSleep() }
                }
            }
        }
    }

    private func title(_ step: SleepProcessStep) -> String {
        switch step {
        case .asleep: return String(localized: "Sleep in progress")
        case .ready: return String(localized: "Good morning")
        case .reading: return String(localized: "Reading your night from the strap")
        case .scoring: return String(localized: "Calculating last night's sleep…")
        case .strapNeeded: return String(localized: "The strap did not answer")
        case .notFound: return String(localized: "Last night's sleep wasn't detected")
        case .done:
            let slept = sleep.map { $0.asleepMin ?? Double($0.endTs - $0.startTs) / 60 } ?? 0
            return String(localized: "You slept \(hoursMinutesText(slept))")
        }
    }

    private func detail(_ step: SleepProcessStep) -> String {
        func clock(_ ts: Int) -> String { AppClock.hourMinute(Date(timeIntervalSince1970: TimeInterval(ts))) }
        switch step {
        case .asleep: return String(localized: "Since \(clock(bedAt))")
        case .ready: return String(localized: "Awake? End your sleep to get last night's result now.")
        case .reading: return String(localized: "Keep your phone close. This can take a few minutes.")
        case .scoring: return String(localized: "Your strap history is in. BioLog is detecting and staging the night now.")
        case .strapNeeded: return String(localized: "Bring your phone close to the strap, then try again.")
        case .notFound:
            return String(localized: "The strap is synced, but no sleep was found in it. You can add one on the Sleep page.")
        case .done: return sleep.map { "\(clock($0.startTs)) - \(clock($0.endTs))" } ?? ""
        }
    }

    private func endSleep() {
        let mark = SleepMark(type: .wake)
        live.append(log: mark.logLine)
        Task {
            guard let store = await repo.storeHandle() else { return }
            _ = try? await store.upsertMetricSeries([mark.metricPoint], deviceId: repo.deviceId)
        }
        ask()
    }

    private func ask() {
        SleepTaps.record(.wake)
        ble.syncNow()
    }

    private func close() {
        bedAt = 0
        askedAt = 0
        handledDay = Repository.localDayKey(Date())
    }
}

/// Pick and order the cards of a page. At least one always stays.
struct LayoutEditSheet<Item: Identifiable & Equatable>: View {
    let title: LocalizedStringKey
    let defaults: [Item]
    let all: [Item]
    let name: (Item) -> String
    let icon: (Item) -> String
    let onSave: ([Item]) -> Void
    @State private var draft: EditableLayoutDraft<Item>
    @Environment(\.dismiss) private var dismiss

    init(title: LocalizedStringKey, items: [Item], all: [Item], defaults: [Item], name: @escaping (Item) -> String,
         icon: @escaping (Item) -> String, onSave: @escaping ([Item]) -> Void) {
        self.title = title; self.defaults = defaults; self.all = all; self.name = name; self.icon = icon
        self.onSave = onSave
        _draft = State(initialValue: EditableLayoutDraft(visible: items, allItems: all))
    }

    var body: some View {
        NavigationStack {
            EditableLayoutList(
                draft: $draft, shownTitle: String(localized: "Shown"), hiddenTitle: String(localized: "Hidden"),
                title: name, subtitle: { _ in nil }, icon: icon, tint: { _ in StrandPalette.accent },
                configurationLabel: { _ in nil }, onConfigure: { _ in },
                onReset: { draft = EditableLayoutDraft(visible: defaults, allItems: all) }
            ) { EmptyView() }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { onSave(draft.visible); dismiss() } }
                }
        }
        .tint(StrandPalette.accent)
    }
}
#endif
