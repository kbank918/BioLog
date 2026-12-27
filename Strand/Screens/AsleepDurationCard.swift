import SwiftUI
import StrandDesign
import WhoopStore

/// The last two weeks: hours asleep, and the debt each night began with.
struct AsleepDurationCard: View {
    let nights: [SleepTrendNight]

    var body: some View {
        let hours = nights.map { $0.asleepMin / 60 }, debt = nights.map(\.debtMin)
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Trend", overline: "Sleep", trailing: String(localized: "Last 14 days"))
            card("Hours asleep", String(localized: "Per night, trailing 14 days"), hours,
                 trailing: average(hours).map { String(localized: "\(hoursText($0)) avg") }, format: hoursText,
                 footer: [("Avg", average(hours).map(hoursText) ?? "—"), ("Min", hours.min().map(hoursText) ?? "—"),
                          ("Max", hours.max().map(hoursText) ?? "—"), ("Nights", "\(hours.count)")])
            card("Sleep Debt", String(localized: "Debt you went into each night with"), debt,
                 trailing: debt.last.map(sleepDurationText), format: sleepDurationText,
                 footer: [("Avg", average(debt).map(sleepDurationText) ?? "—"),
                          ("Max", debt.max().map(sleepDurationText) ?? "—"), ("Days", "\(debt.count)")])
        }
    }

    private func card(_ title: LocalizedStringKey, _ subtitle: String, _ values: [Double], trailing: String?,
                      format: @escaping (Double) -> String, footer: [(LocalizedStringKey, String)]) -> some View {
        let points = zip(nights, values).compactMap { night, value in
            LabBookFormat.localMidnight(night.day).map { TrendPoint(date: $0, value: value) }
        }
        return ChartCard(title: title, subtitle: subtitle, trailing: trailing, height: 160, chart: {
            if points.count >= 2 {
                TrendChart(points: points, gradient: Gradient(colors: [StrandPalette.restColor, StrandPalette.restColor]),
                           valueRange: 0...max(1, (values.max() ?? 0) * 1.1), showsBars: true, height: 160,
                           valueFormat: format)
            } else {
                Text("Not enough nights yet.")
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }, footer: { ChartFooter(footer) })
    }

    private func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private func hoursText(_ hours: Double) -> String { String(format: "%.1f h", hours) }
}
