import SwiftUI
import Foundation
import StrandDesign
import StrandAnalytics
import WhoopStore

/// The shared explanation for an activity-masked gap on the Stress screen and hosted Today cards.
/// Whole-phrase singular/plural variants keep the sentence natural in every catalog locale.
func stressActivityMaskedHoursCaption(_ count: Int) -> String? {
    guard count > 0 else { return nil }
    return count == 1
        ? String(localized: "1 hour excluded — you were moving.")
        : String(localized: "\(count) hours excluded — you were moving.")
}

/// An hour in the phone's own 12- or 24-hour style ("2 PM" / "14").
private func stressHourLabel(_ hour: Int) -> String {
    let h = ((hour % 24) + 24) % 24
    let date = Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date()) ?? Date()
    return date.formatted(.dateTime.hour())
}

// MARK: - Stress Monitor
//
// A clear, Whoop-style "Stress Monitor": one 0–3 number, a band (LOW/MEDIUM/HIGH),
// and a single plain-English line on *why*. The score is a transparent proxy for
// autonomic load.
//
// Source of the daily 0–3 value, in priority order:
//   1. The persisted `stress` metric series ("my-whoop") via `repo.series` — if a
//      day has a stored stress value we trust it.
//   2. Otherwise we DERIVE it from how today's resting HR / HRV sit against a
//      personal 30-day baseline. Stress shows up as HIGHER resting HR and LOWER
//      HRV, so we sum two z-scores and squash onto 0–3 with a logistic curve:
//
//        zRHR = (todayRHR − meanRHR) / sdRHR        // positive when RHR is UP
//        zHRV = (meanHRV − todayHRV) / sdHRV        // positive when HRV is DOWN
//        raw  = zRHR + zHRV                          // combined autonomic load
//        stress = 3 / (1 + e^(−raw))                // 0 calm · 1.5 baseline · 3 high
//
// Bands:  0–1 LOW · 1–2 MEDIUM · 2–3 HIGH.
//
// Everything is computed live from `repo.days` (+ the stored series), so the math
// is fully inspectable: the "i" on the first card says how it works.

struct StressView: View {
    @EnvironmentObject var repo: Repository

    /// The stored 0–3 stress series ("my-whoop"), oldest→newest. Empty → derive.
    @State private var storedSeries: [(day: String, value: Double)] = []
    @State private var loaded = false
    /// Trend window for the chart (W/M/3M/6M/1Y/ALL).
    @State private var range: ExploreRange = .month

    /// Today's intraday stress read (hourly timeline + sustained-high flag), computed
    /// from the day's banked HR + R-R via the SAME 0–3 proxy the daily score uses. Nil
    /// until the async read completes; `.empty` when the day has no usable intraday HR.
    @State private var daytime: DaytimeStress.Result?
    /// Whether TODAY's intraday timeline is scored against the PERSONAL cross-day daytime baseline
    /// (`.baselineRelative`, once enough worn history exists) instead of the day's own calm hours
    /// (`.dayRelative`). Drives only the explanatory copy — the 0–3 scale + bands are identical either way.
    @State private var daytimeUsesPersonalBaseline = false


    /// Cached StressModel + the input signature it was built from. Rebuilding the
    /// model is expensive (z-score derivation + per-day date parsing over the full
    /// history), so we recompute it only when its inputs actually change — NOT on
    /// every body re-eval (hover / animation / 1 Hz HR ticks).
    @State private var model: StressModel?
    @State private var modelSignature: StressInputs?

    var body: some View {
        ScreenScaffold(title: "Stress", lazy: true) {
            if model == nil && !loaded && daytime == nil {
                ComingSoon(what: "Reading your heart-rate variability and resting heart rate…")
            } else {
                content(model)
            }
        }
        .onAppear { rebuildModelIfNeeded() }
        .onChangeCompat(of: repo.days) { _ in rebuildModelIfNeeded() }
        .task(id: repo.refreshSeq) { await load() }
    }

    private func load() async {
        guard let series = await StressLoadCancellation.read({
            await repo.series(key: "stress", source: "my-whoop")
        }) else { return }
        storedSeries = series
        loaded = true
        rebuildModelIfNeeded()
        await loadDaytime()
    }

