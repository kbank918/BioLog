//  HealthTiles.swift
//  The small number boxes on Today's Health monitor and on Vitals.

import StrandAnalytics
import StrandDesign
import SwiftUI

struct HealthTile: Identifiable {
    let card: DashboardCard
    let value: String?
    var verdict: Verdict? = nil
    var note: String? = nil

    var id: String { card.rawValue }

    /// The boxes Today can show. Everything measured overnight and every weekly score lives on Vitals.
    static let choices: [DashboardCard] = [.stress, .steps, .calories, .stepsAverage30, .hydration, .coach]
    static let defaults: [DashboardCard] = [.stress, .steps, .calories]
    static let storageKey = "today.healthTiles"

    static func decode(_ raw: String) -> [DashboardCard] {
        let saved = raw.split(separator: ",").compactMap { DashboardCard(rawValue: String($0)) }
            .filter(choices.contains)
        return saved.isEmpty ? defaults : saved.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    static func encode(_ cards: [DashboardCard]) -> String { cards.map(\.rawValue).joined(separator: ",") }

    /// Stress names its band once it leaves Low, so the yellow or red dot is never the only sign.
    static func stress(_ score: Double?) -> HealthTile {
        guard let score else {
            return HealthTile(card: .stress, value: nil, note: String(localized: "Calibrating"))
        }
        let value = String(format: "%.1f", score)
        switch StressBand(score: score) {
        case .low: return HealthTile(card: .stress, value: value, verdict: .good)
        case .medium: return HealthTile(card: .stress, value: value, verdict: .watch, note: String(localized: "Medium"))
        case .high: return HealthTile(card: .stress, value: value, verdict: .bad, note: String(localized: "High"))
        }
    }

    static func fitnessAge(_ fitnessAge: Double, age: Int) -> HealthTile {
        let years = Int(fitnessAge.rounded()) - age
        let gap: String?
        if age <= 0 { gap = nil }
        else if years == 0 { gap = String(localized: "Same as your age") }
        else if years < 0 { gap = String(localized: "\(-years) yr younger") }
        else { gap = String(localized: "\(years) yr older") }
        return HealthTile(card: .fitnessAge,
                          value: String(localized: "\(fitnessAgeBoundSymbol(fitnessAge))\(Int(fitnessAge.rounded())) yrs"),
                          verdict: Verdict.fitnessAge(fitnessAge, age: age), note: gap)
    }
}

/// Three boxes to a row, two when the text is large. A box with a `route` opens that page; one without calls `onOpen`.
struct HealthTileRows: View {
    let tiles: [HealthTile]
    let route: (DashboardCard) -> TabRoute?
    var onOpen: (DashboardCard) -> Void = { _ in }

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let perRow = min(textSize > .large ? 2 : 3, max(tiles.count, 1))
        VStack(spacing: 8) {
            ForEach(Array(stride(from: 0, to: tiles.count, by: perRow)), id: \.self) { start in
                HStack(spacing: 8) {
                    ForEach(tiles[start..<min(start + perRow, tiles.count)]) { tile in
                        if let route = route(tile.card) {
                            NavigationLink(value: route) { box(tile) }
                        } else {
                            Button { onOpen(tile.card) } label: { box(tile) }
                        }
                    }
                    if tiles.count - start < perRow {
                        ForEach(0..<(perRow - (tiles.count - start)), id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(.plain)
    }

    private func box(_ tile: HealthTile) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(verbatim: tile.card.title).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                VerdictDot(tile.verdict)
            }
            if tile.card == .coach {
                Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 18))
                    .foregroundStyle(StrandPalette.accent)
            } else {
                Text(verbatim: tile.value ?? "—").font(StrandFont.number(18))
                    .foregroundStyle(tile.value == nil ? StrandPalette.textTertiary : StrandPalette.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            if let note = tile.note {
                Text(verbatim: note).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary).lineLimit(2)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 60, maxHeight: .infinity, alignment: .topLeading)
        .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [
            tile.card.title,
            tile.card == .coach ? nil : tile.value ?? String(localized: "No data"),
            tile.note,
        ].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityAddTraits(.isButton)
    }
}

extension BodyVitalReading {
    /// Inside your range is good, outside it is worth watching. A true SpO₂ reading under 90 % is bad.
    /// Uncalibrated counts are never judged.
    var verdict: Verdict? {
        if key == "spo2raw" || banding.band == .noData { return nil }
        if banding.band == .inRange { return .good }
        if key == "spo2", source != .noopComputed, let value, value < 90 { return .bad }
        return .watch
    }
}
