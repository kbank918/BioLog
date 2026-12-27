import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

/// The week in review, Recovery against Strain over time, and every day's Recovery on a calendar.
struct TrendsView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var ble: BLEManager
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.whoop.rawValue
    @State private var range = ChartRange.month
    /// Weeks back from this one: 0 is this week, -1 the last.
    @State private var weekOffset = 0

    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }
    private var today: String { Repository.localDayKey(Date()) }

    var body: some View {
        ScreenScaffold(title: "Trends", onRefresh: { ble.syncNow(); await repo.refresh() }, lazy: true) {
            if repo.days.isEmpty {
                ComingSoon(what: repo.loaded
                           ? "Trends need history to draw. Import your WHOOP export in Data Sources to see weeks, months and years instantly."
                           : "Loading your history…")
            } else {
                VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
                    week
                    scores
                    VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                        SectionHeader("Recovery", overline: "Calendar")
                        calendar
                    }
                }
            }
        }
    }

    // MARK: The week

    /// The furthest week back that has data.
    private var oldestWeek: Int {
        guard let first = repo.days.first?.day, let oldest = WeeklyDigestEngine.mondayOfWeek(containing: first),
              var monday = WeeklyDigestEngine.mondayOfWeek(containing: today) else { return 0 }
        var offset = 0
        while monday > oldest, offset > -520 {
            monday = WeeklyDigestEngine.addDays(monday, -7)
            offset -= 1
        }
        return offset
    }

    @ViewBuilder private var week: some View {
        let anchor = WeeklyDigestEngine.addDays(today, weekOffset * 7)
        let digest = WeeklyDigestSource.digest(from: repo.days, anchorDay: anchor)
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                Color.clear.frame(width: 44, height: 44)
                weekButton("chevron.left", "Previous week", isEnabled: weekOffset > oldestWeek) { weekOffset -= 1 }
                Text(weekTitle).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                    .frame(maxWidth: .infinity)
                weekButton("chevron.right", "Next week", isEnabled: weekOffset < 0) { weekOffset += 1 }
                if digest.isEmpty {
                    Color.clear.frame(width: 44, height: 44)
                } else {
                    weekButton("square.and.arrow.up", "Share recap", isEnabled: true) { share(digest, anchor) }
                }
            }
            if digest.isEmpty {
                DataPendingNote(title: "No readings this week",
                                message: "Step to another week with the arrows above to see its review.")
            } else {
                NoopCard { WeeklyDigestContent(digest: digest, compact: true) }
            }
        }
    }

    private var weekTitle: String {
        switch weekOffset {
        case 0: return String(localized: "This week")
        case -1: return String(localized: "Last week")
        default: return String(localized: "\(-weekOffset) weeks ago")
        }
    }

    private func weekButton(_ icon: String, _ label: LocalizedStringKey, isEnabled: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(StrandFont.headline)
                .foregroundStyle(isEnabled ? StrandPalette.accent : StrandPalette.textTertiary)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle())
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }

    private func share(_ digest: WeeklyDigest, _ day: String) {
        let page = NoopCard { WeeklyDigestContent(digest: digest, compact: true) }
            .frame(width: 380).padding(24)
            .background(StrandPalette.surfaceBase)
            .environment(\.colorScheme, colorScheme)
        TrendsReportRenderer.exportPNG(page: page, suggestedName: "biolog-recap-\(day).png")
    }

    // MARK: The two scores

    @ViewBuilder private var scores: some View {
        // Without a recent Recovery the chart ends at the newest one there is, and says so.
        let recoveries = repo.days.filter { $0.recovery != nil }.map(\.day)
        let recent = recoveries.contains { $0 >= range.start(today) }
        let latest = recent ? today : recoveries.last ?? today
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SegmentedPillControl(ChartRange.allCases, selection: $range, fillsAvailableWidth: true) { $0.label }
            if latest != today {
                let from = range.start(latest)
                Text("\(recoveries.filter { $0 >= from }.count) readings · nothing recent, ends \(ChartRange.day.axisLabel(latest))")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.statusWarning)
            }
            ScoreLinesCard(slots: ScoreSlot.slots(range, latest: latest, days: repo.days),
                           range: range, effortScale: effortScale)
        }
    }

    // MARK: The calendar

    private var calendar: some View {
        let byDay = Dictionary(repo.days.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
        return MonthCalendar(marks: byDay.mapValues { d in
            DayMark(text: d.recovery.map { "\(Int($0.rounded()))%" } ?? "–",
                    color: d.recovery.map(StrandPalette.recoveryColor) ?? StrandPalette.textTertiary)
        }) { day in
            if let d = byDay[day] { dayCard(d) }
        }
    }

    private func dayCard(_ d: DailyMetric) -> some View {
        NoopCard(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(LabBookFormat.localMidnight(d.day)?.formatted(.dateTime.weekday().day().month()) ?? d.day)
                        .font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                    Spacer()
                    if repo.importedSleep[d.day] != nil {
                        SourceBadge("Whoop", tint: StrandPalette.accent)
                    } else {
                        SourceBadge(repo.activeDeviceIsOura ? "Oura" : "On-device", tint: StrandPalette.chargeColor)
                    }
                }
                HStack(spacing: 0) {
                    dayValue("Recovery", d.recovery.map { "\(Int($0.rounded()))%" }, Verdict.recovery(d.recovery).ink)
                    dayValue("Strain", d.strain.map { UnitFormatter.effortDisplay($0, scale: effortScale) }, StrandPalette.effortColor)
                    dayValue("Sleep", d.totalSleepMin.map(sleepDurationText), StrandPalette.restColor)
                }
                if let strain = d.strain { SleepBar(fraction: strain / 100, color: StrandPalette.effortColor, height: 6) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func dayValue(_ label: LocalizedStringKey, _ value: String?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).textCase(.uppercase).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            Text(value ?? "—").font(StrandFont.number(19))
                .foregroundStyle(value == nil ? StrandPalette.textSecondary : color)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if DEBUG
@MainActor
private func previewRepo() -> Repository {
    let repo = Repository(deviceId: "preview")
    let cal = Calendar(identifier: .gregorian)
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.timeZone = TimeZone(identifier: "UTC")
    fmt.dateFormat = "yyyy-MM-dd"
    let today = Date()
    var seeded: [DailyMetric] = []
    let span = 365 * 3
    for i in stride(from: span - 1, through: 0, by: -1) {
        guard let d = cal.date(byAdding: .day, value: -i, to: today) else { continue }
        let phase = Double(span - 1 - i)
        let rec = 55 + 28 * sin(phase / 11.0) + Double((Int(phase) * 31) % 17) - 8
        let hrv = 58 + 16 * sin(phase / 9.0) + Double((Int(phase) * 13) % 11) - 5
        let rhr = 52 + 4 * sin(phase / 7.0) + Double((Int(phase) * 7) % 5) - 2
        let strain = 9 + 6 * sin(phase / 5.0 + 1.2) + Double((Int(phase) * 5) % 4) - 2
        let gap = Int(phase) % 23 == 0
        seeded.append(DailyMetric(
            day: fmt.string(from: d),
            totalSleepMin: 420, efficiency: 0.9, deepMin: 90, remMin: 110, lightMin: 200,
            disturbances: 6, restingHr: gap ? nil : Int(rhr.rounded()),
            avgHrv: gap ? nil : max(15, hrv), recovery: gap ? nil : max(2, min(99, rec)),
            strain: gap ? nil : max(0, min(21, strain)), exerciseCount: 1
        ))
    }
    repo.days = seeded
    repo.loaded = true
    return repo
}

#Preview("Trends") {
    TrendsView()
        .environmentObject(previewRepo())
        .environmentObject(LiveState())
        .environmentObject(AppModel().ble)
        .frame(width: 960, height: 960)
        .preferredColorScheme(.dark)
}
#endif
