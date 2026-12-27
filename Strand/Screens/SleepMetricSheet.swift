import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

/// The Sleep numbers that open their own history.
enum SleepDetail: String, Identifiable {
    case performance, efficiency, consistency, hoursVsNeeded, restorative, debt

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .performance: return "Sleep"
        case .efficiency: return "Efficiency"
        case .consistency: return "Consistency"
        case .hoursVsNeeded: return "Hours vs Needed"
        case .restorative: return "Restorative"
        case .debt: return "Sleep Debt"
        }
    }

    func metric(_ model: SleepModel) -> SleepModel.Metric {
        switch self {
        case .performance: return model.performance
        case .efficiency: return model.efficiency
        case .consistency: return model.consistency
        case .hoursVsNeeded: return model.hoursVsNeeded
        case .restorative: return model.restorative
        case .debt: return model.sleepDebt
        }
    }

    func text(_ value: Double) -> String {
        self == .debt ? sleepDurationText(value) : "\(Int(value.rounded()))%"
    }
}

/// One Sleep number over time.
struct SleepMetricSheet: View {
    let detail: SleepDetail
    let metric: SleepModel.Metric
    @Environment(\.dismiss) private var dismiss
    @State private var period = Period.month

    enum Period: Int, CaseIterable, Hashable {
        case week = 7, month = 30, threeMonths = 90, sixMonths = 180, year = 365, all = 0
        var label: String {
            switch self {
            case .week: return "W"
            case .month: return "M"
            case .threeMonths: return "3M"
            case .sixMonths: return "6M"
            case .year: return "1Y"
            case .all: return "ALL"
            }
        }
    }

    /// The values of the last `period` days, counted back from the newest one.
    static func points(_ metric: SleepModel.Metric, _ period: Period) -> [TrendPoint] {
        let all = zip(metric.days, metric.series).compactMap { day, value in
            LabBookFormat.localMidnight(day).map { TrendPoint(date: $0, value: value) }
        }
        guard period != .all, let newest = all.last?.date,
              let first = Calendar.current.date(byAdding: .day, value: 1 - period.rawValue, to: newest) else { return all }
        return all.filter { $0.date >= first }
    }

    var body: some View {
        let points = Self.points(metric, period)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                    SegmentedPillControl(Period.allCases, selection: $period, fillsAvailableWidth: true) { $0.label }
                    if points.count >= 2 {
                        chart(points)
                    } else {
                        Text("Not enough history in this range yet.")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                .padding(NoopMetrics.screenPadding)
            }
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
            .navigationTitle(detail.title)
            .liquidSheetDoneChrome { dismiss() }
        }
        #if os(iOS)
        .noopSheetPresentation(largeFirst: true)
        #else
        .frame(minWidth: 460, minHeight: 480)
        #endif
    }

    private func chart(_ points: [TrendPoint]) -> some View {
        let values = points.map(\.value)
        let low = values.min() ?? 0, high = values.max() ?? 1, average = values.reduce(0, +) / Double(values.count)
        let pad = max(1, (high - low) * 0.1)
        return NoopCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text(points[points.count - 1].date, format: .dateTime.weekday().day().month())
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    Spacer()
                    Text(detail.text(values[values.count - 1]))
                        .font(StrandFont.number(26)).foregroundStyle(StrandPalette.textPrimary)
                }
                TrendChart(points: points, gradient: Gradient(colors: [StrandPalette.accent, StrandPalette.accent]),
                           valueRange: max(0, low - pad)...(high + pad), height: NoopMetrics.chartHeight,
                           valueFormat: detail.text)
                Divider().overlay(StrandPalette.hairline)
                ChartFooter([("Min", detail.text(low)), ("Avg", detail.text(average)), ("Max", detail.text(high))])
            }
        }
    }
}
