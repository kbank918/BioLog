import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

/// The newest night's stages for a page other than Sleep: no arrows, no editing.
struct StagesCard: View {
    let model: SleepModel

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Stages", overline: "Last night", trailing: model.night.spanLabel)
            StageDetailView(night: model.night, intervals: model.intervals)
        }
    }
}

/// One night: the stage card and the notes about how far to trust it. The four stages, the heart rate and
/// the movement share one time line, so a finger sliding along the night reads all of them.
struct StageDetailView: View {
    let night: Night
    let intervals: [SleepInterval]
    @EnvironmentObject var repo: Repository

    @State private var nightHR: [HRBucket] = []
    @AppStorage(SleepChartStyle.storageKey) private var sleepChartStyleRaw = SleepChartStyle.classic.rawValue

    /// Stages with real times. Without them only the totals are known, so no minute can be pointed at.
    private var isTimed: Bool { (night.realSegments?.count ?? 0) >= 2 }

    var body: some View {
        let style = SleepChartStyle.resolve(sleepChartStyleRaw)
        let onTimeline = isTimed && style == .classic
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            NoopCard {
                if onTimeline {
                    StageTimeline(night: night, intervals: intervals, hr: nightHR, subtitle: inBedText)
                        .id(night.session.startTs)
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        header
                        if isTimed {
                            Hypnogram(intervals: intervals, height: NoopMetrics.chartHeight,
                                      showsStageAxis: false, showsHover: true,
                                      nightStart: night.onsetDate, showsTimeAxis: true,
                                      filled: style.isFilled, stagePalette: style.stagePalette)
                                .frame(height: NoopMetrics.chartHeight)
                        } else {
                            StageBand(night: night)
                        }
                        StageRows(stages: night.stages, palette: isTimed ? style.stagePalette : .noop)
                    }
                }
            }
            if !onTimeline, nightHR.count >= 2 {
                HeartRateCard(night: night, hr: nightHR).id(night.session.startTs)
            }
            if stageStagingIsLowConfidence(night) { stageLowConfidenceNote }
            if stageShowsIncompleteNote(night) { stageIncompleteNote }
            if let coverage = stageCoverage(night), coverage < HypnogramCoverage.minCoverage {
                stagePartialNote(coverage)
            }
            if repo.activeDeviceIsOura { ouraRawStagesNote }
        }
        .task(id: night.session.startTs) {
            nightHR = []
            nightHR = await repo.hrBuckets(from: night.session.effectiveStartTs, to: night.session.endTs,
                                           bucketSeconds: 60)
        }
    }

    private var inBedText: String {
        repo.activeDeviceIsOura && isTimed
            ? String(localized: "\(sleepDurationText(night.timeInBed)) in bed · raw on-device stages")
            : String(localized: "\(sleepDurationText(night.timeInBed)) in bed")
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Stage breakdown").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                Text(inBedText).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
            }
            Spacer(minLength: 8)
            Text(sleepDurationText(night.stages.asleep))
                .font(StrandFont.number(18)).foregroundStyle(StrandPalette.textPrimary)
                .accessibilityLabel(Text("\(sleepDurationText(night.stages.asleep)) asleep"))
        }
    }

    /// H9 — true when this night's staging is LOW-CONFIDENCE: a high-efficiency night (lots of measured
    /// sleep) whose restorative (deep+REM) share is implausibly low, which the EEG-free classifier is far
    /// more likely to have mis-staged than a genuine night with no deep or REM. Delegates to the engine's
    /// pure `ScoreConfidence.rest(...)` H9 overload (efficiency in [0,1], seconds for the totals) so the UI
    /// and the persisted Rest confidence agree by construction. Needs staged sleep + a real efficiency
    /// reading; a pooled/no-stage or unknown-efficiency night is never flagged (its base tier already
    /// reads honestly). (#H9)
    private func stageStagingIsLowConfidence(_ night: Night) -> Bool {
        let s = night.stages
        guard let effPct = night.efficiencyPct(days: repo.days) else { return false }
        return SleepView.isStagingLowConfidence(
            asleepMin: s.asleep, deepMin: s.deep, remMin: s.rem, efficiency: effPct / 100.0)
    }

    /// True when this night earns the "May be incomplete" caveat: staged on SPARSE motion coverage AND
    /// actually reading short (#345). `SleepView.stageSparseNoteApplies` carries the reasoning and is the
    /// single place the rule lives. Reads the day's REAL stored blocks (each carries the day's value), never
    /// the synthetic merged `session`; a nil flag (imported / pre-migration night) is never flagged.
    private func stageShowsIncompleteNote(_ night: Night) -> Bool {
        // Same shared gate as `SleepView.stageShowsIncompleteNote`, for the same reason this host already
        // borrows `isStagingLowConfidence` and `mainNightGroup`: the two screens render the same night and
        // must not disagree about whether it earns the caveat.
        SleepView.stageSparseNoteApplies(
            stagingSparse: night.sourceBlocks.contains { $0.stagingSparse == true },
            asleepMin: night.stages.asleep)
    }

    /// How much of this night's window its stage timeline actually accounts for, or nil when coverage is not
    /// a measurable question for the payloads it was built from (#1716). Same shared group accumulation as
    /// `SleepView.stageCoverage(_:)` — this host renders the same night and must not reach a different
    /// verdict about it. Mirror in Kotlin.
    private func stageCoverage(_ night: Night) -> Double? {
        let group = SleepView.mainNightGroup(night.sourceBlocks,
                                             habitualMidsleepSec: night.habitualMidsleepSec)
        return HypnogramCoverage.groupFraction(group.isEmpty ? night.sourceBlocks : group)
    }

    /// The H9 low-confidence note shown beneath the stage breakdown — a warning-tinted badge plus a
    /// one-line honest explanation. No faked stages, no tanked score; just a clear "treat this split with
    /// care" so a user doesn't read a likely staging miss as a real deep/REM drought. (#H9)
    private var stageLowConfidenceNote: some View {
        HStack(alignment: .top, spacing: 8) {
            SourceBadge("Low confidence", tint: StrandPalette.statusWarning)
            Text("This night scored high efficiency but very little deep or REM, more likely a staging estimate miss than a real restorative shortfall. The totals are kept as-is; read the split with care.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Low confidence staging. This night scored high efficiency but very little deep or REM, more likely an estimate miss than a real restorative shortfall.")
    }

    /// The sparse-coverage caveat: a night staged on thin motion data can under-detect and collapse a real
    /// night to a fraction ("slept 8h, shows 1h"). Honest + actionable — tells the user to make sure the
    /// strap fully synced. Distinct from the H9 note (an off deep/REM split, not a short total). (#345)
    private var stageIncompleteNote: some View {
        HStack(alignment: .top, spacing: 8) {
            SourceBadge("May be incomplete", tint: StrandPalette.statusWarning)
            Text("Motion data is missing or incomplete for this night, so the detected sleep window may be short. Sync the strap history if available.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 2)
        // `.combine` builds the a11y label from the badge + body Text (no separate localized string).
        .accessibilityElement(children: .combine)
    }

    /// The PARTIAL-TIMELINE caveat (#1716) — twin of `SleepView.stagePartialNote(_:)`, same copy and same
    /// floored percentage. Says that part of the night is MISSING, which is a different claim from the two
    /// notes above (a doubted split, and a night staged on thin motion). Changes no number.
    private func stagePartialNote(_ coverage: Double) -> some View {
        let pct = Int((coverage * 100).rounded(.down))
        return HStack(alignment: .top, spacing: 8) {
            SourceBadge("Partly recorded", tint: StrandPalette.statusWarning)
            Text("Only \(pct)% of this night's window has stage data. The stage totals cover only that part of the night.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
    }

    /// Honest caveat for an Oura-provided night: the stage split shown here is the ring's RAW on-device
    /// SleepNet classification, read straight off the BLE phase stream — NOT the adjusted stages the Oura
    /// app displays. The app post-processes the same night, so its Deep/REM run higher and its Awake lower;
    /// cross-checks put our Awake well above the app's. Surfaced so the breakdown isn't taken for the app's.
    private var ouraRawStagesNote: some View {
        HStack(alignment: .top, spacing: 8) {
            SourceBadge("Raw on-device stages", tint: StrandPalette.restColor)
            Text("This split is the ring's raw on-device classification read over Bluetooth, not the adjusted stages the Oura app shows. Expect more Awake and less Deep/REM here than in the Oura app for the same night.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Raw on-device stages. This split is the ring's raw on-device classification read over Bluetooth, not the adjusted stages the Oura app shows. Expect more awake and less deep or REM here than in the Oura app for the same night.")
    }
}

// MARK: - The night as one time line

/// A lane per stage, the heart rate and the movement under them, and each stage's total at the bottom. A tap or a
/// slide marks one moment through all of them and reads its time, heart rate and stage. A tap on a total picks that
/// stage out.
private struct StageTimeline: View {
    let night: Night
    let intervals: [SleepInterval]
    let hr: [HRBucket]
    let subtitle: String

    @State private var selected: SleepStage?
    /// Where the finger is: 0 at bedtime, 1 at wake time. The line stays where it was let go.
    @State private var scrub: Double?
    /// The names stand left of the tracks and grow with the text size, so every track starts at the same place.
    @ScaledMetric(relativeTo: .caption) private var gutter: CGFloat = 50

    init(night: Night, intervals: [SleepInterval], hr: [HRBucket], subtitle: String) {
        self.night = night; self.intervals = intervals; self.hr = hr; self.subtitle = subtitle
    }

    private let stages: [SleepStage] = [.awake, .rem, .light, .deep]

    var body: some View {
        let smooth = Hypnogram.displaySmoothed(intervals.sorted { $0.start < $1.start }, minDuration: 90)
        let slidable = hr.count >= 2
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(slidable ? "Stages and heart rate" : "Stage breakdown")
                        .font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                    Text(verbatim: subtitle).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                }
                Spacer(minLength: 8)
                if slidable {
                    NightReading(night: night, hr: hr, intervals: smooth, scrub: scrub)
                } else {
                    Text(verbatim: sleepDurationText(night.stages.asleep))
                        .font(StrandFont.number(18)).foregroundStyle(StrandPalette.textPrimary)
                        .accessibilityLabel(Text("\(sleepDurationText(night.stages.asleep)) asleep"))
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(stages, id: \.self) { stage in
                    lane(stage.label) {
                        StageTrack(parts: smooth.filter { $0.stage == stage }, span: nightSpanSeconds(night),
                                   color: selected == nil || selected == stage
                                       ? StrandPalette.sleepStageColor(stage) : StrandPalette.textTertiary.opacity(0.3))
                            .overlay { ScrubLine(at: scrub) }
                    }
                }
                if slidable {
                    NightHeartRate(night: night, hr: hr, shaded: smooth.filter { $0.stage == selected },
                                   gutter: gutter, scrub: scrub)
                }
                lane(String(localized: "Move")) {
                    if night.motionEpochs.count >= 2 {
                        MotionTrace(epochs: night.motionEpochs, height: 40, tint: StrandPalette.accent)
                            .overlay { ScrubLine(at: scrub) }
                    } else {
                        Text("No movement detail for this night")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    }
                }
                NightClockLabels(night: night, showsMiddle: false).padding(.leading, gutter).padding(.top, 4)
            }
            .onSlideAcross(leading: gutter, taps: true, isEnabled: slidable) { scrub = $0 }
            HStack(alignment: .top, spacing: 0) {
                ForEach(stages, id: \.self) { total($0) }
            }
        }
    }

    private func lane<Track: View>(_ name: String, @ViewBuilder track: () -> Track) -> some View {
        HStack(spacing: 0) {
            Text(verbatim: name).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.7).frame(width: gutter, alignment: .leading)
            track()
        }
        .accessibilityHidden(true)
    }

    /// A stage's share of the night. The colour square ties it to its lane.
    private func total(_ stage: SleepStage) -> some View {
        let minutes = night.stages.minutes(stage), percent = night.stages.percent(stage)
        let isSelected = selected == stage
        return Button { withAnimation(StrandMotion.fade) { selected = isSelected ? nil : stage } } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(StrandPalette.sleepStageColor(stage)).frame(width: 8, height: 8)
                    Text(verbatim: stage.label).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                }
                Text(verbatim: sleepDurationText(minutes)).font(StrandFont.number(16, weight: .bold))
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(verbatim: "\(percent)%").font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textSecondary)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(isSelected ? StrandPalette.surfaceInset : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stage.label): \(sleepDurationText(minutes)), \(percent) percent of the night")
        .accessibilityHint("Highlights this stage on the sleep chart")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// One stage through the night: a line for the whole night and a block where the stage was. One drawing, because a
/// broken night has hundreds of parts.
private struct StageTrack: View {
    let parts: [SleepInterval]
    let span: Double
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(StrandPalette.hairline))
            for part in parts {
                let width = min(size.width, max(2, CGFloat((part.end - part.start) / span) * size.width))
                let x = min(size.width - width, max(0, CGFloat(part.start / span) * size.width))
                ctx.fill(Path(roundedRect: CGRect(x: x, y: (size.height - 20) / 2, width: width, height: 20),
                              cornerRadius: min(5, width / 2)), with: .color(color))
            }
        }
        .frame(height: 34)
    }
}

