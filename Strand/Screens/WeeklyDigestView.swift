import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore
import Foundation

// MARK: - Weekly Digest (#208)
//
// A deterministic, offline "week in review". Reads the local DailyMetric history
// from the Repository, pulls each tracked metric into a day→value map, and feeds
// WeeklyDigestEngine (pure, in StrandAnalytics) to produce a Monday-anchored
// summary: per-metric this-week mean + week-over-week delta + vs-baseline, the
// biggest movers, a strain-vs-recovery balance read, and 1–2 plain-English focal
// points. No AI, no network — the engine is fully deterministic and unit-tested.
//
// Two surfaces are exposed so the orchestrator can wire whichever it wants:
//   • `WeeklyDigestCard` — an embeddable card (drop into Today / Trends).
//   • `WeeklyDigestView` — a full ScreenScaffold screen (for a sidebar `.digest`
//      case). Both share `WeeklyDigestContent`, so they never drift.
//
// Framing is informational and non-clinical, consistent with the app DISCLAIMER.

// MARK: - Shared digest builder (pure glue over the engine)

enum WeeklyDigestSource {

    /// Build the digest for the week containing today's local day from a DailyMetric
    /// history. Extracts each tracked metric into a "yyyy-MM-dd"→value map and hands
    /// it to the pure engine.
    static func digest(from days: [DailyMetric],
                       anchorDay: String,
                       effortDisplayFactor: Double = UnitPrefs.currentEffortDisplayFactor()) -> WeeklyDigest {
        var charge: [String: Double] = [:]
        var effort: [String: Double] = [:]
        var rest: [String: Double] = [:]
        var rhr: [String: Double] = [:]
        var hrv: [String: Double] = [:]
        let restByDay = WhoopSleepModel.restByDay(days, days: days)
        for d in days {
            if let v = d.recovery { charge[d.day] = v }
            if let v = d.strain   { effort[d.day] = v }
            if let r = restByDay[d.day] { rest[d.day] = r }   // against its own night's need
            if let v = d.restingHr { rhr[d.day] = Double(v) }
            if let v = d.avgHrv    { hrv[d.day] = v }
        }
        return WeeklyDigestEngine.build(
            byMetric: [.charge: charge, .effort: effort, .rest: rest, .rhr: rhr, .hrv: hrv],
            anchorDay: anchorDay,
            effortDisplayFactor: effortDisplayFactor)
    }
}

// MARK: - Embeddable card

/// The weekly digest as a single card (for Today / Trends). Renders nothing
/// (an empty view) when there's no data this week, so it's safe to always place.
struct WeeklyDigestCard: View {
    @EnvironmentObject var repo: Repository

    var body: some View {
        let digest = WeeklyDigestSource.digest(from: repo.days, anchorDay: Repository.localDayKey(Date()))
        if digest.isEmpty {
            EmptyView()
        } else {
            // Content owns its own frosted cards (the domain score row + the signals
            // card), so it's no longer wrapped in an outer NoopCard — that would double
            // the frost. The compact flag trims it to the three headline scores.
            NoopCard { WeeklyDigestContent(digest: digest, compact: true) }
        }
    }
}

// MARK: - Full screen

/// The weekly digest as a full screen (for a sidebar `.digest` case).
struct WeeklyDigestView: View {
    @EnvironmentObject var repo: Repository

    var body: some View {
        ScreenScaffold(title: "Week in review",
                       subtitle: "Your Monday-to-Sunday, read in one glance.",
                       // PERF: chart-heavy column (per-score summary cards with gauges, the metric grid
                       // and the focal-points list, all inside WeeklyDigestContent). The LazyVStack path
                       // is byte-identical layout. The content is kept in its inner VStack(sectionGap=22)
                       // for pixel-identical spacing (the scaffold stack is 20pt), so the win is partial
                       // until those rows are promoted to direct children.
                       lazy: true) {
            if repo.days.isEmpty {
                ComingSoon(what: repo.loaded
                    ? "A weekly digest needs a few days of history. Wear your strap or import your WHOOP export in Data Sources."
                    : "Loading your history…")
            } else {
                let digest = WeeklyDigestSource.digest(from: repo.days, anchorDay: Repository.localDayKey(Date()))
                if digest.isEmpty {
                    DataPendingNote(
                        title: "No readings this week yet",
                        message: "Once this week has a day or two of data, your week-in-review appears here.")
                } else {
                    VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                        NoopCard { WeeklyDigestContent(digest: digest, compact: false) }
                    }
                }
            }
        }
    }
}

