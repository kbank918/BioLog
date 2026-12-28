import SwiftUI

// MARK: - NOOP visual foundation
//
// These tokens describe the visual treatment used by NOOP's existing views. They deliberately
// contain no navigation, state, or domain semantics: screens keep their current hierarchy and data
// bindings, while cards, gauges, typography, and chrome share one maintainable source of truth.

public enum NoopVisualStyle {
    // BioLog "Calm Paper": warm paper, flat cards and one ink blue. Same hexes as the Android
    // `PaletteTokens.kt`.
    public static let canvas = Color(light: "#F7F5F2", dark: "#121110")
    public static let surface = Color(light: "#FFFFFF", dark: "#1C1A18")
    public static let surfaceTop = Color(light: "#FFFFFF", dark: "#24211E")
    public static let surfaceBottom = Color(light: "#FFFFFF", dark: "#1C1A18")
    public static let inset = Color(light: "#EFEBE5", dark: "#2A2724")

    // 8 digits = RRGGBBAA.
    public static let border = Color(light: "#1C19171F", dark: "#FFFFFF1F")
    public static let borderHighlight = Color(light: "#1C191733", dark: "#FFFFFF33")
    public static let divider = Color(light: "#1C19171F", dark: "#FFFFFF1F")

    public static let primaryText = Color(light: "#1C1917", dark: "#F5F3F0")
    public static let secondaryText = Color(light: "#57534E", dark: "#B8B2AC")
    public static let tertiaryText = Color(light: "#6B6560", dark: "#A29C96")

    // The names are kept from before the re-skin; the values are BioLog's blue.
    public static let mint = Color(light: "#2B4C7E", dark: "#8FB3E8")
    public static let mintDeep = Color(light: "#1F3A63", dark: "#5F7CA8")
    public static let mintGlow = Color(light: "#1F3A63", dark: "#B9D0F2")

    public static let cardRadius: CGFloat = 16
    public static let compactRadius: CGFloat = 12
    public static let pillRadius: CGFloat = 999
    public static let pagePadding: CGFloat = 16
    public static let cardPadding: CGFloat = 16
    public static let itemGap: CGFloat = 12
    public static let sectionGap: CGFloat = 16
}

/// The app's one card: a flat fill with round corners. No outline, no shadow, and a metric's colour never
/// colours its card.
public struct NoopPanelSurface: View {
    public var cornerRadius: CGFloat
    public var surfaceOpacity: Double

    // shortcut: tint and elevated do nothing since the cards went flat, remove them with the callers that still pass one.
    public init(
        tint: Color? = nil,
        cornerRadius: CGFloat = NoopVisualStyle.cardRadius,
        elevated: Bool = false,
        surfaceOpacity: Double = 1
    ) {
        self.cornerRadius = cornerRadius
        self.surfaceOpacity = surfaceOpacity
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(NoopVisualStyle.surface)
            .opacity(surfaceOpacity)
    }
}

/// The flat header of a sheet or split view: the card's fill with one line under it.
public struct NoopChromeSurface: View {
    public init() {}

    public var body: some View {
        NoopVisualStyle.surface.overlay(alignment: .bottom) {
            Rectangle().fill(NoopVisualStyle.divider).frame(height: 0.5)
        }
    }
}

public extension View {
    func noopPanel(
        tint: Color? = nil,
        cornerRadius: CGFloat = NoopVisualStyle.cardRadius,
        elevated: Bool = false,
        surfaceOpacity: Double = 1
    ) -> some View {
        background {
            NoopPanelSurface(
                tint: tint,
                cornerRadius: cornerRadius,
                elevated: elevated,
                surfaceOpacity: surfaceOpacity
            )
        }
    }
}
