import SwiftUI
import Foundation
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - Explore (Metric Explorer + Detail)
//
// The catalog-driven "Explore" surface. The root is a grouped list — one
// SectionHeader per MetricCatalog.category, then a row per metric — pushing a
// MetricDetailView: one card with the newest reading and its trend, then a month calendar.
//
// A series may be sampled weekly (weight, body fat), so a chart's window ends at the
// newest reading, not at "now": a stale series still shows, with its "as of" day.

// yyyy-MM-dd → Date, fixed UTC / en_US_POSIX (per task spec).
private let strandDayParser: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "UTC")
    f.dateFormat = "yyyy-MM-dd"
    return f
}()

private func parseDay(_ day: String) -> Date? { strandDayParser.date(from: day) }

/// Localized long date for the hero "as of" line, with a fixed calendar-day time zone.
private func longDate(_ d: Date) -> String {
    let f = DateFormatter()
    f.locale = AppLanguage.activeLocale
    f.timeZone = TimeZone(identifier: "UTC")
    f.dateFormat = "d MMM yyyy"
    return f.string(from: d)
}

/// The category accent (colour communicates category only — never decoration).
private func metricAccent(_ m: MetricDescriptor) -> Color {
    switch m.key {
    case "recovery", "sleep_performance", "hours_vs_needed_pct", "sleep_consistency",
         "restorative_pct", "restorative_min", "sleep_efficiency", "sleep_total_min",
         "sleep_deep_min", "sleep_rem_min":
        return StrandPalette.accent
    case "strain", "hr_zones45_min", "hr_zones_all_min", "strength_min", "hr_zones13_min":
        return StrandPalette.strainColor(14)              // mid-strain hue
    case "hrv", "vo2max", "lean_mass":
        return StrandPalette.metricPurple
    case "rhr", "stress", "sleep_debt_min", "body_fat", "max_hr":
        return StrandPalette.metricRose
    case "spo2", "steps":
        return StrandPalette.metricCyan
    case "energy_kcal", "active_kcal":
        return StrandPalette.metricAmber
    default:
        switch m.source {
        case "apple-health": return StrandPalette.metricCyan
        case "xiaomi-band":  return StrandPalette.metricAmber
        default:             return StrandPalette.textPrimary
        }
    }
}

// MARK: - Range

/// The W/2W/3W/M/3M/6M/1Y/ALL window, driving the single SegmentedPillControl.
enum ExploreRange: Int, CaseIterable, Identifiable, Hashable {
    case week = 7, twoWeeks = 14, threeWeeks = 21, month = 30, quarter = 90, half = 180, year = 365, all = 0
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .twoWeeks: return String(localized: "2W"); case .threeWeeks: return String(localized: "3W")
        case .week: return String(localized: "W"); case .month: return String(localized: "M"); case .quarter: return String(localized: "3M")
        case .half: return String(localized: "6M"); case .year: return String(localized: "1Y"); case .all: return String(localized: "ALL")
        }
    }
    var name: String {
        switch self {
        case .twoWeeks: return String(localized: "2 weeks"); case .threeWeeks: return String(localized: "3 weeks")
        case .week: return String(localized: "week"); case .month: return String(localized: "month"); case .quarter: return String(localized: "quarter")
        case .half: return String(localized: "6 months"); case .year: return String(localized: "year"); case .all: return String(localized: "all time")
        }
    }
    /// Trailing days the window spans (nil = everything).
    var days: Int? { self == .all ? nil : rawValue }

    /// This range plus every LARGER range, ascending — the auto-expand search order
    /// when the selected window holds zero points. ALW always terminates the chain.
    var widening: [ExploreRange] {
        let order: [ExploreRange] = [.week, .month, .quarter, .half, .year, .all]
        guard let i = order.firstIndex(of: self) else { return [.all] }
        return Array(order[i...])
    }
}

/// Steps are always bars: one per day, or the average day of each week or month.
enum MetricDetailSteps {
    enum Resolution: Equatable {
        case daily
        case weekly
        case monthly
    }

    struct Presentation {
        let buckets: [StepsDetailBucket]
        let resolution: Resolution

        var series: [(day: String, value: Double)] {
            buckets.map { (day: $0.displayDay, value: Double($0.mean)) }
        }

        var accessibilitySummary: String {
            guard let latest = buckets.last else { return String(localized: "Steps chart, no data") }
            let noun = buckets.count == 1 ? String(localized: "bar") : String(localized: "bars")
            let period = MetricDetailSteps.periodLabel(day: latest.displayDay, resolution: resolution)
            switch resolution {
            case .daily:
                return String(localized: "Steps chart, \(buckets.count) daily \(noun), latest \(latest.mean) steps, \(period)")
            case .weekly:
                return String(localized: "Steps chart, \(buckets.count) weekly \(noun), latest \(latest.mean) average steps per observed day, \(period)")
            case .monthly:
                return String(localized: "Steps chart, \(buckets.count) monthly \(noun), latest \(latest.mean) average steps per observed day, \(period)")
            }
        }
    }

    static func isMetric(_ metricKey: String) -> Bool {
        metricKey == "steps" || metricKey == "steps_est"
    }

    static func resolution(for range: ChartRange) -> Resolution {
        switch range {
        case .hours, .day, .month: return .daily
        case .week: return .weekly
        case .year: return .monthly
        }
    }