// MARK: - Localized metric names

extension WeeklyMetric {
    /// The display name in the current locale. `WeeklyMetric.label` is the English name the
    /// pure StrandAnalytics narration uses, so the UI resolves its own through the catalogue.
    var localizedName: String {
        switch self {
        case .charge: return String(localized: "Recovery")
        case .effort: return String(localized: "Strain")
        case .rest:   return String(localized: "Sleep")
        case .rhr:    return String(localized: "Resting HR")
        case .hrv:    return String(localized: "HRV")
        }
    }
}

// MARK: - Localized narration

extension BalanceRead {
    /// `sentence` in the current locale; `sentence` itself stays the English the package narrates.
    var localizedSentence: String {
        switch self {
        case .overreaching:
            return String(localized: "Your Strain outpaced your Recovery this week: you leaned into the red. Watch for a recovery dip.")
        case .balanced:
            return String(localized: "Strain and Recovery tracked together this week: a sustainable load.")
        case .underloaded:
            return String(localized: "You carried more Recovery than you spent this week: there's room to push if you want it.")
        case .insufficient:
            return String(localized: "Not enough Strain and Recovery days this week to read your balance.")
        }
    }
}

extension DigestFocalLine {
    /// `englishText` in the current locale, built from the line's values rather than by translating the
    /// English sentence.
    var localizedText: String {
        switch self {
        case let .mover(metric, direction, magnitude, goodness, thisAverage, lastAverage):
            let name = metric.localizedName
            let amount: String
            switch magnitude {
            case .percent(let p):
                amount = (Double(p) / 100).formatted(.percent.precision(.fractionLength(0)))
            case let .amount(value, unit):
                let number = value.formatted(.number.precision(.fractionLength(1)))
                amount = unit.isEmpty ? String(localized: "\(number) pts") : "\(number) \(unit)"
            }
            let core: String
            if direction > 0 {
                core = String(localized: "\(name) is up \(amount) week over week (avg \(thisAverage) vs \(lastAverage))")
            } else if direction < 0 {
                core = String(localized: "\(name) is down \(amount) week over week (avg \(thisAverage) vs \(lastAverage))")
            } else {
                core = String(localized: "\(name) is unchanged week over week (avg \(thisAverage) vs \(lastAverage))")
            }
            switch goodness {
            case 1:  return String(localized: "\(core), a good sign.")
            case -1: return String(localized: "\(core), worth a look.")
            default: return core + "."
            }
        case .balance(let b):
            return b.localizedSentence
        case .currentWeekSparse(let days):
            return days == 1
                ? String(localized: "Only 1 day into this week so far, too early to call a week-over-week trend yet.")
                : String(localized: "Only \(days) days into this week so far, too early to call a week-over-week trend yet.")
        case .previousWeekSparse(let days):
            return days == 1
                ? String(localized: "Last week only had 1 day of data, so week-over-week changes are rough, not a trend.")
                : String(localized: "Last week only had \(days) days of data, so week-over-week changes are rough, not a trend.")
        case .steadyRest(let sd):
            let spread = sd.formatted(.number.precision(.fractionLength(1)))
            return String(localized: "A steady week: Sleep held even (±\(spread) pts) and nothing moved much.")
        case .steady:
            return String(localized: "A steady week: no metric moved meaningfully from last week.")
        }
    }
}

// MARK: - Shared content

/// "21–27 Dec" or "Dec 21 – 27", in the order of the phone's region.
func weeklyDigestRangeLabel(_ digest: WeeklyDigest) -> String {
    guard let start = LabBookFormat.localMidnight(digest.weekStart),
          let end = LabBookFormat.localMidnight(digest.weekEnd), start < end
    else { return digest.weekStart }
    return (start..<end).formatted(.interval.day().month(.abbreviated).locale(AppLanguage.activeLocale))
}