    /// Read TODAY's banked HR + R-R and build the intraday stress timeline. Local-day
    /// window [midnight, now]; the helper buckets it into waking hours and reuses the
    /// daily score's math, so this is the same proxy at a finer grain — never a new score.
    private func loadDaytime() async {
        let cal = Calendar.current
        let startOfDay = cal.startOfDay(for: Date())
        let from = Int(startOfDay.timeIntervalSince1970)
        let to = Int(Date().timeIntervalSince1970)
        let tz = TimeZone.current.secondsFromGMT(for: Date())

        guard let hr = await StressLoadCancellation.read({
            await repo.hrSamples(from: from, to: to, limit: 200_000)
        }) else { return }
        // Too few HR samples: empty the timeline AND clear the advanced readouts in lockstep. Without this
        // reset a later refresh that hits this path would leave the Advanced HRV card showing stale values
        // next to an empty timeline (the readouts are only recomputed past this guard).
        guard hr.count >= DaytimeStress.minHourHRSamples else {
            daytime = .empty
            return
        }
        guard let rr = await StressLoadCancellation.read({
            await repo.rrIntervals(from: from, to: to, limit: 200_000)
        }) else { return }
        // Wrist accelerometer for the motion gate: an ambulatory hour is EXERTION, not stress, so it
        // is masked rather than scored (DaytimeStress). Same store read as R-R; empty on hardware or
        // imports with no gravity, which is exactly the "no masking, prior behaviour" degradation.
        guard let gravity = await StressLoadCancellation.read({
            await repo.gravitySamplesUnion(from: from, to: to, limit: 200_000)
        }) else { return }

        // Score today's hours against the PERSONAL cross-day daytime baseline ONLY when the user has
        // opted in (Settings → Experimental) AND enough worn history exists (Oura-style
        // `.baselineRelative`), else the day's own calm hours (`.dayRelative`, the default). The opt-in
        // gate is deliberate: the validated r≈0.6 margin is single-subject so far (#463), so this stays a
        // chooseable lens, not a silent default. The mode is resolved only AFTER the HR-count guard above,
        // so the trailing-history reads are never paid on a day with no scorable timeline — and are never
        // paid at all while the toggle is OFF (the default), keeping the read byte-identical to before.
        guard let mode = await StressLoadCancellation.read({
            await DaytimeStressMode.selected(
                repo: repo,
                startOfToday: startOfDay,
                calendar: cal,
                personalBaseline: PuffinExperiment.stressPersonalBaselineEnabled
            )
        }) else { return }
        // includeTimeline: the SLIDING read, so the screen's line moves in half-hours instead of
        // stepping through whole clock hours (#2144). The scored unit is still a full hour; this only
        // decides how often that hour is re-read, so a thin ten minutes costs the windows that overlap
        // it rather than a whole hour of chart. The Today card and the widget have always asked for
        // this; the screen people actually study was the one still stepping. Twin of the Kotlin change.
        // #2181: this is pure, database-free computation over a whole local day of samples, and it used
        // to run inline on this view's (main) actor. `analyze` memoises behind a lock-guarded
        // `AnalyticsMemoCache`, so it is safe off the main actor and the Today card already reads its own
        // stress the same way. Moving it here is what lets the timeline be published — and drawn — before
        // the advanced readouts below are started.
        //
        // `runUnescalated`, NOT `await Task.detached(...).value`: awaiting a task from a @MainActor
        // caller makes it a child and hands it the caller's priority, so a `.utility` label on a
        // detached task is decorative and the work races the UI for cores anyway. StressDayCurve
        // learned that on this same issue; the continuation in UnescalatedWork is what keeps the
        // priority honest.
        guard let timeline = await StressLoadCancellation.read({
            await runUnescalated(priority: .userInitiated) {
                DaytimeStress.analyze(hr: hr, rr: rr, gravity: gravity, tzOffsetSeconds: tz, mode: mode,
                                      includeTimeline: true)
            }
        }) else { return }
        daytime = timeline
        // Publish the mode with the timeline it describes, after the same cancellation check.
        if case .baselineRelative = mode { daytimeUsesPersonalBaseline = true }
        else { daytimeUsesPersonalBaseline = false }
    }

    /// Recompute the cached `StressModel` only when (repo.days, storedSeries)
    /// actually changed since the last build. Equality is an O(n) value compare,
    /// far cheaper than the model rebuild it guards.
    private func rebuildModelIfNeeded() {
        let signature = StressInputs(days: repo.days, stored: storedSeries)
        guard signature != modelSignature else { return }
        modelSignature = signature
        model = StressModel(days: repo.days, stored: storedSeries)
    }

    // MARK: Loaded content

