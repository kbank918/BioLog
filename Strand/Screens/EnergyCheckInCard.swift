//  EnergyCheckInCard.swift
//  Today's optional check-in: energy from 1 to 10, plus four journal answers. No score reads any of it. One line
//  until tapped, so it asks without taking over the page.

import StrandDesign
import SwiftUI

/// Five words over the 1–10 scale, two steps each.
func energyWord(_ value: Int) -> String {
    [String(localized: "Drained"), String(localized: "Low"), String(localized: "Okay"),
     String(localized: "Good"), String(localized: "Great")][(min(max(value, 1), 10) + 1) / 2 - 1]
}

#if os(iOS)
struct EnergyCheckInCard: View {
    @EnvironmentObject private var repo: Repository

    /// Each saved as the answer to an existing journal question.
    private static let tags: [(label: LocalizedStringKey, question: String)] = [
        ("Magnesium", "Did you take magnesium?"),
        ("Hydrated", "Did you stay hydrated?"),
        ("Fatigue", "Did you feel fatigued?"),
        ("Headache", "Did you have a headache?"),
    ]

    @State private var energy: Int?
    @State private var yes: Set<String> = []
    @State private var imported: Set<String> = []
    @State private var open = false

    private var day: String { Repository.localDayKey(Date()) }
    private var word: String { energy.map(energyWord) ?? String(localized: "Slide to rate") }

    var body: some View {
        NoopCard(padding: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Button { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } } label: {
                    HStack {
                        Text("How is your energy?").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        Spacer(minLength: 8)
                        Text(verbatim: energy.map { "\($0)/10 · \(word)" } ?? word).font(StrandFont.bodyNumber)
                            .foregroundStyle(energy == nil ? StrandPalette.textSecondary : StrandPalette.textPrimary)
                        Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(StrandPalette.textTertiary).accessibilityHidden(true)
                    }
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(Text(open ? "Open" : "Closed"))
                if open { details }
            }
        }
        .task(id: "\(day)-\(repo.refreshSeq)") { await load() }
    }

    @ViewBuilder private var details: some View {
        Slider(value: Binding(get: { Double(energy ?? 5) }, set: { energy = Int($0.rounded()) }), in: 1...10, step: 1) {
            Text("How is your energy?")
        } onEditingChanged: { editing in
            guard !editing else { return }
            let rated = energy ?? 5
            energy = rated
            Task { await repo.saveEnergy(day: day, value: rated) }
        }
        .tint(energy == nil ? StrandPalette.surfaceInset : StrandPalette.accent)
        .accessibilityValue(Text(verbatim: energy.map { "\($0)/10, \(word)" } ?? word))
        HStack {
            Text(verbatim: "1")
            Spacer()
            Text(verbatim: "10")
        }
        .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textSecondary).accessibilityHidden(true)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
            ForEach(Self.tags, id: \.question) { tag in
                let question = JournalCatalogStore.whoopWording(tag.question, imported: imported)
                let on = yes.contains(question)
                Button {
                    if on { yes.remove(question) } else { yes.insert(question) }
                    Task { await repo.saveJournalAnswer(day: day, question: question, answeredYes: !on) }
                } label: {
                    Text(tag.label).font(StrandFont.subhead).lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(on ? StrandPalette.surfaceRaised : StrandPalette.textPrimary)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(on ? StrandPalette.textPrimary : StrandPalette.surfaceInset,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        HStack {
            Text("Optional. This never changes your scores.").font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textSecondary)
            Spacer(minLength: 8)
            NavigationLink(value: TabRoute.journal) {
                Text("Full journal").font(StrandFont.subhead).foregroundStyle(StrandPalette.accent)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func load() async {
        imported = Set(await repo.importedJournalEntries().map(\.question))
        energy = await repo.energy(day: day)
        yes = Set(await repo.nativeJournalAnswers(day: day).filter(\.value).keys)
    }
}
#endif
