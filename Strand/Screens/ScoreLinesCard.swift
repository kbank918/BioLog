import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

/// The scopes of a trend chart. A week and a year are drawn as averages, so every scope stays readable.
enum ChartRange: String, CaseIterable, Identifiable {
    /// Only the resting-heart-rate page offers `hours`; the others show `scopes`.
    case hours, day, week, month, year
    static let scopes: [ChartRange] = [.day, .week, .month, .year]
    var id: String { rawValue }

    var label: String {
        switch self {
        case .hours: return String(localized: "Hrs")
        case .day: return String(localized: "Day")
        case .week: return String(localized: "Week")
        case .month: return String(localized: "Month")
        case .year: return String(localized: "Year")
        }
    }

    var longLabel: String {
        switch self {
        case .hours: return String(localized: "Heart rate, last 24 hours")
        case .day: return String(localized: "Last 7 days")
        case .week: return String(localized: "Last 8 weeks, weekly average")
        case .month: return String(localized: "Last 30 days")
        case .year: return String(localized: "Last 12 months, monthly average")
        }
    }

    /// The first day drawn when the newest is `latest`.
    func start(_ latest: String) -> String {
        switch self {
        case .hours: return latest
        case .day: return WeeklyDigestEngine.addDays(latest, -6)
        case .week: return WeeklyDigestEngine.addDays(bucket(latest), -49)
        case .month: return WeeklyDigestEngine.addDays(latest, -29)
        case .year: return Self.addMonths(latest, -11)
        }
    }

    /// The first day of the week, month or day that `day` is averaged into.
    func bucket(_ day: String) -> String {
        switch self {
        case .hours, .day, .month: return day
        case .week: return WeeklyDigestEngine.mondayOfWeek(containing: day) ?? day
        case .year: return Self.addMonths(day, 0)
        }
    }

    func next(_ day: String) -> String {
        switch self {
        case .hours, .day, .month: return WeeklyDigestEngine.addDays(day, 1)
        case .week: return WeeklyDigestEngine.addDays(day, 7)
        case .year: return Self.addMonths(day, 1)
        }
    }

    func axisLabel(_ day: String) -> String {
        guard let date = LabBookFormat.localMidnight(day) else { return day }
        return self == .year
            ? date.formatted(.dateTime.month(.abbreviated).year(.twoDigits))
            : date.formatted(.dateTime.day().month(.abbreviated))
    }

    /// The readings since `start` of the newest one.
    func window(_ readings: [(day: String, value: Double)]) -> [(day: String, value: Double)] {
        guard let latest = readings.map(\.day).max() else { return [] }
        let from = start(latest)
        return readings.filter { $0.day >= from }
    }

    /// One value per bucket, oldest first: the average of its readings.
    func averaged(_ readings: [(day: String, value: Double)]) -> [(day: String, value: Double)] {
        Dictionary(grouping: readings) { bucket($0.day) }
            .map { (day: $0.key, value: $0.value.map(\.value).reduce(0, +) / Double($0.value.count)) }
            .sorted { $0.day < $1.day }
    }

    /// The first of the month `n` months away.
    private static func addMonths(_ day: String, _ n: Int) -> String {
        guard let (year, month, _) = WeeklyDigestEngine.parseYMD(day) else { return day }
        let months = year * 12 + month - 1 + n
        return String(format: "%04d-%02d-01", months / 12, months % 12 + 1)
    }
}

/// One place on the time line. A day without a score keeps its place, so distances stay true.
struct ScoreSlot: Equatable {
    let day: String
    let recovery: Double?
    let strain: Double?
    var isEmpty: Bool { recovery == nil && strain == nil }

    static func slots(_ range: ChartRange, latest: String, days: [DailyMetric]) -> [ScoreSlot] {
        let from = range.start(latest)
        let shown = days.filter { $0.day >= from && $0.day <= latest }
        func line(_ value: (DailyMetric) -> Double?) -> [String: Double] {
            var values: [String: [Double]] = [:]
            for d in shown { if let v = value(d) { values[range.bucket(d.day), default: []].append(v) } }
            return values.mapValues { $0.reduce(0, +) / Double($0.count) }
        }
        let recovery = line { $0.recovery }, strain = line { $0.strain }
        var slots: [ScoreSlot] = []
        var day = from
        while day <= latest {
            slots.append(ScoreSlot(day: day, recovery: recovery[day], strain: strain[day]))
            let next = range.next(day)
            guard next > day else { break }
            day = next
        }
        guard let first = slots.firstIndex(where: { !$0.isEmpty }),
              let last = slots.lastIndex(where: { !$0.isEmpty }) else { return [] }
        return Array(slots[first...last])
    }
}