    @ViewBuilder
    private func content(_ model: StressModel?) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
            if let model {
                heroCard(model).staggeredAppear(index: 0)
            }
            switch StressDaytimeState.resolve(daytime: daytime, hasDailyModel: model != nil) {
            case .loading:
                daytimeLoading().staggeredAppear(index: 1)
            case .timeline:
                if let daytime { daytimeSection(daytime).staggeredAppear(index: 1) }
            case .empty:
                emptyState
            case .hidden:
                EmptyView()
            }
            if let model {
                trendSection(model).staggeredAppear(index: 2)
            }
        }
    }

    @ViewBuilder
    private func daytimeLoading() -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Today's Timeline", overline: "Intraday")
            NoopCard {
                Text("Reading today's heart rate…")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .frame(maxWidth: .infinity, minHeight: 160, alignment: .center)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func daytimeSection(_ day: DaytimeStress.Result) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Today's Timeline", overline: "Intraday", trailing: timelineTrailing(day))
            NoopCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 0) {
                        Text("Stress through the day").strandOverline()
                        InfoButton("Stress through the day", info: daytimeTimelineCaption)
                        Spacer(minLength: 8)
                        // The highest point of the drawn line, so the text and the curve agree.
                        let drawnPeak = day.timeline.filter { $0.level != nil }
                            .max { ($0.level ?? 0) < ($1.level ?? 0) }
                        if let peak = drawnPeak, let lvl = peak.level {
                            Text("peak \(StressTrace.formatLevel(lvl)) · \(stressHourLabel(peak.hour))")
                                .font(StrandFont.captionNumber)
                                .foregroundStyle(StressBand(score: lvl).verdict.ink)
                        }
                    }
                    DaytimeLoadLine(hours: day.timeline, showsAxis: true)
                    if let maskedCaption = stressActivityMaskedHoursCaption(day.activityMaskedHours) {
                        note(maskedCaption)
                    }
                    if let last = day.timeline.last(where: { $0.level != nil })?.startTs,
                       Int(Date().timeIntervalSince1970) - last >= 150 * 60 {
                        note(String(localized: "Scored through \(AppClock.hourMinute(Date(timeIntervalSince1970: TimeInterval(last)))). Later hours need more heart-rate samples."))
                    }
                }
            }
            let totals = StressTotals(hours: day.hours)
            if totals.total > 0 {
                NoopCard {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Time in band").strandOverline()
                        StressTotalsBar(totals: totals)
                    }
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(StrandFont.footnote)
            .foregroundStyle(StrandPalette.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// "avg 1.4 · 9h" summary for the timeline header, from the scored hours.
    private func timelineTrailing(_ day: DaytimeStress.Result) -> String {
        let n = day.scored.count
        guard let mean = day.dayMean else { return String(localized: "\(n)h") }
        return String(localized: "avg \(StressTrace.formatLevel(mean)) · \(n)h")
    }

    /// The timeline's explanatory line, honest about WHICH reference each hour was scored against —
    /// the personal cross-day baseline (`.baselineRelative`) or the day's own calm hours (`.dayRelative`).
    /// Explicit `LocalizedStringKey` so BOTH variants stay in the string catalog (a ternary inside
    /// `Text(_:)` would resolve to the verbatim, non-localized `String` overload).
    private var daytimeTimelineCaption: String {
        daytimeUsesPersonalBaseline
            ? String(localized: "The line is each waking hour's 0-3 proxy, scored against your personal daytime baseline (how your own days usually run). The bar below splits your day into calm, moderate and high stress time.")
            : String(localized: "The line is each waking hour's 0-3 proxy, scored against your own calm hours today. The bar below splits your day into calm, moderate and high stress time.")
    }

    // MARK: 1 · Hero — the liquid stress-level vessel.
    //
    // The 0–3 stress score reads as the signature liquid gauge: a LiquidVessel that fills to score/3
    // and is tinted by the live band (calm blue → steady green → tense amber), with the count-up value +
    // "of 3" over it (the Today HeroScoreCell / Live BPM-gauge idiom). The band pill sits top-trailing and
    // one plain-English line explains the number below. Frosted card, liquid finish.

    private func heroCard(_ model: StressModel) -> some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 0) {
                    Text("Stress monitor").strandOverline()
                    InfoButton("How stress is worked out", info: String(localized: "We compare today's resting heart rate and HRV to your own 30-day baseline. A higher-than-usual resting HR and a lower-than-usual HRV both push the score up, classic signs the body is activated. The combined shift is mapped onto a 0-3 scale: 0 is calm, 1.5 sits at your baseline, 3 is highly activated."))
                    Spacer(minLength: 8)
                    StatePill("\(model.band.title)", tone: model.band.tone, showsDot: true)
                }
                HStack(spacing: 18) {
                    GlowRing(fraction: model.score / 3, value: model.score,
                             format: { StressTrace.formatLevel($0) },
                             color: model.band.verdict.fill, diameter: 112, lineWidth: 12)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(model.band.title)
                            .font(StrandFont.title1).foregroundStyle(StrandPalette.textPrimary)
                        Text("of 3")
                            .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textTertiary)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(String(localized: "Stress \(StressTrace.formatLevel(model.score)) of 3") + ", " + model.band.title)
                Text(model.explanation)
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Trend

    private static let ranges: [ExploreRange] = [.week, .month, .quarter, .half, .year, .all]

    @ViewBuilder
    private func trendSection(_ model: StressModel) -> some View {
        let points = windowedTrend(model)
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Stress Trend", overline: "History")
            if points.count >= 2 {
                let values = points.map(\.value)
                ChartCard(title: "Stress · \(range.label)",
                          subtitle: String(localized: "Daily 0-3 proxy"),
                          trailing: String(localized: "avg \(StressTrace.formatLevel(values.reduce(0, +) / Double(values.count)))")) {
                    TrendChart(
                        points: points,
                        gradient: Gradient(colors: [StrandPalette.accent, StrandPalette.accent]),
                        valueRange: 0...3,
                        showsArea: true,
                        height: NoopMetrics.chartHeight,
                        valueFormat: { StressTrace.formatLevel($0) },
                        accessibilityLabel: String(localized: "Stress trend"),
                        // Fit the peak with a little headroom instead of a 0...3 axis that leaves low days flat.
                        yDomain: 0...max(1, (values.max() ?? 3).rounded(.up) + 0.3)
                    )
                }
                SegmentedPillControl(Self.ranges, selection: $range, adaptsToAvailableWidth: true) { $0.label }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                NoopCard {
                    Text("Not enough recent days to chart a trend yet. Import a history or keep wearing your strap.")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
                        .multilineTextAlignment(.center)
                }
            }
        }
    }

    /// The full daily proxy trend, sliced to the selected trailing window. Falls
    /// back to ALL when the trailing slice holds < 2 points.
    private func windowedTrend(_ model: StressModel) -> [TrendPoint] {
        let all = model.fullTrend
        guard let days = range.days, let last = all.last?.date else { return all }
        let cutoff = last.addingTimeInterval(-Double(days - 1) * 86_400)
        let slice = all.filter { $0.date >= cutoff }
        return slice.count >= 2 ? slice : all
    }

    // MARK: 4 · Methodology (transparency)

    private var emptyState: some View {
        ComingSoon(what: "No intraday stress data yet today.")
    }
}

