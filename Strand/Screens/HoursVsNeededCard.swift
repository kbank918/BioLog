import SwiftUI
import StrandDesign
import WhoopStore

/// Last night's sleep against what it needed, and what that need is made of.
struct HoursVsNeededCard: View {
    let model: SleepModel

    var body: some View {
        if let last = model.trend.last {
            let slept = last.asleepMin / 60, need = max(0.1, last.needMin / 60)
            let percent = Int((slept / need * 100).rounded())
            let healthy = 7.0, strain = max(0, need - healthy), debt = max(0, last.debtMin / 60)
            let debtColor = sleepDebtVerdict(last.debtMin).fill
            NoopCard(tint: StrandPalette.restColor) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sleep").strandOverline()
                            Text("Hours vs Needed").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        }
                        Spacer()
                        arrow
                        Text("\(percent)%").font(StrandFont.number(18)).foregroundStyle(StrandPalette.restColor)
                    }
                    SleepBar(fraction: slept / need, color: StrandPalette.restColor)
                    GeometryReader { geo in
                        let unit = geo.size.width / CGFloat(healthy + strain + debt)
                        HStack(spacing: 0) {
                            Rectangle().fill(StrandPalette.metricPurple).frame(width: unit * CGFloat(healthy))
                            Rectangle().fill(StrandPalette.sleepLight).frame(width: unit * CGFloat(strain))
                            Rectangle().fill(debtColor).frame(width: unit * CGFloat(debt))
                        }
                    }
                    .frame(height: 8).clipShape(Capsule()).accessibilityHidden(true)
                    HStack(spacing: 14) {
                        SleepLegendDot("Healthy Min", StrandPalette.metricPurple)
                        SleepLegendDot("Strain", StrandPalette.sleepLight)
                        SleepLegendDot("Debt", debtColor)
                    }
                    Divider().overlay(StrandPalette.hairline)
                    ChartFooter([
                        ("Slept", String(format: "%.1f h", slept)),
                        ("Needed", String(format: "%.1f h", need)),
                        ("Debt", last.debtMin > 3 ? sleepDurationText(last.debtMin) : String(localized: "None")),
                    ])
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// Longer or shorter than the night before, when it differs by more than a quarter of an hour.
    @ViewBuilder private var arrow: some View {
        let hours = model.trend.suffix(2).map { $0.asleepMin / 60 }
        let change = hours.count == 2 ? hours[1] - hours[0] : 0
        if change > 0.25 {
            Image(systemName: "arrow.up").foregroundStyle(StrandPalette.statusPositive).accessibilityLabel("More than the night before")
        } else if change < -0.25 {
            Image(systemName: "arrow.down").foregroundStyle(StrandPalette.statusCritical).accessibilityLabel("Less than the night before")
        }
    }
}

struct SleepLegendDot: View {
    private let label: String
    private let color: Color
    init(_ label: String, _ color: Color) { self.label = label; self.color = color }
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
        }
    }
}
