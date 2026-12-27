import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

/// One mood check-in a day and how it goes with HRV, Recovery and sleep. No score reads it, and a low mood is
/// never shown in red.
struct MindSection: View {
    @EnvironmentObject var repo: Repository
    @State private var mood: [(day: String, value: Double)]?
    @State private var editing = false

    /// Check-ins needed before mood is compared with anything.
    private static let minDays = 7

    var body: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                if let mood {
                    let today = mood.last { $0.day == Repository.localDayKey(Date()) }.map { Int($0.value.rounded()) }
                    if let today, !editing { answered(today) } else { ask(today) }
                    Divider().overlay(StrandPalette.hairline)
                    links(mood)
                } else {
                    Text("Reading your check-ins…").font(StrandFont.subhead).foregroundStyle(StrandPalette.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: repo.refreshSeq) { mood = await repo.moodSeries() }
    }

    private func ask(_ today: Int?) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            TitleWithInfo("How are you feeling today?",
                          info: String(localized: "One check-in per day; picking another face overwrites today's.") + "\n\n"
                              + String(localized: "Self-tracking, not a clinical assessment. If low mood persists, talk to a professional. You deserve support."),
                          font: StrandFont.headline)
            HStack(spacing: 0) {
                ForEach(MoodStore.scale, id: \.self) { value in
                    if value > MoodStore.scale.lowerBound { Spacer(minLength: 4) }
                    Button { save(value) } label: {
                        Text(verbatim: MoodStore.face(for: value)).font(StrandFont.number(22))
                            .frame(width: 48, height: 44)
                            .background(StrandPalette.surfaceInset, in: Capsule())
                            .overlay(Capsule().strokeBorder(today == value ? StrandPalette.hairlineStrong : StrandPalette.hairline,
                                                            lineWidth: today == value ? 2 : 1))
                    }
                    .buttonStyle(LiquidPressStyle())
                    .accessibilityLabel("\(MoodStore.label(for: value)), mood \(value) of 5")
                    .accessibilityAddTraits(today == value ? .isSelected : [])
                }
            }
        }
    }

    private func answered(_ today: Int) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: MoodStore.face(for: today)).font(StrandFont.number(26)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: MoodStore.label(for: today)).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                Text("Logged today").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Button("Edit") { editing = true }
                .font(StrandFont.caption).foregroundStyle(StrandPalette.accent)
                .frame(minWidth: 44, minHeight: 44)
                .buttonStyle(.plain)
                .accessibilityLabel("Edit today's mood")
        }
    }

    private func save(_ value: Int) {
        editing = false
        Task {
            await repo.saveMood(day: Repository.localDayKey(Date()), value: value)
            mood = await repo.moodSeries()
        }
    }

    // MARK: What goes with it

    @ViewBuilder private func links(_ mood: [(day: String, value: Double)]) -> some View {
        let left = Self.minDays - mood.count
        if left > 0 {
            footnote("Mood correlations unlock after \(Self.minDays) days of check-ins: \(left) more to go.")
        } else {
            let links = Self.links(repo.days, mood)
            if links.isEmpty { footnote("Not enough overlapping history to correlate mood with your body metrics yet.") }
            ForEach(Array(links.enumerated()), id: \.element.title) { place, link in
                if place > 0 { Divider().overlay(StrandPalette.hairline) }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(verbatim: link.title).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Spacer()
                        Text(verbatim: String(format: "r = %+.2f", link.corr.r)).font(StrandFont.captionNumber)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    footnote("\(Self.strength(link.corr.r)) \(Self.direction(link.corr.r)) relationship (n = \(link.corr.n)).")
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func footnote(_ text: LocalizedStringKey) -> some View {
        Text(text).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private static func links(_ days: [DailyMetric], _ mood: [(day: String, value: Double)]) -> [(title: String, corr: Correlation)] {
        func link(_ title: String, _ value: (DailyMetric) -> Double?) -> (title: String, corr: Correlation)? {
            let series = days.compactMap { d in value(d).map { (day: d.day, value: $0) } }
            return CorrelationEngine.pearson(CorrelationEngine.alignByDay(mood, series)).map { (title: title, corr: $0) }
        }
        return [link(String(localized: "Mood ↔ HRV")) { $0.avgHrv },
                link(String(localized: "Mood ↔ Recovery")) { $0.recovery },
                link(String(localized: "Mood ↔ Sleep duration")) { $0.totalSleepMin }].compactMap { $0 }
    }

    private static func direction(_ r: Double) -> String {
        r > 0 ? String(localized: "positive") : r < 0 ? String(localized: "negative") : String(localized: "flat")
    }

    private static func strength(_ r: Double) -> String {
        switch abs(r) {
        case ..<0.1: return String(localized: "No")
        case ..<0.3: return String(localized: "A weak")
        case ..<0.5: return String(localized: "A moderate")
        case ..<0.7: return String(localized: "A strong")
        default: return String(localized: "A very strong")
        }
    }
}