/// Intraday presentation is independent of the daily score's nightly baseline.
enum StressDaytimeState: Equatable {
    case loading, timeline, empty, hidden

    static func resolve(daytime: DaytimeStress.Result?, hasDailyModel: Bool) -> Self {
        guard let daytime else { return .loading }
        if !daytime.scored.isEmpty { return .timeline }
        return hasDailyModel ? .hidden : .empty
    }
}

// MARK: - Stress hero gauge (liquid vessel + count-up score)

enum StressBand {
    case low, medium, high

    init(score: Double) {
        switch score {
        case ..<1.0: self = .low
        case ..<2.0: self = .medium
        default:     self = .high
        }
    }

    var title: String {
        switch self {
        case .low:    return String(localized: "LOW")
        case .medium: return String(localized: "MEDIUM")
        case .high:   return String(localized: "HIGH")
        }
    }

    /// Calm is good, so the colours run green, yellow, red.
    var verdict: Verdict? {
        switch self {
        case .low:    return .good
        case .medium: return .watch
        case .high:   return .bad
        }
    }

    var tone: StrandTone {
        switch self {
        case .low:    return .positive
        case .medium: return .warning
        case .high:   return .critical
        }
    }
}

// MARK: - Stress ramp (the WHOOP Stress sweep: blue → green → amber)
//
// The Stress screen's one ramp. WHOOP has NO gold: calm reads as the link blue, a
// balanced day as positive green, and a high-stress day as warning amber. The
// semicircle gauge fill, the day autonomic-load line, the Calm/Moderate/High totals bar
// and the trend all sample this SAME ramp, so the colour language is identical across
// the screen. Never the gold or red→green recovery ramp.