    static func presentation(readings: [(day: String, value: Double)], range: ChartRange) -> Presentation {
        let bars = resolution(for: range)
        let shared: StepsDetailRange
        switch bars {
        case .daily: shared = .month
        case .weekly: shared = .threeMonths
        case .monthly: shared = .year
        }
        // Windowed here, so the shared projector only makes the daily, weekly or monthly bars.
        let buckets = StepsDetailDensity.project(
            readings: range.window(readings).map { StepsDetailReading(day: $0.day, value: $0.value) }, range: shared)
        return Presentation(buckets: buckets, resolution: bars)
    }

    static func showsBars(metricKey: String, preferredStyleRaw: String) -> Bool {
        isMetric(metricKey) || TrendChartStyle(rawValue: preferredStyleRaw) == .bar
    }

    static func periodLabel(day: String, resolution: Resolution) -> String {
        guard let date = parseDay(day) else { return day }
        switch resolution {
        case .daily:
            return String(localized: "as of \(longDate(date))")
        case .weekly:
            return String(localized: "week of \(longDate(date))")
        case .monthly:
            let formatter = DateFormatter()
            formatter.locale = AppLanguage.activeLocale
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "MMMM yyyy"
            return formatter.string(from: date)
        }
    }

    static func valueLabel(_ value: Double, resolution: Resolution) -> String {
        let formatted = value.formatted(.number.locale(AppLanguage.activeLocale).precision(.fractionLength(0)))
        switch resolution {
        case .daily:
            return String(localized: "\(formatted) steps")
        case .weekly, .monthly:
            return String(localized: "\(formatted) average steps per observed day")
        }
    }
}

// MARK: - Readings table projection (task #8)

/// One windowed reading behind a vital's detail chart: its day ("YYYY-MM-DD"), the value, and the RAW
/// source id it came from (a strap id, the "-noop" computed sibling, "apple-health", or "health-connect").
/// The readings TABLE and the "N readings" caption both derive from this ONE windowed list, so they can
/// never disagree; the raw source maps to a human label via `TodayView.provenanceDisplayLabel` — the SAME
/// resolver Today uses, so no source vocabulary is invented. Swift twin of Android's `VitalReading`.
struct VitalReading: Equatable {
    let day: String
    let value: Double
    let source: String
}

/// Attribute the skin-temperature column the explorer actually displays. An absolute from
/// `skinTempC` takes precedence over an imported absolute in `skinTempDevC`, even when the
/// latter's source has higher row priority. Within one column, imported wins over computed.
func skinTempSourceByDay(_ rows: [SourcedDailyMetric], leadsAbsolute: Bool) -> [String: String] {
    var sources: [String: String] = [:]
    let priority: [DailyMetricSource] = [.whoopImport, .noopComputed, .localCache]
    let columns = leadsAbsolute ? [0, 1] : [1]
    for column in columns {
        for source in priority {
            for row in rows where row.source == source && sources[row.metric.day] == nil {
                let value: Double?
                if column == 0 {
                    value = row.metric.skinTempC
                } else if leadsAbsolute {
                    value = row.metric.skinTempDevC.flatMap { VitalBands.isAbsoluteSkinTemp($0) ? $0 : nil }
                } else {
                    value = row.metric.skinTempDevC.flatMap { !VitalBands.isAbsoluteSkinTemp($0) ? $0 : nil }
                }
                guard value != nil else { continue }
                switch source {
                case .whoopImport:  sources[row.metric.day] = FusionSource.whoopImport.rawValue
                case .noopComputed: sources[row.metric.day] = FusionSource.noopComputed.rawValue
                case .localCache:   sources[row.metric.day] = FusionSource.localCache.rawValue
                case .appleHealth:  break // Skin-temperature series never includes Apple Health.
                }
            }
        }
    }
    return sources
}

let vo2MaxAttributionPrefix = "vo2max-estimator:"

/// #103/queue-11a follow-up: a display-source token for a `spo2` reading that came from the
/// `spo2_candidate` fallback (WHOOP `spo2_candidate_82` or Oura ceiling@100 `0x6F`, device-conditional)
/// rather than a calibrated `spo2Pct` import. Every OTHER surface that shows this fallback (Today's Key
/// Metrics tile, `VitalSignsSummary`, `LiquidTodayView`) already labels it "strap estimate (unverified)"
/// — this Explorer/"Your Cards" drill-down had no candidate fallback at all until now (found 2026-08-24:
/// an Oura-only or WHOOP-4.0-only install with the toggle ON saw nothing here past the last calibrated
/// import, even though the Key Metrics tile right next to it showed a real number). Same
/// prefix-token idiom as `vo2MaxAttributionSource` just below, so the existing readings-table plumbing
/// needs no new machinery — only `TodayView.provenanceDisplayLabel` gains one more case.
let spo2CandidateAttributionSource = "spo2-candidate-estimate"

/// A display-source token that keeps the existing readings-table plumbing while naming the estimator.
/// `nil` is deliberately preserved as `unknown`; a legacy point must never inherit today's profile method.
func vo2MaxAttributionSource(_ estimator: Vo2MaxEstimator?) -> String {
    vo2MaxAttributionPrefix + (estimator?.rawValue ?? "unknown")
}

/// Will the chart show a visible break in this VO₂max trend?
///
/// Derived from `vo2MaxTrendSegmentIds` rather than recomputed, so the caption and the segmentation can
/// never disagree. A GAP IN DAYS under one estimator is still a single segment and draws no break, so it
/// correctly gets no caption: a break means the readings were not produced alike, not that the data
/// paused. Named for the BREAK: an untagged legacy reading resolves to "...estimator:unknown", so an
/// unknown -> Nes transition splits the line while the method itself may never have changed.
/// Kotlin twin `vo2MaxTrendHasBreak`.
func vo2MaxTrendHasBreak(days: [String], sourceByDay: [String: String]) -> Bool {
    Set(vo2MaxTrendSegmentIds(days: days, sourceByDay: sourceByDay)).count > 1
}

