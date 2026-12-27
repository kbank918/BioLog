import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

/// The numbers of the night: the debt it began with, then four tiles. A coloured dot says good, careful or
/// bad; a number with no good or bad side has none.
struct NightDetailCard: View {
    let model: SleepModel
    /// The night on screen, for its efficiency. The other tiles carry their own newest night.
    let night: Night?
    /// Opens a number's history. Without it the tiles are not buttons.
    var onOpen: ((SleepDetail) -> Void)?
    @EnvironmentObject var repo: Repository

    var body: some View {
        let efficiency = night?.efficiencyPct(days: repo.days)
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Night detail", trailing: String(localized: "vs typical"))
            tile(.debt, value: model.sleepDebt.latest.map(sleepDurationText) ?? "—",
                 caption: nightDetailDebtCaption(model.sleepDebt.latest, fromWhoop: model.sleepDebtFromWhoop),
                 verdict: sleepDebtVerdict(model.sleepDebt.latest))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: NoopMetrics.gap)],
                      alignment: .leading, spacing: NoopMetrics.gap) {
                percentTile(.efficiency, value: efficiency, verdict: Verdict.at(efficiency, good: 85, watch: 75))
                percentTile(.consistency, value: model.consistency.latest, verdict: Verdict.sleep(model.consistency.latest))
                percentTile(.hoursVsNeeded, value: model.hoursVsNeeded.latest,
                            verdict: Verdict.at(model.hoursVsNeeded.latest, good: 85, watch: 70))
                percentTile(.restorative, value: model.restorative.latest, verdict: nil)
            }
        }
    }

    private func percentTile(_ detail: SleepDetail, value: Double?, verdict: Verdict?) -> some View {
        let metric = detail.metric(model)
        return tile(detail, value: value.map { "\(Int($0.rounded()))%" } ?? "—",
                    caption: SleepModel.carriedMetricCaption(latestDay: metric.latestDay, latest: metric.latest)
                        ?? vsTypical(metric.latest, metric.typical),
                    verdict: verdict)
    }

    @ViewBuilder
    private func tile(_ detail: SleepDetail, value: String, caption: String, verdict: Verdict?) -> some View {
        let recent = Array(detail.metric(model).series.suffix(30))
        let card = NoopCard(padding: 14) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(detail.title).strandOverline().lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    VerdictDot(verdict)
                }
                Text(value).font(StrandFont.number(26)).foregroundStyle(StrandPalette.textPrimary).lineLimit(1)
                Text(caption).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                    .lineLimit(1).padding(.top, 2)
                if recent.count > 1 {
                    Sparkline(values: recent, gradient: Gradient(colors: [StrandPalette.accent, StrandPalette.accent]),
                              lineWidth: 1.5, showsArea: false, showsHead: false, showsHover: false)
                        .frame(height: 22).padding(.top, 8)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(verdict.spoken))
        if let onOpen {
            Button { onOpen(detail) } label: { card }
                .buttonStyle(LiquidPressStyle())
                .accessibilityHint("Shows its history")
        } else {
            card
        }
    }

    private func vsTypical(_ latest: Double?, _ typical: Double?) -> String {
        guard let latest, let typical, typical != 0 else { return String(localized: "vs typical - ") }
        let diff = latest - typical
        return String(localized: "\(diff >= 0 ? "+" : "−")\(Int(abs(diff).rounded()))% vs typical")
    }
}

func nightDetailDebtCaption(_ debt: Double?, fromWhoop: Bool = false) -> String {
    guard let debt else { return String(localized: "vs need") }
    // The figure comes from the WHOOP export, so it is named rather than judged against our own bands.
    if fromWhoop { return String(localized: "From WHOOP") }
    return debt < SleepDebt.onTargetBandMin ? String(localized: "On target") : String(localized: "Below need")
}

func sleepDebtVerdict(_ minutes: Double?) -> Verdict? {
    guard let minutes else { return nil }
    return minutes < SleepDebt.onTargetBandMin ? .good : minutes < 60 ? .watch : .bad
}