/// Flat bands cut at 1 and 2 on the 0–3 scale, so a colour never sits between two verdicts.
enum StressRamp {
    static var calm: Color { StressBand.low.verdict.fill }
    static var steady: Color { StressBand.medium.verdict.fill }
    static var tense: Color { StressBand.high.verdict.fill }

    static var stops: [Gradient.Stop] {
        [.init(color: calm, location: 0), .init(color: calm, location: 1 / 3),
         .init(color: steady, location: 1 / 3), .init(color: steady, location: 2 / 3),
         .init(color: tense, location: 2 / 3), .init(color: tense, location: 1)]
    }

    static func color(_ score: Double) -> Color { StressBand(score: score).verdict.fill }
}

// MARK: - Stress model inputs (cache key)

/// An `Equatable` snapshot of everything `StressModel.init` reads, used to decide
/// when the cached model must be rebuilt. `DailyMetric` is already `Equatable`;
/// the stored series is a tuple array (not `Equatable`), so we mirror it into an
/// `Equatable` shape. Comparison is O(n) — cheap versus rebuilding the model.
private struct StressInputs: Equatable {
    let days: [DailyMetric]
    let stored: [StoredPoint]

    struct StoredPoint: Equatable {
        let day: String
        let value: Double
    }

    init(days: [DailyMetric], stored: [(day: String, value: Double)]) {
        self.days = days
        self.stored = stored.map { StoredPoint(day: $0.day, value: $0.value) }
    }
}

// MARK: - Stress model (transparent: stored value OR z-score derivation)

struct StressModel {
    let score: Double            // 0–3 (today)
    let band: StressBand
    let explanation: String
    let fullTrend: [TrendPoint]  // entire daily proxy history, oldest→newest

    private static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Build from oldest→newest daily metrics plus any stored "stress" series.
    /// Returns nil only when there is no usable signal at all.
    init?(days: [DailyMetric], stored: [(day: String, value: Double)]) {
        // Stored values keyed by day, clamped to 0–3.
        let storedByDay: [String: Double] = Dictionary(
            stored.map { ($0.day, min(max($0.value, 0), 3)) },
            uniquingKeysWith: { _, b in b }
        )

        // Carry (#543): today's own row is often vitals-less until the overnight is analyzed —
        // especially right after an app update relaunches and re-runs the pass — so score the NEWEST
        // day that actually carries usable signal (RHR/HRV, or a stored/imported stress value) instead of
        // calibrating, the same last-night carry every other Today vital uses. The predicate mirrors the
        // storedToday||derived gate below, so an imported stress-only latest day is still honored (not
        // skipped). Falls back to the last row when no day has any signal (cold start).
        guard let idx = days.lastIndex(where: {
            $0.restingHr != nil || $0.avgHrv != nil || storedByDay[$0.day] != nil
        }) ?? days.indices.last
        else { return nil }   // no days at all
        let today = days[idx]

        // Baseline window: up to 30 days ending the day BEFORE the scored day, so it's measured
        // against its own recent past rather than itself.
        let baseline = idx > 0 ? Array(days[0..<idx].suffix(30)) : []

        let rhrBase = baseline.compactMap { $0.restingHr }.map(Double.init)
        let hrvBase = baseline.compactMap { $0.avgHrv }

        let meanRHR = StressMath.mean(rhrBase)
        let sdRHR   = StressMath.std(rhrBase, mean: meanRHR)
        let meanHRV = StressMath.mean(hrvBase)
        let sdHRV   = StressMath.std(hrvBase, mean: meanHRV)

        let rhrT = today.restingHr.map(Double.init)
        let hrvT = today.avgHrv

        // Resolve today's score: prefer a stored value, else derive.
        let derivedAvailable = (rhrT != nil && meanRHR != nil) || (hrvT != nil && meanHRV != nil)
        let storedToday = storedByDay[today.day]
        guard storedToday != nil || derivedAvailable else { return nil }

        let derivedToday: Double? = derivedAvailable
            ? StressMath.squash(StressMath.rawScore(
                rhrToday: rhrT, meanRHR: meanRHR, sdRHR: sdRHR,
                hrvToday: hrvT, meanHRV: meanHRV, sdHRV: sdHRV))
            : nil

        let s = storedToday ?? derivedToday ?? 1.5
        self.score = s
        self.band = StressBand(score: s)
        self.explanation = StressMath.explanation(
            band: self.band,
            rhrDelta: (rhrT != nil && meanRHR != nil) ? (rhrT! - meanRHR!) : nil,
            hrvDelta: (hrvT != nil && meanHRV != nil) ? (hrvT! - meanHRV!) : nil
        )

        // Full daily proxy history: stored value if present for the day, else the
        // z-score derivation against the SAME baseline so the line is comparable.
        var pts: [TrendPoint] = []
        for d in days {
            guard let date = Self.dayParser.date(from: d.day) else { continue }
            if let v = storedByDay[d.day] {
                pts.append(TrendPoint(date: date, value: v))
                continue
            }
            let dRHR = d.restingHr.map(Double.init)
            let dHRV = d.avgHrv
            guard (dRHR != nil && meanRHR != nil) || (dHRV != nil && meanHRV != nil) else { continue }
            let r = StressMath.rawScore(
                rhrToday: dRHR, meanRHR: meanRHR, sdRHR: sdRHR,
                hrvToday: dHRV, meanHRV: meanHRV, sdHRV: sdHRV
            )
            pts.append(TrendPoint(date: date, value: StressMath.squash(r)))
        }
        self.fullTrend = pts
    }
}