/// The week's averages against the week before. `compact` keeps to the three scores; the full page adds
/// what stood out, HRV and resting heart rate.
struct WeeklyDigestContent: View {
    let digest: WeeklyDigest
    var compact: Bool = false

    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.whoop.rawValue
    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }

    var body: some View {
        let metrics: [WeeklyMetric] = compact ? [.charge, .effort, .rest] : [.charge, .effort, .rest, .hrv, .rhr]
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Week in review").strandOverline()
                    Text(weeklyDigestRangeLabel(digest)).font(StrandFont.title2).foregroundStyle(StrandPalette.textPrimary)
                }
                Spacer()
                Text("\(digest.daysWithData)/7 days")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .accessibilityLabel("\(digest.daysWithData) of 7 days had data this week")
            }
            if !compact, !digest.focalLines.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(digest.focalLines.enumerated()), id: \.offset) { _, line in focalRow(line.localizedText) }
                }
            }
            Divider().overlay(StrandPalette.hairline)
            VStack(spacing: 10) {
                ForEach(metrics.compactMap { digest.summary($0) }, id: \.metric.rawValue) { metricRow($0) }
            }
            if !compact { footer }
        }
    }

    // MARK: Focal row

    private func focalRow(_ line: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "sparkles")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.accent)
                .accessibilityHidden(true)
            Text(line)
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(line)
    }

    // MARK: Metric row (secondary signals)

    private func metricRow(_ s: WeeklyMetricSummary) -> some View {
        HStack(spacing: 12) {
            Text(s.metric.localizedName)
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
                .frame(width: 84, alignment: .leading)

            // This-week mean.
            Text(meanText(s, effortScale: effortScale))
                .font(StrandFont.bodyNumber)
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(minWidth: 56, alignment: .leading)

            Spacer(minLength: 8)

            // Week-over-week delta chip (color-coded by good/bad, not just up/down).
            deltaChip(s)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(rowAccessibility(s, effortScale: effortScale))
    }

    private func deltaChip(_ s: WeeklyMetricSummary) -> some View {
        let tone = chipTone(s)
        let arrow = s.wowDelta > 0 ? "arrow.up" : (s.wowDelta < 0 ? "arrow.down" : "minus")
        return HStack(spacing: 3) {
            Image(systemName: arrow)
                .font(.system(size: 9, weight: .bold))
                .accessibilityHidden(true)
            Text(deltaText(s))
                .font(StrandFont.captionNumber)
        }
        .foregroundStyle(tone)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tone.opacity(0.12), in: Capsule())
    }

    // MARK: Footer (full screen only)

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().overlay(StrandPalette.hairline)
            if let sd = digest.sleepConsistencySD {
                Text("Sleep steadiness: Sleep varied ±\(fmt1(sd)) pts night to night.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            Text(digest.balance.localizedSentence)
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Informational only, not medical advice.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
        }
    }

    // MARK: - Formatting

    private func meanText(_ s: WeeklyMetricSummary, effortScale: EffortScale) -> String {
        guard s.thisWeek.n > 0 else { return "—" }
        // #463/#268: Effort is STORED 0-100; render it on the user's chosen display scale WITH the
        // denominator ("4.6 / 21", "21.6 / 100") so VoiceOver never speaks a different number than the
        // visible gauge. Mirrors Android meanText(s, effortScale) byte-for-byte.
        if s.metric == .effort {
            return "\(UnitFormatter.effortDisplay(s.thisWeek.mean, scale: effortScale)) / \(UnitFormatter.effortScaleMax(effortScale))"
        }
        let v = Int(s.thisWeek.mean.rounded())
        return s.metric.unit.isEmpty ? "\(v)" : "\(v) \(s.metric.unit)"
    }

    private func deltaText(_ s: WeeklyMetricSummary) -> String {
        guard s.weekOverWeek.current.n > 0, s.weekOverWeek.previous.n > 0 else { return String(localized: "new") }
        // Always speak in percent so the chip's ↑/↓ + sign reads as a delta. A sub-1% mover
        // used to fall back to a bare "0.1" which, once the card prepended "−", looked like a
        // truncated number rather than a change.
        if let pct = s.weekOverWeek.pctChange {
            return abs(pct) >= 1 ? "\(Int(abs(pct).rounded()))%" : "<1%"
        }
        return "<1%"
    }

    /// Tone: good moves green, bad moves rose, flat/uncomparable grey — folding in
    /// each metric's `higherIsBetter` so a Resting-HR rise reads as a warning. A ROUGH comparison
    /// (either side thin, engine's `isRoughComparison`, the #463 fix) keeps its arrow + % but stays
    /// grey regardless of direction, so the chip can't frame a verdict off 1-2 days. Mirrors the
    /// Android WeeklyDigestCard.chipTone gate byte-for-byte.
    private func chipTone(_ s: WeeklyMetricSummary) -> Color {
        if WeeklyDigestChipStyle.neutralizesTone(s) { return StrandPalette.textTertiary }
        switch s.wowGoodness {
        case 1:  return StrandPalette.statusPositive
        case -1: return StrandPalette.statusCritical
        default: return StrandPalette.textTertiary
        }
    }

    private func rowAccessibility(_ s: WeeklyMetricSummary, effortScale: EffortScale) -> String {
        let mean = meanText(s, effortScale: effortScale)
        guard s.weekOverWeek.current.n > 0, s.weekOverWeek.previous.n > 0 else {
            return String(localized: "\(s.metric.localizedName): \(mean) this week, no comparison.")
        }
        // Whole-phrase variants per direction, then a whole-key wrapper per goodness frame, so
        // VoiceOver never hears a stitched half-English fragment.
        let delta = deltaText(s)
        let base: String
        if s.wowDelta > 0 {
            base = String(localized: "\(s.metric.localizedName): \(mean) this week, up \(delta) week over week")
        } else if s.wowDelta < 0 {
            base = String(localized: "\(s.metric.localizedName): \(mean) this week, down \(delta) week over week")
        } else {
            base = String(localized: "\(s.metric.localizedName): \(mean) this week, unchanged \(delta) week over week")
        }
        // A rough comparison drops the verdict framing too, so VoiceOver matches the neutral chip.
        if WeeklyDigestChipStyle.dropsVerdictFrame(s) { return String(localized: "\(base).") }
        switch s.wowGoodness {
        case 1:  return String(localized: "\(base), a good sign.")
        case -1: return String(localized: "\(base), worth a look.")
        default: return String(localized: "\(base).")
        }
    }

    private func fmt1(_ x: Double) -> String { String(format: "%.1f", x) }
}

