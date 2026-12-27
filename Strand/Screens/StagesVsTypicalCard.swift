import SwiftUI
import StrandDesign
import WhoopStore

/// Deep, REM and light sleep of one night, each with a mark at the wearer's own mean.
struct StagesVsTypicalCard: View {
    let model: SleepModel
    /// The night on screen; the newest one when a page does not browse nights.
    var night: Night?

    var body: some View {
        let s = (night ?? model.night).stages
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Stages vs typical", overline: "Selected night", trailing: String(localized: "marker = your mean"))
            NoopCard(tint: StrandPalette.restColor) {
                VStack(alignment: .leading, spacing: 14) {
                    row(.deep, s.deep, model.typicalDeepMin)
                    Divider().overlay(StrandPalette.hairline)
                    row(.rem, s.rem, model.typicalRemMin)
                    Divider().overlay(StrandPalette.hairline)
                    row(.light, s.light, model.typicalLightMin)
                }
            }
        }
    }

    private func row(_ stage: SleepStage, _ minutes: Double, _ mean: Double?) -> some View {
        let typical = mean.flatMap { $0 > 0 ? $0 : nil }
        let scale = max(1, max(minutes, typical ?? 0) * 1.18)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(stage.label).strandOverline()
                Spacer()
                Text(sleepDurationText(minutes)).font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textPrimary)
                if let typical {
                    Text("\(minutes >= typical ? "+" : "−")\(sleepDurationText(abs(minutes - typical))) vs typ")
                        .font(StrandFont.footnote)
                        .foregroundStyle(minutes >= typical ? StrandPalette.statusPositive : StrandPalette.statusWarning)
                }
            }
            SleepBar(fraction: minutes / scale, color: StrandPalette.sleepStageColor(stage),
                     marker: typical.map { $0 / scale })
        }
        .accessibilityElement(children: .combine)
    }
}