// MARK: - Stress math (pure, testable helpers)

enum StressMath {
    static func mean(_ xs: [Double]) -> Double? {
        guard !xs.isEmpty else { return nil }
        return xs.reduce(0, +) / Double(xs.count)
    }

    /// Population standard deviation; 0 when there's no spread.
    static func std(_ xs: [Double], mean m: Double?) -> Double {
        guard let m, xs.count > 1 else { return 0 }
        let v = xs.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(xs.count)
        return v.squareRoot()
    }

    /// Combined autonomic z-score. RHR-up and HRV-down both push it positive.
    static func rawScore(
        rhrToday: Double?, meanRHR: Double?, sdRHR: Double,
        hrvToday: Double?, meanHRV: Double?, sdHRV: Double
    ) -> Double {
        var sum = 0.0
        if let r = rhrToday, let m = meanRHR, sdRHR > 0.0001 {
            sum += (r - m) / sdRHR            // up = stress
        }
        if let h = hrvToday, let m = meanHRV, sdHRV > 0.0001 {
            sum += (m - h) / sdHRV            // down = stress
        }
        return sum
    }

    /// Logistic squash of the raw z-sum onto 0–3 (baseline 0 → 1.5).
    static func squash(_ raw: Double) -> Double {
        let s = 3.0 / (1.0 + exp(-raw))
        return min(max(s, 0), 3)
    }

    static func explanation(band: StressBand, rhrDelta: Double?, hrvDelta: Double?) -> String {
        let rhrUp = (rhrDelta ?? 0) > 1.0
        let rhrDn = (rhrDelta ?? 0) < -1.0
        let hrvUp = (hrvDelta ?? 0) > 1.0
        let hrvDn = (hrvDelta ?? 0) < -1.0

        switch band {
        case .high:
            if rhrUp && hrvDn {
                return String(localized: "Resting HR is elevated and HRV is below your baseline, both classic signs of high activation. Prioritise rest, hydration and an easy day.")
            } else if hrvDn {
                return String(localized: "HRV has dropped well below your baseline, pointing to elevated stress or fatigue. Ease off and give your body time to recover.")
            } else if rhrUp {
                return String(localized: "Resting heart rate is running high versus your norm. Your body is under load today. Keep effort light.")
            }
            return String(localized: "Your autonomic markers are skewed toward stress today. Treat it as a recovery-focused day.")
        case .medium:
            if rhrUp || hrvDn {
                return rhrUp
                    ? String(localized: "Slightly off baseline (resting HR is a touch high), so you're moderately activated. Nothing alarming; just don't overreach.")
                    : String(localized: "Slightly off baseline (HRV is a little low), so you're moderately activated. Nothing alarming; just don't overreach.")
            }
            return String(localized: "You're sitting around your typical autonomic baseline: moderate stress, a normal, balanced day.")
        case .low:
            if rhrDn && hrvUp {
                return String(localized: "Resting heart rate is low and HRV is up. Your nervous system looks well-recovered and calm. A great day to push if you want to.")
            } else if hrvUp {
                return String(localized: "HRV is above baseline, a sign of a relaxed, well-recovered nervous system. Stress is low.")
            }
            return String(localized: "Resting heart rate and HRV are sitting at or below baseline: low physiological stress. You're in a calm, recovered state.")
        }
    }
}

