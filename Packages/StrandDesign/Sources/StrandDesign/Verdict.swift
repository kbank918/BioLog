import SwiftUI

/// The one colour rule of the app: green = good, yellow = careful, red = bad. A number with no good or
/// bad side keeps the one blue.
public enum Verdict: Sendable, Equatable {
    case good, watch, bad

    /// `good` and `watch` are the lowest values that still count as good or as careful.
    public static func at(_ value: Double?, good: Double, watch: Double) -> Verdict? {
        guard let value else { return nil }
        return value >= good ? .good : value >= watch ? .watch : .bad
    }

    public static func recovery(_ score: Double?) -> Verdict? { at(score, good: 67, watch: 34) }
    public static func sleep(_ score: Double?) -> Verdict? { at(score, good: 70, watch: 50) }

    public static func fitnessAge(_ fitnessAge: Double?, age: Int) -> Verdict? {
        guard let fitnessAge, age > 0 else { return nil }
        return Int(fitnessAge.rounded()) <= age ? .good : .watch
    }

    public static func vitality(_ vitality: Double?) -> Verdict? {
        vitality.map { $0.rounded() >= 50 ? .good : .watch }
    }
}

public extension Optional where Wrapped == Verdict {
    /// For shapes: rings, dots, bars.
    var fill: Color {
        switch self {
        case .good?:  return StrandPalette.recovery100
        case .watch?: return StrandPalette.recovery055
        case .bad?:   return StrandPalette.recovery000
        case nil:     return StrandPalette.effortColor
        }
    }

    /// For text: darker steps that read on a card.
    var ink: Color {
        switch self {
        case .good?:  return StrandPalette.statusPositive
        case .watch?: return StrandPalette.statusWarning
        case .bad?:   return StrandPalette.statusCritical
        case nil:     return StrandPalette.effortColor
        }
    }

    /// Said by VoiceOver, so the colour is never the only sign.
    var spoken: String {
        switch self {
        case .good?:  return "good"
        case .watch?: return "worth watching"
        case .bad?:   return "low"
        case nil:     return ""
        }
    }
}

public struct VerdictDot: View {
    private let verdict: Verdict?
    public init(_ verdict: Verdict?) { self.verdict = verdict }
    public var body: some View {
        if verdict != nil {
            Circle().fill(verdict.fill).frame(width: 10, height: 10).accessibilityHidden(true)
        }
    }
}

/// A few words about a number, with the verdict as a dot and in the colour of the words.
public struct VerdictNote: View {
    private let text: String
    private let verdict: Verdict?
    private let font: Font
    public init(_ text: String, _ verdict: Verdict?, font: Font = StrandFont.caption) {
        self.text = text; self.verdict = verdict; self.font = font
    }
    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if verdict != nil {
                Circle().fill(verdict.fill).frame(width: 8, height: 8).alignmentGuide(.firstTextBaseline) { $0.height }
                    .accessibilityHidden(true)
            }
            Text(verbatim: text).font(verdict != nil ? font.weight(.semibold) : font)
                .foregroundStyle(verdict != nil ? verdict.ink : StrandPalette.textSecondary)
        }
    }
}

/// A flat round bar filled to `fraction`, with the `target` stretch marked behind the fill.
public struct BarGauge: View {
    private let fraction: Double
    private let tint: Color
    private let height: CGFloat
    private let target: ClosedRange<Double>?
    public init(_ fraction: Double, tint: Color, height: CGFloat = 10, target: ClosedRange<Double>? = nil) {
        self.fraction = fraction; self.tint = tint; self.height = height; self.target = target
    }
    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                StrandPalette.surfaceInset
                if let target {
                    StrandPalette.textPrimary.opacity(0.16)
                        .frame(width: geo.size.width * (target.upperBound - target.lowerBound))
                        .offset(x: geo.size.width * target.lowerBound)
                }
                Capsule().fill(tint).frame(width: geo.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: height)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}

/// A page's main number: `notes` on the left, the number on the right, one bar under both. A nil `value` shows a dash.
public struct ScoreHero<Notes: View>: View {
    private let value: String?
    private let fraction: Double
    private let tint: Color
    private let unit: LocalizedStringKey?
    private let notes: Notes
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 60
    public init(_ value: String?, fraction: Double, tint: Color, unit: LocalizedStringKey? = nil,
                @ViewBuilder notes: () -> Notes) {
        self.value = value; self.fraction = fraction; self.tint = tint; self.unit = unit; self.notes = notes()
    }
    public var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                VStack(alignment: .leading, spacing: 4) { notes }.frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: value ?? "–").font(StrandFont.display(min(size, 84)))
                    .tracking(StrandFont.displayTracking(min(size, 84)))
                    .foregroundStyle(value == nil ? StrandPalette.textTertiary : StrandPalette.textPrimary)
                    .lineLimit(1).fixedSize()
                if let unit { Text(unit).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary) }
            }
            BarGauge(fraction, tint: tint, height: 12)
        }
    }
}