/// Sequential segment ids for the VO₂max trend. The counter matters when a user changes Nes → Uth → Nes:
/// using the method name alone would reconnect the two non-adjacent Nes runs across the Uth interval.
func vo2MaxTrendSegmentIds(days: [String], sourceByDay: [String: String]) -> [String] {
    var previous: String?
    var group = -1
    return days.map { day in
        let source = sourceByDay[day] ?? vo2MaxAttributionSource(nil)
        if source != previous { group += 1; previous = source }
        return "\(group):\(source)"
    }
}

func vo2MaxEstimatorDisplayName(_ estimator: Vo2MaxEstimator?) -> String {
    switch estimator {
    case .nes: return "Nes 2011"
    case .uth: return "Uth 2004"
    case .jurca: return "Jurca 2005"
    case .run: return String(localized: "Your runs")
    case nil:  return String(localized: "Unknown")
    }
}

/// One row of a vital detail's readings table: the reading's day (localized), its formatted value with
/// unit, and a human source label. Plain strings so the view is a thin renderer and the projection stays
/// unit-testable. Swift twin of Android's `VitalReadingRow`.
struct VitalReadingRow: Equatable {
    let time: String
    let value: String
    let source: String
}

/// Project a vital's windowed `readings` into table rows, NEWEST FIRST — the same list (so the same count)
/// the "N readings" caption shows, guaranteeing the two never drift. Each row pairs the reading's DAY
/// (these vital series carry one aggregated reading per night, so a row's "time" is its localized calendar
/// date; the date always shows since a charted window spans 2+ days) with the model's own `format`ted
/// value + `unit` and the source label from `TodayView.provenanceDisplayLabel` (a strap id → "Whoop", its
/// "-noop" sibling → "On-device", "apple-health" → "Apple Health", "health-connect" → "Health Connect").
/// `strapDeviceId` is the active strap id the resolver needs. Byte-identical projection to Android's
/// `vitalReadingRows`.
func vitalReadingRows(readings: [VitalReading], unit: String, strapDeviceId: String,
                      now: Date = Date(), format: (Double) -> String) -> [VitalReadingRow] {
    readings.reversed().map { reading in
        let value = format(reading.value)
        return VitalReadingRow(
            time: vitalReadingDateLabel(reading.day, now: now),
            value: unit.isEmpty ? value : "\(value) \(unit)",
            source: TodayView.provenanceDisplayLabel(rawSource: reading.source, deviceId: strapDeviceId)
        )
    }
}

/// Include the weekday so recovery readings can be matched to training days. UTC-fixed and localized;
/// Today/Yesterday remain visible beside the date. Swift twin of Android's `vitalReadingDateLabel`.
func vitalReadingDateLabel(_ day: String, now: Date = Date(), locale: Locale = AppLanguage.activeLocale) -> String {
    guard let date = parseDay(day) else { return day }
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "EEE d MMM"
    let dated = formatter.string(from: date)
    formatter.dateFormat = "EEE"
    let weekday = formatter.string(from: date)
    if cal.isDate(date, inSameDayAs: now) { return "\(String(localized: "Today")) · \(weekday)" }
    if let yesterday = cal.date(byAdding: .day, value: -1, to: now),
       cal.isDate(date, inSameDayAs: yesterday) { return "\(String(localized: "Yesterday")) · \(weekday)" }
    return dated
}

// MARK: - Skin-temp explorer notes (#1847 / #1848)

/// Whether the skin-temp explorer must explain that it fell back to deviations despite the
/// user's Settings choice asking for temperatures. Twin of Android's `shouldExplainSkinTempFallback`.
///
/// True only when the user asked for absolute, the screen is NOT leading with absolutes, and NO
/// night in the window carries one — so the fallback is total, not partial. A window with one
/// stored temperature and twenty deltas still leads with temperatures (the #1850 window-wide rule),
/// so this note stays silent there; it fires only when the setting genuinely cannot be honoured.
func shouldExplainSkinTempFallback(prefer: SkinTempDisplay.Kind, leadsAbsolute: Bool,
                                   anyAbsoluteInWindow: Bool) -> Bool {
    prefer == .absolute && !leadsAbsolute && !anyAbsoluteInWindow
}

/// Whether the skin-temp explorer must explain that deviation-only nights were dropped from the
/// series when leading with absolutes. Twin of Android's `shouldExplainShortenedSkinTempSeries`.
///
/// True ONLY when leading with the absolute — the deviation-led branch also drops rows (calibrating
/// nights that have only an absolute, and the #622 bimodal partition), but those are the OPPOSITE
/// kind, so this note's sentence would be precisely backwards there. True only when rows were
/// actually dropped, so a complete series stays silent.
func shouldExplainShortenedSkinTempSeries(leadsAbsolute: Bool, shownReadings: Int,
                                          rowsWithEitherNumber: Int) -> Bool {
    leadsAbsolute && shownReadings < rowsWithEitherNumber
}

// MARK: - Root: categorized list