// MARK: - Daytime line
//
// The day's 0–3 proxy across the waking hours. Hours without a score leave a gap, never a guessed value.

struct DaytimeLoadLine: View {
    let hours: [DaytimeStress.HourPoint]
    /// The Stress page shows the 0–3 scale, the hours and the value under the finger; a small card does not.
    var showsAxis = false

    @State private var picked: Int?
    private var chartHeight: CGFloat { showsAxis ? 100 : 78 }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if showsAxis {
                VStack(spacing: 0) {
                    ForEach([3, 2, 1, 0], id: \.self) { level in
                        Text(verbatim: "\(level)")
                        if level > 0 { Spacer(minLength: 0) }
                    }
                }
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .frame(height: chartHeight + 14)
                .offset(y: -7)
            }
            VStack(spacing: 6) {
                chart
                if showsAxis, let first = hours.first?.hour, let last = hours.last?.hour {
                    HStack {
                        Text(stressHourLabel(first))
                        Spacer()
                        Text(stressHourLabel((first + last) / 2))
                        Spacer()
                        Text(stressHourLabel(last))
                    }
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    private var chart: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let runs = scoredRuns(width: w, height: h)
            // Height is the level, so the bands run down the chart.
            let bands = Gradient(stops: StressRamp.stops.reversed().map { .init(color: $0.color, location: 1 - $0.location) })
            let line = LinearGradient(gradient: bands, startPoint: .top, endPoint: .bottom)
            ZStack {
                ForEach(showsAxis ? [0, 1, 2, 3] : [], id: \.self) { (level: Int) in
                    Rectangle().fill(StrandPalette.hairline).frame(height: 1)
                        .position(x: w / 2, y: h - h * CGFloat(level) / 3)
                }
                ForEach(Array(runs.enumerated()), id: \.offset) { _, seg in
                    if seg.count >= 2 {
                        areaPath(seg, width: w, height: h).fill(line).opacity(0.18)
                        linePath(seg).stroke(line, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    } else if let only = seg.first {
                        Circle()
                            .fill(StressRamp.color(level(at: only.1, height: h)))
                            .frame(width: 6, height: 6)
                            .position(x: only.0, y: only.1)
                    }
                }
                if let picked, hours.indices.contains(picked), hours.count > 1 {
                    let x = w * CGFloat(picked) / CGFloat(hours.count - 1)
                    Rectangle().fill(StrandPalette.textPrimary).frame(width: 1.5, height: h).position(x: x, y: h / 2)
                    Text(readout(hours[picked]))
                        .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textPrimary)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(StrandPalette.surfaceInset))
                        .position(x: min(max(x, 48), max(48, w - 48)), y: 12)
                }
            }
        }
        .frame(height: chartHeight)
        .onSlideAcross(isEnabled: showsAxis && hours.count > 1) {
            picked = Int(($0 * Double(hours.count - 1)).rounded())
        }
    }

    private func readout(_ point: DaytimeStress.HourPoint) -> String {
        stressHourLabel(point.hour) + " · " + (point.level.map(StressTrace.formatLevel) ?? "–")
    }

    /// CONTIGUOUS RUNS of scored hours, in chart coordinates.
    ///
    /// The old path `compactMap`-ed the unscored hours away and stroked a smooth curve through whatever
    /// was left, which draws a reading straight across an hour that has none — the one thing the caption
    /// promises it will not do. Splitting into runs lets each be stroked and filled separately, so a
    /// hole in the day stays a hole. The Kotlin twin has always broken the line here.
    private func scoredRuns(width w: CGFloat, height h: CGFloat) -> [[(CGFloat, CGFloat)]] {
        let n = max(hours.count, 1)
        var out: [[(CGFloat, CGFloat)]] = []
        var run: [(CGFloat, CGFloat)] = []
        for (i, p) in hours.enumerated() {
            guard let level = p.level else {
                if !run.isEmpty { out.append(run); run = [] }
                continue
            }
            let px = n <= 1 ? w / 2 : w * CGFloat(i) / CGFloat(n - 1)
            let py = h - h * CGFloat(min(max(level / 3.0, 0), 1))
            run.append((px, py))
        }
        if !run.isEmpty { out.append(run) }
        return out
    }

    /// The 0-3 level a chart y-position represents: the inverse of the `y` mapping above, so a lone
    /// point can be coloured by what it actually reads rather than by a fixed guess.
    private func level(at yPos: CGFloat, height: CGFloat) -> Double {
        guard height > 0 else { return 0 }
        return Double((height - yPos) / height) * 3.0
    }

    /// A smooth (Catmull-Rom-ish) stroke through the scored points.
    private func linePath(_ pts: [(CGFloat, CGFloat)]) -> Path {
        var path = Path()
        guard let first = pts.first else { return path }
        path.move(to: CGPoint(x: first.0, y: first.1))
        for i in 1..<pts.count {
            let prev = pts[i - 1]
            let cur = pts[i]
            let midX = (prev.0 + cur.0) / 2
            path.addCurve(
                to: CGPoint(x: cur.0, y: cur.1),
                control1: CGPoint(x: midX, y: prev.1),
                control2: CGPoint(x: midX, y: cur.1)
            )
        }
        return path
    }

    private func areaPath(_ pts: [(CGFloat, CGFloat)], width: CGFloat, height: CGFloat) -> Path {
        var path = linePath(pts)
        if let last = pts.last, let first = pts.first {
            path.addLine(to: CGPoint(x: last.0, y: height))
            path.addLine(to: CGPoint(x: first.0, y: height))
            path.closeSubpath()
        }
        return path
    }

    private var accessibilitySummary: String {
        let scored = hours.compactMap { p in p.level.map { (p.hour, $0) } }
        guard !scored.isEmpty else { return String(localized: "No intraday stress data yet today.") }
        let parts = scored.map { "\($0.0):00 \(StressTrace.formatLevel($0.1))" }
        return String(localized: "Autonomic load today: \(parts.joined(separator: ", "))")
    }
}

