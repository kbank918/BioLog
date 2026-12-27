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