/// The "Explore" picker — categories as sections, metrics as rows, each pushing a
/// MetricDetailView. A faint trailing "•" marks metrics whose series is empty.
struct MetricExplorerView: View {
    @EnvironmentObject var repo: Repository
    /// metric.id → whether its series is empty. Filled INCREMENTALLY by `probeEmptiness()`; a metric
    /// absent from the map simply has no empty-dot yet (rows never wait on it — see `MetricRow`).
    @State private var emptyByID: [String: Bool] = [:]
    @State private var probedRefreshSeq: Int?
    /// True while the empty-dot probe is still running its first pass. Drives a small inline progress
    /// hint in the header, never gating the rows: the catalog is static, so every row's label/icon/unit
    /// must paint immediately even before any series read returns (#199).
    @State private var probing = true

    var body: some View {
        #if os(macOS)
        // macOS: Explore is a standalone detail pane, so it owns its NavigationStack.
        NavigationStack { exploreScaffold }
            .task(id: repo.refreshSeq) { await probeEmptiness(refreshSeq: repo.refreshSeq) }
        #else
        // iOS: Explore is pushed INSIDE the More tab's NavigationStack. A nested NavigationStack made
        // tapping a metric bounce straight back to the More list (#199) — so use the ambient stack; the
        // rows push their detail with a direct closure-based NavigationLink (#38).
        exploreScaffold
            .task(id: repo.refreshSeq) { await probeEmptiness(refreshSeq: repo.refreshSeq) }
        #endif
    }