// MARK: - Stress totals (Calm / Moderate / High) split for the day

/// Splits the day's SCORED waking hours into the three stress bands and exposes each
/// band's share + duration. Each intraday bucket is one hour (`DaytimeStress.bucketSeconds`),
/// so the band's hour-count is its duration. Calm = 0–1, Moderate = 1–2, High = 2–3.
struct StressTotals {
    let calmHours: Int
    let moderateHours: Int
    let highHours: Int

    init(hours: [DaytimeStress.HourPoint]) {
        var c = 0, m = 0, hi = 0
        for p in hours {
            guard let lvl = p.level else { continue }
            switch StressBand(score: lvl) {
            case .low:    c += 1
            case .medium: m += 1
            case .high:   hi += 1
            }
        }
        calmHours = c; moderateHours = m; highHours = hi
    }

    var total: Int { calmHours + moderateHours + highHours }

    /// 0...1 share of the scored day spent in each band (0 when no scored hours).
    func fraction(_ band: StressBand) -> Double {
        guard total > 0 else { return 0 }
        switch band {
        case .low:    return Double(calmHours) / Double(total)
        case .medium: return Double(moderateHours) / Double(total)
        case .high:   return Double(highHours) / Double(total)
        }
    }

    func hours(_ band: StressBand) -> Int {
        switch band {
        case .low:    return calmHours
        case .medium: return moderateHours
        case .high:   return highHours
        }
    }
}

// MARK: - Time in band

struct StressTotalsBar: View {
    let totals: StressTotals

    var body: some View {
        VStack(spacing: 14) {
            row("Calm", .low)
            row("Moderate", .medium)
            row("High", .high)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            String(localized: "Today's stress split: calm \(totals.calmHours)h, moderate \(totals.moderateHours)h, high \(totals.highHours)h.")
        )
    }

    private func row(_ title: LocalizedStringKey, _ band: StressBand) -> some View {
        let hours = totals.hours(band)
        return HStack(spacing: 10) {
            Circle().fill(hours > 0 ? band.verdict.fill : StrandPalette.surfaceInset).frame(width: 10, height: 10)
            Text(title)
                .foregroundStyle(hours > 0 ? band.verdict.ink : StrandPalette.textTertiary)
                .frame(width: 80, alignment: .leading)
            SleepBar(fraction: totals.fraction(band), color: band.verdict.fill, height: 8)
            Text("\(hours)h")
                .foregroundStyle(hours > 0 ? StrandPalette.textSecondary : StrandPalette.textTertiary)
                .frame(width: 36, alignment: .trailing)
        }
        .font(StrandFont.captionNumber)
    }
}