// MARK: - Rough-comparison chip contract (#463, testable mirror of Android)

/// The display-side gate for a ROUGH week-over-week comparison (either side thin, engine's
/// `WeeklyMetricSummary.isRoughComparison`). Pulled out of the View's private helpers so it can be
/// pinned by a test without exposing the whole View: `chipTone`/`rowAccessibility` above delegate to
/// these, exactly as the Android WeeklyDigestCard chipTone/rowAccessibility gate on the same flag.
enum WeeklyDigestChipStyle {
    /// A rough comparison keeps its arrow + % but the chip stays grey regardless of direction, so it
    /// can't frame a green/rose verdict off 1-2 days (the #463 complaint).
    static func neutralizesTone(_ s: WeeklyMetricSummary) -> Bool { s.isRoughComparison }
    /// A rough comparison also drops the ", a good sign."/", worth a look." VoiceOver frame so the
    /// spoken row matches the neutral chip.
    static func dropsVerdictFrame(_ s: WeeklyMetricSummary) -> Bool { s.isRoughComparison }
}

#if DEBUG
private func previewDigest() -> WeeklyDigest {
    var charge: [String: Double] = [:], effort: [String: Double] = [:]
    var rest: [String: Double] = [:], hrv: [String: Double] = [:], rhr: [String: Double] = [:]
    // This week (Mon 2026-06-08 .. Sun 2026-06-14) trending up; last week lower.
    for (i, day) in (8...14).enumerated() {
        let k = String(format: "2026-06-%02d", day)
        charge[k] = 62 + Double(i) * 3
        effort[k] = 70 - Double(i)
        rest[k] = 82 + Double(i % 3)
        hrv[k] = 58 + Double(i)
        rhr[k] = 53 - Double(i % 2)
    }
    for day in 1...7 {
        let k = String(format: "2026-06-%02d", day)
        charge[k] = 55; effort[k] = 64; rest[k] = 80; hrv[k] = 52; rhr[k] = 55
    }
    return WeeklyDigestEngine.build(
        byMetric: [.charge: charge, .effort: effort, .rest: rest, .hrv: hrv, .rhr: rhr],
        anchorDay: "2026-06-13")
}

#Preview("Weekly digest – card") {
    WeeklyDigestContent(digest: previewDigest(), compact: true)
        .padding(24)
        .frame(width: 420)
        .background(StrandPalette.surfaceBase)
        .preferredColorScheme(.dark)
}

#Preview("Weekly digest – full") {
    ScrollView {
        WeeklyDigestContent(digest: previewDigest(), compact: false)
            .padding(24)
    }
    .frame(width: 520, height: 680)
    .background(StrandPalette.surfaceBase)
    .preferredColorScheme(.dark)
}
#endif