    private var exploreScaffold: some View {
        // PERF (scroll): lazy column. Unlike most screens, Explore's content is a flat list of sibling
        // sections (the probe hint, the Deep Timeline row, then a long per-category ForEach of metric
        // cards), so LazyVStack genuinely builds the off-screen category cards on demand. No
        // `staggeredAppear` here and identical column alignment/spacing (20) + per-child bottom padding,
        // so the layout is byte-identical to the eager VStack.
        ScreenScaffold(title: "Explore", subtitle: "Every reading BioLog keeps, grouped by type. Tap one to see its history in detail.",
                       onRefresh: { await repo.refresh() }, lazy: true,
                       topBackground: liquidScaffoldSky()) {
            // A quiet, non-blocking hint while the empty-dot probe runs its first pass. The rows below
            // render in full immediately regardless — this only reassures during the scan, and never
            // leaves the screen reading as a bare/empty list before the probe lands (#199).
            if probing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Scanning your data…")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // The headline tap-through (#575): a full-day, full-resolution, zoomable timeline. Sits above
            // the per-metric catalog because it's a different kind of view — every second of one day rather
            // than one number per day. Closure-based NavigationLink, matching the metric rows below (#38/#199).
            NavigationLink {
                FullDayChartView()
            } label: {
                deepTimelineRow
            }
            // Liquid press language: the settle-inward LiquidPressStyle (the same physical response the
            // Today / batch-1 cards use), replacing the classic StrandPressableButtonStyle.
            .buttonStyle(LiquidPressStyle())
            #if os(iOS)
            .simultaneousGesture(TapGesture().onEnded { StrandHaptic.selection.play() })
            #endif
            .padding(.bottom, NoopMetrics.sectionGap - 20)

            ForEach(MetricCatalog.categories, id: \.self) { category in
                let metrics = MetricCatalog.inCategory(category)
                if !metrics.isEmpty {
                    VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                        // Localized at the render site only; `category` itself stays the raw
                        // English identifier that `inCategory` filters on.
                        SectionHeader("\(MetricCatalog.categoryDisplayName(category))", overline: "Category",
                                      trailing: "\(metrics.count)")
                        NoopCard(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(Array(metrics.enumerated()), id: \.element.id) { idx, metric in
                                    // Push the detail directly (closure-based), like every other More-tab
                                    // screen. The old value + .navigationDestination(for:) pairing resolved
                                    // against TWO registered destinations and double-pushed — the detail
                                    // flashed then popped straight back (#38).
                                    NavigationLink {
                                        MetricDetailView(metric: metric)
                                    } label: {
                                        MetricRow(metric: metric,
                                                  isEmpty: emptyByID[metric.id] ?? false)
                                    }
                                    // Full-row press-down feedback in the liquid language — the settle-inward
                                    // LiquidPressStyle (a transform, so it works edge-to-edge with dividers
                                    // between, no corner radius to match). Matches Today's tappable rows.
                                    .buttonStyle(LiquidPressStyle())
                                    #if os(iOS)
                                    // Light selection tick on tap; the simultaneousGesture leaves the
                                    // NavigationLink push intact.
                                    .simultaneousGesture(TapGesture().onEnded {
                                        StrandHaptic.selection.play()
                                    })
                                    #endif
                                    if idx < metrics.count - 1 {
                                        Divider().overlay(StrandPalette.hairline)
                                            .padding(.leading, 56)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.bottom, NoopMetrics.sectionGap - 20)
                }
            }
        }
        // Rows push MetricDetailView directly (closure-based NavigationLink above) — no value/destination
        // pairing, which is what double-pushed (#38). Nothing else registers a MetricDescriptor destination.
    }

    /// The hero entry that opens the Deep Timeline (#575). A full-bleed card, not a list row, so it reads
    /// as the headline above the per-metric catalog.
    private var deepTimelineRow: some View {
        NoopCard {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(StrandPalette.metricRose.opacity(0.16))
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(StrandPalette.metricRose)
                }
                .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Deep Timeline")
                        .font(StrandFont.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text("Every second of your day, zoomable.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Deep Timeline, every second of your day, zoomable")
        .accessibilityAddTraits(.isButton)
    }

    /// One lightweight pass to learn which metrics have no series, so rows can flag them with the
    /// faint trailing dot. Failures default to "has data" (no dot).
    ///
    /// #199 originally fixed this by publishing PER METRIC rather than in one final batch, because the
    /// sweep ran ~60 sequential `exploreSeries` reads — each hopping back to the @MainActor Repository —
    /// and the freshly-pushed list painted blank until it finished. That made the symptom bearable
    /// without addressing the cost: the sweep still read sixty full histories, built sixty dictionaries
    /// and sorted them, only to keep sixty booleans.
    ///
    /// `Repository.nonEmptyMetricIDs` asks the cheap question instead — one DISTINCT-key query per
    /// source plus one in-memory pass — so the whole probe is now a single await. The per-metric
    /// publishing and the `Task.yield()` are gone with it: there is no longer a long sweep to interleave
    /// with layout, and one assignment publishes the lot. Rows still render their label / icon / unit
    /// without waiting on this — the map only ever ADDS a trailing dot.
    private func probeEmptiness(refreshSeq: Int) async {
        guard probedRefreshSeq != refreshSeq || emptyByID.isEmpty else { probing = false; return }
        probedRefreshSeq = refreshSeq
        probing = true
        let nonEmpty = await repo.nonEmptyMetricIDs(MetricCatalog.all)
        guard !Task.isCancelled else { return }
        emptyByID = Dictionary(uniqueKeysWithValues: MetricCatalog.all.map { ($0.id, !nonEmpty.contains($0.id)) })
        probing = false
    }
}

// MARK: - One catalog row

private struct MetricRow: View {
    let metric: MetricDescriptor
    let isEmpty: Bool

    // Trailing unit chip follows the Imperial/Metric preference (kg→lb, °C→°F) and the Effort scale
    // (/100→/21, #268).
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.whoop.rawValue
    private var unitLabel: String {
        let system = UnitSystem(rawValue: unitSystemRaw) ?? .metric
        let temp = UnitPrefs.resolveTemperature(system: system, override: temperatureRaw)
        let effort = UnitPrefs.resolveEffortScale(effortScaleRaw)
        return metric.displayUnit(system: system, temperature: temp, effortScale: effort)
    }

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(StrandPalette.surfaceInset)
                Image(systemName: metric.icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(metricAccent(metric))
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 1) {
                Text(metric.title)
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(metric.sourceLabel)
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
            }

            Spacer(minLength: 8)

            if !unitLabel.isEmpty {
                Text(unitLabel)
                    .font(StrandFont.captionNumber)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            // Faint trailing dot ONLY when this metric has no series at all.
            if isEmpty {
                Text("•")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary.opacity(0.5))
                    .accessibilityLabel("No data")
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(StrandPalette.textTertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        // Whole-string key per variant (never a concatenated localized tail on an a11y label).
        .accessibilityLabel(isEmpty
            ? "\(metric.title), \(unitLabel.isEmpty ? MetricCatalog.categoryDisplayName(metric.category) : unitLabel), no data"
            : "\(metric.title), \(unitLabel.isEmpty ? MetricCatalog.categoryDisplayName(metric.category) : unitLabel)")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - One metric's page

/// The newest reading, its trend over the chosen scope, and every recorded day in a month calendar.
struct MetricDetailView: View {
    let metric: MetricDescriptor
    @EnvironmentObject var repo: Repository
    // Display only: what is stored and plotted never changes with these.
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.whoop.rawValue
    @AppStorage(UnitPrefs.trendChartStyleKey) private var trendChartStyleRaw = TrendChartStyle.line.rawValue
    /// #1846/#1848: which skin-temp number the page leads with: a temperature (the default) or the move
    /// from the baseline. Same key as Today, Vitals and Settings.
    @AppStorage(UnitPrefs.skinTempDisplayKey) private var skinTempDisplayRaw = ""

    @State private var range: ChartRange = .month
    /// Every reading there is, oldest first.
    @State private var series: [(day: String, value: Double)] = []
    /// Where each day's value came from, for the picked day under the calendar.
    @State private var sourceByDay: [String: String] = [:]
    /// The last 24 hours of heart rate, read for the resting-heart-rate page only.
    @State private var hours: [HRBucket] = []
    @State private var loaded = false
    /// #1847/#1848: why the page shows the baseline difference, or left some nights out.
    @State private var skinTempNote: String?

    private var unitSystem: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }
    private var temperatureUnit: TemperatureUnit {
        UnitPrefs.resolveTemperature(system: unitSystem, override: temperatureRaw)
    }
    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }
    private var skinTempPreferred: SkinTempDisplay.Kind {
        SkinTempDisplay.Kind(rawValue: skinTempDisplayRaw) ?? .absolute
    }
    private var isSteps: Bool { MetricDetailSteps.isMetric(metric.key) }

    private func fmt(_ v: Double) -> String {
        if isSteps { return MetricDetailSteps.valueLabel(v, resolution: .daily) }
        return metric.format(v, system: unitSystem, temperature: temperatureUnit, effortScale: effortScale)
    }

    // MARK: What the chart draws

    private func points(_ range: ChartRange) -> [(day: String, value: Double)] {
        if isSteps { return MetricDetailSteps.presentation(readings: series, range: range).series }
        let recent = range.window(series)
        // An average over two VO₂max methods would hide where the method changed.
        return metric.key == "vo2max_est" ? recent : range.averaged(recent)
    }

    private func isUnlocked(_ range: ChartRange) -> Bool {
        range == .hours ? hours.count >= 2 : points(range).count >= (isSteps ? 1 : 2)
    }

    /// The person's own usual value, drawn only once the baseline engine trusts it: the calibration and
    /// staleness gates stay in one place. HRV and resting heart rate only; the other metrics have none.
    private var personalBaseline: Double? {
        let cfg: MetricCfg
        switch metric.key {
        case "hrv": cfg = Baselines.hrvCfg
        case "rhr": cfg = Baselines.restingHRCfg
        default: return nil
        }
        let state = Baselines.foldHistory(series.map { $0.value }, cfg: cfg)
        return state.trusted ? state.baseline : nil
    }

    private func padded(_ values: [Double]) -> ClosedRange<Double> {
        guard let lo = values.min(), let hi = values.max() else { return 0...1 }
        let pad = hi > lo ? (hi - lo) * 0.12 : 1
        return (lo - pad)...(hi + pad)
    }

    /// The scores stand on zero, so that a low day looks low. The rest fits its readings.
    private var axisStep: Double? {
        switch metric.key {
        case "recovery", "sleep_performance": return 25
        case "strain": return (effortScale == .whoop ? 5 : 25) / UnitFormatter.effortValue(1, scale: effortScale)
        default: return isSteps ? 5_000 : nil
        }
    }

    /// Only where the number on screen isn't the stored one; elsewhere the axis is right as it is.
    private var axisFormat: ((Double) -> String)? {
        if metric.key == "strain" {
            return { String(Int(UnitFormatter.effortValue($0, scale: effortScale).rounded())) }
        }
        guard metric.unit == "kg" || metric.unit == "°C" else { return nil }
        return { fmt($0) }
    }

    // MARK: Body

    var body: some View {
        ScreenScaffold(title: LocalizedStringKey(metric.title)) {
            if !loaded {
                ComingSoon(what: "Reading your \(metric.title.lowercased())…")
            } else if series.isEmpty {
                empty
            } else {
                trend
                VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                    SectionHeader("Readings")
                    calendar
                }
            }
        }
        .task(id: "\(metric.id)|\(repo.refreshSeq)|\(skinTempDisplayRaw)") { await load() }
    }

    @ViewBuilder private var empty: some View {
        if metric.key == "fitness_age" {
            FitnessAgeChecklist { await load() }
        } else if metric.key == "spo2" {
            DataPendingNote(title: "Not enough history yet",
                            message: "A WHOOP 5.0 or MG has an unverified estimate you can turn on in Settings, under Advanced. For any other strap, import a WHOOP export in Data Sources.")
        } else {
            DataPendingNote(title: "Not enough history yet",
                            message: "It fills in as you wear your strap, or when you import your history in Data Sources.")
        }
    }

    // MARK: The trend card

    private var trend: some View {
        let unlocked = ChartRange.allCases.filter { isUnlocked($0) }
        let shown = unlocked.contains(range) ? range : unlocked.last ?? .day
        let drawn = points(shown)
        let values = shown == .hours ? hours.map(\.bpm) : drawn.map(\.value)
        let latest = series[series.count - 1]
        return NoopCard {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Latest").strandOverline()
                    Text(verbatim: fmt(latest.value))
                        .font(StrandFont.number(34)).foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    note("as of \(vitalReadingDateLabel(latest.day))")
                    if let skinTempNote { note("\(skinTempNote)").padding(.top, 4) }
                }
                .accessibilityElement(children: .combine)
                SegmentedPillControl(ChartRange.allCases.filter { $0 != .hours || !hours.isEmpty },
                                     selection: Binding(get: { shown }, set: { range = $0 }),
                                     fillsAvailableWidth: true,
                                     isEnabled: { unlocked.contains($0) }) { $0.label }
                if unlocked.isEmpty {
                    note("Not enough history in this range yet.")
                } else {
                    note("\(shown.longLabel)")
                    chart(shown, drawn, values)
                    if metric.key == "vo2max_est", shown != .hours,
                       vo2MaxTrendHasBreak(days: drawn.map(\.day), sourceByDay: sourceByDay) {
                        note("The line breaks where the estimation method changed or was not recorded.")
                    }
                    Divider().overlay(StrandPalette.hairline)
                    ChartFooter([("Min", fmt(values.min() ?? 0)),
                                 ("Avg", fmt(values.reduce(0, +) / Double(max(1, values.count)))),
                                 ("Max", fmt(values.max() ?? 0))])
                }
            }
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func chart(_ range: ChartRange, _ drawn: [(day: String, value: Double)], _ values: [Double]) -> some View {
        let blue = Gradient(colors: [StrandPalette.accent, StrandPalette.accent])
        if range == .hours {
            OverviewHRChart(
                points: hours.map { TrendPoint(date: Date(timeIntervalSince1970: TimeInterval($0.ts)), value: $0.bpm) },
                gradient: blue, valueRange: padded(values), height: NoopMetrics.chartHeight, touchScrub: true,
                valueFormat: { fmt($0) },
                dateFormat: { $0.formatted(date: .omitted, time: .shortened) })
        } else {
            let steps = isSteps ? MetricDetailSteps.presentation(readings: series, range: range) : nil
            let segments = metric.key == "vo2max_est"
                ? vo2MaxTrendSegmentIds(days: drawn.map(\.day), sourceByDay: sourceByDay)
                : drawn.map { _ in "default" }
            TrendChart(
                points: zip(drawn, segments).compactMap { row, segment in
                    LabBookFormat.localMidnight(row.day).map { TrendPoint(date: $0, value: row.value, segment: segment) }
                },
                gradient: blue,
                valueRange: padded(values),
                showsBars: MetricDetailSteps.showsBars(metricKey: metric.key, preferredStyleRaw: trendChartStyleRaw),
                baselineValue: personalBaseline,
                height: NoopMetrics.chartHeight,
                valueFormat: { value in
                    steps.map { MetricDetailSteps.valueLabel(value, resolution: $0.resolution) } ?? fmt(value)
                },
                dateFormat: { date in
                    let day = Repository.localDayKey(date)
                    if let steps { return MetricDetailSteps.periodLabel(day: day, resolution: steps.resolution) }
                    return range == .week || range == .year ? range.axisLabel(day) : TrendChart.defaultDateString(date)
                },
                accessibilityLabel: steps?.accessibilitySummary,
                yAxisStep: axisStep,
                showsBarValues: isSteps && (range == .day || range == .week),
                largeSelection: isSteps,
                axisFormat: axisFormat)
        }
    }

    // MARK: The calendar

    private var calendar: some View {
        let byDay = Dictionary(series.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        let marks = byDay.mapValues { value in
            // The unit stands after a space and doesn't fit in a cell.
            DayMark(text: MonthDays.cellValue(value) { v in fmt(v).split(separator: " ").first.map(String.init) ?? "" },
                    color: dayColor(value))
        }
        return MonthCalendar(marks: marks) { day in
            if let value = byDay[day] { dayCard(day, value) }
        }
    }

    private func dayColor(_ value: Double) -> Color {
        switch metric.key {
        case "recovery": return StrandPalette.recoveryColor(value)
        case "sleep_performance": return Verdict.sleep(value).fill
        default: return StrandPalette.accent
        }
    }

    private func dayCard(_ day: String, _ value: Double) -> some View {
        let reading = VitalReading(day: day, value: value,
                                   source: sourceByDay[day]
                                    ?? (metric.key == "skin_temp" ? FusionSource.localCache.rawValue : metric.source))
        return NoopCard {
            ForEach(vitalReadingRows(readings: [reading], unit: "", strapDeviceId: repo.deviceId, format: { fmt($0) }),
                    id: \.time) { row in
                HStack(spacing: 12) {
                    Text(verbatim: row.time)
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: row.value)
                        .font(StrandFont.number(17)).foregroundStyle(StrandPalette.textPrimary)
                    Text(verbatim: row.source)
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Loading

    private func load() async {
        let resolution: MetricSeriesResolution
        let loadedSeries: [(day: String, value: Double)]
        if isSteps {
            // Steps have one authoritative daily input for values and provenance.
            if metric.source == MetricCatalog.combinedStepsSource {
                resolution = await repo.resolvedSteps(from: "0000-01-01", to: "9999-12-31")
            } else {
                resolution = await repo.resolvedSeries(key: metric.key, source: metric.source)
            }
            loadedSeries = resolution.values
        } else {
            loadedSeries = await repo.exploreSeries(key: metric.key, source: metric.source)
            resolution = await repo.resolvedSeries(key: metric.key, source: metric.source)
        }
        guard !Task.isCancelled else { return }
        series = loadedSeries
        // resolvedSeries names the source that actually supplied each day.
        if metric.key == "vo2max_est" {
            var attributed: [String: String] = [:]
            for point in resolution.points {
                let tag = await repo.scoreProvenanceTag(
                    resolvedSource: point.source, day: point.day, metricKey: metric.key)
                attributed[point.day] = vo2MaxAttributionSource(tag.flatMap { Vo2MaxEstimator(rawValue: $0) })
            }
            sourceByDay = attributed
        } else {
            sourceByDay = Dictionary(resolution.points.map { ($0.day, $0.source) },
                                     uniquingKeysWith: { first, _ in first })
        }
        // #103/queue-11a follow-up: fill in the spo2 candidate fallback for any day this Explorer's
        // calibrated `spo2` series has no reading for — the SAME fallback Today's Key Metrics tile,
        // `VitalSignsSummary`, and `LiquidTodayView` already show, which this generic catalog-driven
        // screen never got when #1568 added it everywhere else (found 2026-08-24: an Oura-only or
        // WHOOP-4.0-only install with the toggle ON saw a real number on the tile but an empty/stale
        // screen here). Calibrated days always win — this only ADDS days the calibrated series is
        // missing, never overwrites one. Gated on the same toggle every other candidate site checks.
        //
        // The source is part of the gate, not just the key. The catalog carries TWO `spo2` descriptors —
        // `my-whoop` and `xiaomi-band` — and `MetricDescriptor.id` is `source + ":" + key`, so they are
        // different metrics that happen to share a key. Only the WHOOP/Oura partition has a candidate
        // series behind it; without this a Xiaomi Band's Blood Oxygen card would be asking for a strap
        // estimate that is not its own.
        if metric.key == "spo2", metric.source == "my-whoop", PuffinExperiment.spo2CandidateDisplayEnabled {
            let candidateSeries = await repo.exploreSeries(key: "spo2_candidate", source: metric.source)
            if !candidateSeries.isEmpty {
                // `uniquingKeysWith`, matching the `sourceByDay` build above — NOT
                // `uniqueKeysWithValues`, which TRAPS on a duplicate day. `exploreSeries` collapses by day
                // on the `my-whoop` path it takes here, but `series(key:source:)` — the path every other
                // source falls through to — ends `pts.map { … }` with no collapsing at all, so the
                // guarantee is the caller's, not the type's. The Kotlin twin uses `.toMap()`, which keeps
                // the last value silently; a trap here would mean the same input crashes one platform and
                // not the other.
                var byDay = Dictionary(series.map { ($0.day, $0.value) },
                                       uniquingKeysWith: { first, _ in first })
                for point in candidateSeries where byDay[point.day] == nil {
                    byDay[point.day] = point.value
                    sourceByDay[point.day] = spo2CandidateAttributionSource
                }
                series = byDay.sorted { $0.key < $1.key }.map { (day: $0.key, value: $0.value) }
            }
        }
        // #1848: skin-temp explorer — give it a skin-temp-specific branch mirroring the Android
        // `buildVitalDetail` "skin" case, rather than the shared `dailyColumn` → `skinTempDevC` path.
        //
        // The shared mapper returns `skinTempDevC` only, so the explorer never leads with the measured
        // absolute (`skinTempC`) and ignores the Settings choice (#1846). Repointing `dailyColumn`'s
        // `skin_temp` case would change which series Trends plots and what the band is computed against
        // (its callers include the trend series and the metric-catalog availability check), so the fix
        // is a branch HERE, not a change to the shared mapper.
        //
        // The preference applies across the WINDOW (#1850), not just the newest row: a wearer with
        // twenty stored temperatures and one recent night without saw twenty-three deltas — the setting
        // says Temperature and the app HAS temperatures. `leadReading`'s rule lifted to the window: the
        // chosen kind wins whenever any night carries it, the other is still the fallback, so a choice
        // can never empty the screen.
        //
        // An absolute may live in EITHER column (#622: a WHOOP CSV import writes absolute °C into
        // `skinTempDevC`), so both count here and in the series below.
        skinTempNote = nil
        if metric.key == "skin_temp" {
            let days = repo.days
            let anyAbsolute = days.contains { row in
                row.skinTempC != nil
                    || row.skinTempDevC.map(VitalBands.isAbsoluteSkinTemp) == true
            }
            let anyDeviation = days.contains { row in
                row.skinTempDevC.map { !VitalBands.isAbsoluteSkinTemp($0) } == true
            }
            if anyAbsolute || anyDeviation {
                let leadsAbsolute: Bool
                switch skinTempPreferred {
                case .absolute:   leadsAbsolute = anyAbsolute
                case .deviation:  leadsAbsolute = !anyDeviation && anyAbsolute
                }
                if leadsAbsolute {
                    // An absolute-led series takes EVERY absolute reading, whichever column holds it.
                    // `skinTempC` is the on-device computed absolute; `skinTempDevC` may hold a CSV-imported
                    // absolute (#622 bimodal). Mixing is only unsound ACROSS scales; these are the same scale.
                    series = days.compactMap { row in
                        let v = row.skinTempC
                            ?? row.skinTempDevC.flatMap { VitalBands.isAbsoluteSkinTemp($0) ? $0 : nil }
                        return v.map { (day: row.day, value: $0) }
                    }.sorted { $0.day < $1.day }
                } else {
                    // Genuine deviations only — an imported absolute sitting in `skinTempDevC` belongs to
                    // the other scale and is excluded, exactly as before.
                    series = days.compactMap { row in
                        row.skinTempDevC.flatMap { !VitalBands.isAbsoluteSkinTemp($0) ? $0 : nil }
                            .map { (day: row.day, value: $0) }
                    }.sorted { $0.day < $1.day }
                }
                // The merged `days` cache supplies values but no provenance. Resolve the matching
                // column from the source-tagged rows already used by the vital cards (#2603).
                sourceByDay = skinTempSourceByDay(repo.vitalMetricRows, leadsAbsolute: leadsAbsolute)
                // The two #1847 notes — both cases exist on Apple too:
                // (1) Settings asked for a temperature and none of these nights has one → say so, because
                //     silently falling back is why the setting reads as broken. Nights scored before
                //     `skinTempC` shipped kept only the deviation; a scoring pass refills them.
                // (2) Leading with the absolute drops deviation-only nights from the series — which can
                //     now include the most recent one. Say why rather than letting history look like it
                //     vanished. (Deviation-led drops are the OPPOSITE kind, so the note is gated to
                //     absolute-led only — see `shouldExplainShortenedSkinTempSeries`.)
                let shownReadings = series.count
                let rowsWithEither = days.count { $0.skinTempC != nil || $0.skinTempDevC != nil }
                if shouldExplainSkinTempFallback(prefer: skinTempPreferred, leadsAbsolute: leadsAbsolute,
                                                 anyAbsoluteInWindow: anyAbsolute) {
                    skinTempNote = String(localized: "No measured temperature for these nights — showing the difference from your baseline instead. A re-score refills temperatures for nights that have one.")
                } else if shouldExplainShortenedSkinTempSeries(leadsAbsolute: leadsAbsolute,
                                                                shownReadings: shownReadings,
                                                                rowsWithEitherNumber: rowsWithEither) {
                    skinTempNote = String(localized: "Only nights with a measured temperature are shown — the others only have a baseline difference.")
                }
            }
        }
        // Before the first refresh there is nothing to read yet, which is not the same as having no history.
        loaded = repo.loaded
        if metric.key == "rhr" {
            let now = Int(Date().timeIntervalSince1970)
            hours = await repo.hrBuckets(from: now - 86_400, to: now)
        }
    }
}

// MARK: - Preview

#if DEBUG
@MainActor
private func explorerPreviewRepo() -> Repository {
    let repo = Repository(deviceId: "preview")
    repo.loaded = true
    return repo
}

#Preview("Explore") {
    MetricExplorerView()
        .environmentObject(explorerPreviewRepo())
        .frame(width: 900, height: 820)
        .preferredColorScheme(.dark)
}
#endif