/// Recovery and Strain on one time line. Tap or slide to read one day.
struct ScoreLinesCard: View {
    let slots: [ScoreSlot]
    let range: ChartRange
    let effortScale: EffortScale
    @State private var picked: Int?

    private let pad: CGFloat = 8

    var body: some View {
        if slots.count >= 2 {
            let at = picked.flatMap { slots.indices.contains($0) ? slots[$0] : nil }
            let recovery = at.map(\.recovery) ?? mean(slots.compactMap(\.recovery))
            let strain = at.map(\.strain) ?? mean(slots.compactMap(\.strain))
            let period = at.map { range.axisLabel($0.day) } ?? String(localized: "Average · \(range.longLabel)")
            let strainText = strain.map { UnitFormatter.effortDisplay($0, scale: effortScale) } ?? "—"
            NoopCard {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Recovery · Strain").strandOverline()
                        Text(period).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    }
                    HStack(spacing: 0) {
                        key("Recovery", whole(recovery), StrandPalette.textPrimary, dot: Verdict.recovery(recovery).fill)
                        key("Strain", strainText, StrandPalette.effortColor, dot: nil)
                    }
                    HStack(spacing: NoopMetrics.space2) {
                        VStack(alignment: .trailing) {
                            Text(verbatim: "100"); Spacer(); Text(verbatim: "50"); Spacer(); Text(verbatim: "0")
                        }
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        GeometryReader { geo in
                            Canvas { ctx, size in draw(ctx, size) }
                                .contentShape(Rectangle())
                                .onTapGesture(coordinateSpace: .local) { point in
                                    let slot = nearest(Double((point.x - pad) / max(1, geo.size.width - 2 * pad)))
                                    picked = picked == slot ? nil : slot
                                }
                        }
                        .onSlideAcross(inset: pad) { picked = nearest($0) }
                    }
                    .frame(height: 180)
                    HStack {
                        Text(range.axisLabel(slots[0].day))
                        Spacer()
                        if slots.count > 2 {
                            Text(range.axisLabel(slots[(slots.count - 1) / 2].day))
                            Spacer()
                        }
                        Text(range.axisLabel(slots[slots.count - 1].day))
                    }
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                }
            }
            .onChangeCompat(of: slots) { _ in picked = nil }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Recovery · Strain"))
            .accessibilityValue(Text(verbatim: "\(period): \(whole(recovery)), \(strainText)"))
        }
    }

    private func key(_ label: LocalizedStringKey, _ value: String, _ color: Color, dot: Color?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                ZStack {
                    Capsule().fill(color).frame(width: 22, height: 2)
                    if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
                }
                Text(label).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
            }
            Text(value).font(StrandFont.number(26)).foregroundStyle(StrandPalette.textPrimary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        func x(_ i: Int) -> CGFloat { pad + (size.width - 2 * pad) * CGFloat(i) / CGFloat(slots.count - 1) }
        func y(_ v: Double) -> CGFloat { pad + (size.height - 2 * pad) * CGFloat(1 - min(1, max(0, v / 100))) }
        func rule(_ from: CGPoint, _ to: CGPoint) -> Path { Path { $0.move(to: from); $0.addLine(to: to) } }
        for v in [0.0, 50, 100] {
            ctx.stroke(rule(CGPoint(x: 0, y: y(v)), CGPoint(x: size.width, y: y(v))), with: .color(StrandPalette.hairline), lineWidth: 1)
        }
        if let picked, slots.indices.contains(picked) {
            ctx.stroke(rule(CGPoint(x: x(picked), y: 0), CGPoint(x: x(picked), y: size.height)),
                       with: .color(StrandPalette.hairlineStrong), lineWidth: 2)
        }
        func line(_ value: (ScoreSlot) -> Double?, _ color: Color, radius: CGFloat, dot: (Double) -> Color?) {
            let points = slots.enumerated().compactMap { i, s in value(s).map { (CGPoint(x: x(i), y: y($0)), $0) } }
            var path = Path()
            path.addLines(points.map { $0.0 })
            ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            for (p, v) in points {
                guard let fill = dot(v) else { continue }
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius)),
                         with: .color(fill))
            }
        }
        line({ $0.strain }, StrandPalette.effortColor, radius: 3) { _ in slots.count <= 12 ? StrandPalette.effortColor : nil }
        line({ $0.recovery }, StrandPalette.textPrimary, radius: 4) { Verdict.recovery($0).fill }
    }

    private func nearest(_ fraction: Double) -> Int {
        min(slots.count - 1, max(0, Int((fraction * Double(slots.count - 1)).rounded())))
    }

    private func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private func whole(_ value: Double?) -> String { value.map { "\(Int($0.rounded()))" } ?? "—" }
}