/// The heart rate of a night whose stages have no times of their own.
private struct HeartRateCard: View {
    let night: Night
    let hr: [HRBucket]
    @State private var scrub: Double?
    private let gutter: CGFloat = 32

    init(night: Night, hr: [HRBucket]) { self.night = night; self.hr = hr }

    var body: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    Text("Heart rate").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                    Spacer(minLength: 8)
                    NightReading(night: night, hr: hr, intervals: [], scrub: scrub)
                }
                VStack(spacing: 0) {
                    NightHeartRate(night: night, hr: hr, shaded: [], gutter: gutter, scrub: scrub)
                    NightClockLabels(night: night, showsMiddle: false).padding(.leading, gutter)
                }
                .onSlideAcross(leading: gutter, taps: true) { scrub = $0 }
            }
        }
    }
}

private func averageHeartRate(_ hr: [HRBucket]) -> Int {
    Int((hr.map(\.bpm).reduce(0, +) / Double(max(1, hr.count))).rounded())
}

/// What the marked moment reads: its time and heart rate, and its stage. The night's average until one is marked.
private struct NightReading: View {
    let night: Night
    let hr: [HRBucket]
    let intervals: [SleepInterval]
    let scrub: Double?

    var body: some View {
        let seconds = scrub.map { $0 * nightSpanSeconds(night) }
        VStack(alignment: .trailing, spacing: 2) {
            Text(verbatim: reading(seconds)).font(StrandFont.number(15)).foregroundStyle(StrandPalette.textPrimary)
            Text(verbatim: detail(seconds)).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func reading(_ seconds: Double?) -> String {
        guard let seconds else { return "\(averageHeartRate(hr)) bpm" }
        let ts = night.session.effectiveStartTs + Int(seconds)
        return [Night.clockString(ts), nightHeartRate(hr, at: ts).map { "\($0) bpm" }].compactMap { $0 }.joined(separator: " · ")
    }

    private func detail(_ seconds: Double?) -> String {
        guard let seconds else { return String(localized: "Average") }
        return intervals.first { seconds >= $0.start && seconds < $0.end }?.stage.label ?? ""
    }
}

/// The night's heart rate on the lanes' own time axis. `shaded` is the stage picked out below.
private struct NightHeartRate: View {
    let night: Night
    let hr: [HRBucket]
    let shaded: [SleepInterval]
    let gutter: CGFloat
    let scrub: Double?

    var body: some View {
        let low = Int((hr.map(\.minBpm).min() ?? 40).rounded())
        let high = max(Int((hr.map(\.maxBpm).max() ?? 90).rounded()), low + 1)
        HStack(spacing: 0) {
            VStack(alignment: .leading) {
                Text(verbatim: "\(high)")
                Spacer(minLength: 0)
                Text(verbatim: "\(low)")
            }
            .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textSecondary)
            .padding(.vertical, 8)
            .frame(width: gutter, alignment: .leading)
            Canvas { ctx, size in draw(ctx, size, low: Double(low), high: Double(high)) }
                .overlay { ScrubLine(at: scrub) }
        }
        .frame(height: 110)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Heart rate during sleep")
        .accessibilityValue(Text("Low \(low) · Average \(averageHeartRate(hr)) · High \(high) bpm"))
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, low: Double, high: Double) {
        let onset = night.session.effectiveStartTs, span = nightSpanSeconds(night)
        // The line runs from the middle of the upper number to the middle of the lower one.
        let inset: CGFloat = 16
        func x(_ seconds: Double) -> CGFloat { min(size.width, max(0, CGFloat(seconds / span) * size.width)) }
        for part in shaded {
            let left = x(part.start)
            ctx.fill(Path(CGRect(x: left, y: 0, width: max(1, x(part.end) - left), height: size.height)),
                     with: .color(StrandPalette.accent.opacity(0.16)))
        }
        var line = Path()
        var last: Int?
        for bucket in hr {
            let point = CGPoint(x: x(Double(bucket.ts + 30 - onset)),
                                y: inset + (size.height - 2 * inset) * CGFloat(1 - (bucket.bpm - low) / (high - low)))
            // A minute without a reading is a gap, not a straight line.
            if let last, bucket.ts - last <= 60 { line.addLine(to: point) } else { line.move(to: point) }
            last = bucket.ts
        }
        ctx.stroke(line, with: .color(StrandPalette.accent), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
    }
}

/// The heart rate of the minute that holds `ts`, or nothing when the strap has no reading there.
func nightHeartRate(_ hr: [HRBucket], at ts: Int) -> Int? {
    guard let bucket = hr.last(where: { $0.ts <= ts }), ts - bucket.ts < 60 else { return nil }
    return Int(bucket.bpm.rounded())
}

private func nightSpanSeconds(_ night: Night) -> Double {
    max(1, Double(night.session.endTs - night.session.effectiveStartTs))
}

private struct ScrubLine: View {
    let at: Double?
    var body: some View {
        if let at {
            GeometryReader { geo in
                Rectangle().fill(StrandPalette.textPrimary)
                    .frame(width: 1.5, height: geo.size.height)
                    .position(x: geo.size.width * CGFloat(at), y: geo.size.height / 2)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct NightClockLabels: View {
    let night: Night
    let showsMiddle: Bool
    var body: some View {
        let start = night.session.effectiveStartTs, end = night.session.endTs
        HStack {
            Text(Night.clockString(start))
            Spacer()
            if showsMiddle {
                Text(Night.clockString(start + (end - start) / 2))
                Spacer()
            }
            Text(Night.clockString(end))
        }
        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
        .accessibilityHidden(true)
    }
}

// MARK: - A night with totals only

/// The stages in their usual order as one band: the lengths are real, the places in the night are not.
private struct StageBand: View {
    let night: Night
    var body: some View {
        let parts = night.intervals
        let total = max(1, parts.map(\.end).max() ?? 1)
        VStack(spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                        Rectangle().fill(StrandPalette.sleepStageColor(part.stage))
                            .frame(width: geo.size.width * CGFloat((part.end - part.start) / total))
                    }
                }
            }
            .frame(height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .accessibilityHidden(true)
            NightClockLabels(night: night, showsMiddle: true)
        }
    }
}

private struct StageRows: View {
    let stages: Stages
    let palette: SleepStagePalette
    var body: some View {
        VStack(spacing: 14) {
            ForEach([SleepStage.awake, .rem, .light, .deep], id: \.self) { stage in
                let minutes = stages.minutes(stage), percent = stages.percent(stage)
                let color = StrandPalette.sleepStageColor(stage, palette: palette)
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color).frame(width: 12, height: 12)
                    Text(verbatim: stage.label)
                        .font(StrandFont.overline)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .frame(width: 56, alignment: .leading)
                    Text("\(percent)%")
                        .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textSecondary)
                        .frame(width: 38, alignment: .leading)
                    SleepBar(fraction: stages.total > 0 ? minutes / stages.total : 0, color: color, height: 8)
                    Text(sleepDurationText(minutes))
                        .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textPrimary)
                        .frame(width: 60, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(stage.label): \(sleepDurationText(minutes)), \(percent) percent of the night")
            }
        }
    }
}

/// A filled track, with a thin mark where the wearer's usual value sits.
struct SleepBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 12
    var marker: Double?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(StrandPalette.surfaceInset)
                if fraction > 0 {
                    Capsule().fill(color)
                        .frame(width: max(height, geo.size.width * CGFloat(min(1, fraction))))
                }
                if let marker {
                    Rectangle().fill(StrandPalette.textPrimary).frame(width: 2)
                        .offset(x: max(0, geo.size.width * CGFloat(min(1, marker)) - 1))
                }
            }
        }
        .frame(height: height)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}

extension Stages {
    func minutes(_ stage: SleepStage) -> Double {
        switch stage {
        case .awake: return awake
        case .light: return light
        case .deep: return deep
        case .rem: return rem
        }
    }

    /// Whole percents that add up to 100 over the four stages.
    func percent(_ stage: SleepStage) -> Int {
        guard let p = StagePercentages.wholePercentages([awake, light, deep, rem]) else { return 0 }
        switch stage {
        case .awake: return p[0]
        case .light: return p[1]
        case .deep: return p[2]
        case .rem: return p[3]
        }
    }
}

/// "45m", "7h 52m".
func sleepDurationText(_ minutes: Double) -> String {
    let m = max(0, Int(minutes.rounded()))
    return m < 60 ? String(localized: "\(m)m") : String(localized: "\(m / 60)h \(m % 60)m")
}
