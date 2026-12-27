import SwiftUI
import StrandDesign
import WhoopStore

/// Bedtimes and wake times as hours of a clock that starts in the evening: 22:30 is -1.5.
struct SleepSchedule: Equatable {
    struct Entry: Equatable { let wake: Int; let bedHour: Double; let wakeHour: Double }
    let nights: [Entry]

    init(_ spans: [(start: Int, end: Int)], calendar: Calendar = .current) {
        func hour(_ ts: Int) -> Double {
            let c = calendar.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(ts)))
            return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
        }
        nights = spans.map { span in
            let bed = hour(span.start)
            return Entry(wake: span.end, bedHour: bed > 12 ? bed - 24 : bed, wakeHour: hour(span.end))
        }
    }

    var typicalBed: Double { Self.mean(nights.map(\.bedHour)) }
    var typicalWake: Double { Self.mean(nights.map(\.wakeHour)) }
    /// How far a usual night strays from the usual times, in minutes.
    var spreadMin: Double { (Self.spread(nights.map(\.bedHour)) + Self.spread(nights.map(\.wakeHour))) / 2 * 60 }

    private static func mean(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }
    private static func spread(_ v: [Double]) -> Double {
        let m = mean(v)
        return mean(v.map { ($0 - m) * ($0 - m) }).squareRoot()
    }

    /// An hour of this clock as a time of day: -1.5 is 22:30.
    static func clock(_ hour: Double) -> String {
        let minutes = ((Int((hour * 60).rounded()) % 1440) + 1440) % 1440
        let day = Calendar.current.startOfDay(for: Date())
        let date = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) ?? day
        return AppClock.hourMinuteFormatter().string(from: date)
    }
}

/// When the last nights began and ended, against the usual times.
struct ConsistencyCard: View {
    let model: SleepModel

    private let top = -4.0, bottom = 18.0
    private let axis: CGFloat = 40

    var body: some View {
        let plan = SleepSchedule(model.nightSpans)
        // Two nights have no usual time yet.
        if plan.nights.count >= 3 {
            let score = model.consistency.latest.map { "\(Int(min(100, max(0, $0)).rounded()))%" } ?? "—"
            NoopCard(tint: StrandPalette.restColor) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Schedule").strandOverline()
                            Text("Bedtime & wake time").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                            Text("Sleep window over recent nights")
                                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        }
                        Spacer()
                        Text(score).font(StrandFont.number(18)).foregroundStyle(StrandPalette.restColor)
                    }
                    Canvas { ctx, size in draw(plan, ctx, size) }
                        .frame(height: 160)
                        .accessibilityLabel("Bedtime and wake time of the last \(plan.nights.count) nights")
                    HStack {
                        dayLabel(plan.nights[0])
                        Spacer()
                        dayLabel(plan.nights[plan.nights.count / 2])
                        Spacer()
                        dayLabel(plan.nights[plan.nights.count - 1])
                    }
                    .padding(.leading, axis)
                    HStack(spacing: 14) {
                        SleepLegendDot(String(localized: "Typical bedtime \(SleepSchedule.clock(plan.typicalBed))"), StrandPalette.sleepLight)
                        SleepLegendDot(String(localized: "Wake \(SleepSchedule.clock(plan.typicalWake))"), StrandPalette.restColor)
                    }
                    Divider().overlay(StrandPalette.hairline)
                    ChartFooter([("Score", score), ("Typical", "\(Int(plan.spreadMin.rounded())) min SD"),
                                 ("Nights", "\(plan.nights.count)")])
                }
            }
        }
    }

    private func dayLabel(_ entry: SleepSchedule.Entry) -> some View {
        Text(Date(timeIntervalSince1970: TimeInterval(entry.wake)), format: .dateTime.weekday())
            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
    }

    private func draw(_ plan: SleepSchedule, _ ctx: GraphicsContext, _ size: CGSize) {
        func y(_ hour: Double) -> CGFloat {
            min(size.height, max(0, size.height * CGFloat((hour - top) / (bottom - top))))
        }
        func rule(_ hour: Double) -> Path {
            Path { $0.move(to: CGPoint(x: axis, y: y(hour))); $0.addLine(to: CGPoint(x: size.width, y: y(hour))) }
        }
        for hour in stride(from: -4.0, through: 16.0, by: 4.0) {
            ctx.stroke(rule(hour), with: .color(StrandPalette.hairline), lineWidth: 1)
            ctx.draw(Text(verbatim: String(format: "%02d:00", (Int(hour) + 24) % 24)).font(.system(size: 10))
                .foregroundColor(StrandPalette.textTertiary),
                     at: CGPoint(x: 0, y: max(6, y(hour))), anchor: .leading)
        }
        let slot = (size.width - axis) / CGFloat(plan.nights.count), bar = max(4, slot * 0.6)
        for (i, night) in plan.nights.enumerated() {
            let from = y(min(night.bedHour, night.wakeHour)), to = y(max(night.bedHour, night.wakeHour))
            let rect = CGRect(x: axis + slot * (CGFloat(i) + 0.5) - bar / 2, y: from, width: bar, height: max(4, to - from))
            ctx.fill(Path(roundedRect: rect, cornerRadius: bar / 4), with: .color(StrandPalette.restColor.opacity(0.65)))
        }
        let dash = StrokeStyle(lineWidth: 1.5, dash: [6, 4])
        ctx.stroke(rule(plan.typicalBed), with: .color(StrandPalette.sleepLight), style: dash)
        ctx.stroke(rule(plan.typicalWake), with: .color(StrandPalette.restColor), style: dash)
    }
}
