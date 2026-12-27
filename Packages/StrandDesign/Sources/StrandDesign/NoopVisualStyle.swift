import SwiftUI

// MARK: - NOOP visual foundation
//
// These tokens describe the visual treatment used by NOOP's existing views. They deliberately
// contain no navigation, state, or domain semantics: screens keep their current hierarchy and data
// bindings, while cards, gauges, typography, and chrome share one maintainable source of truth.

public enum NoopVisualStyle {
    // BioLog: Light Clean canvas with white cards, Dark Pro canvas with navy cards. Same hexes as the
    // Android `PaletteTokens.kt`.
    public static let canvas = Color(light: "#F6F7FA", dark: "#0B0E14")
    public static let surface = Color(light: "#FFFFFF", dark: "#141923")
    public static let surfaceTop = Color(light: "#FFFFFF", dark: "#1B2130")
    public static let surfaceBottom = Color(light: "#FFFFFF", dark: "#141923")
    public static let inset = Color(light: "#ECEEF3", dark: "#232A39")

    // 8 digits = RRGGBBAA.
    public static let border = Color(light: "#0F172A14", dark: "#FFFFFF14")
    public static let borderHighlight = Color(light: "#0F172A33", dark: "#FFFFFF33")
    public static let divider = Color(light: "#0F172A14", dark: "#FFFFFF14")

    public static let primaryText = Color(light: "#0F172A", dark: "#F1F4F9")
    public static let secondaryText = Color(light: "#475063", dark: "#C3CBD8")
    public static let tertiaryText = Color(light: "#5B6474", dark: "#9AA5B6")

    // The names are kept from before the re-skin; the values are BioLog's blue.
    public static let mint = Color(light: "#2563EB", dark: "#60A5FA")
    public static let mintDeep = Color(light: "#1D4ED8", dark: "#1D4ED8")
    public static let mintGlow = Color(light: "#1D4ED8", dark: "#93C5FD")

    public static let cardRadius: CGFloat = 24
    public static let compactRadius: CGFloat = 16
    public static let pillRadius: CGFloat = 999
    public static let pagePadding: CGFloat = 16
    public static let cardPadding: CGFloat = 16
    public static let itemGap: CGFloat = 12
    public static let sectionGap: CGFloat = 16
}

/// Shared card/panel treatment: a solid surface on iOS, gradient and soft elevation elsewhere.
/// `tint` is intentionally faint so metric identity never turns the whole card into a coloured tile.
public struct NoopPanelSurface: View {
    public var tint: Color?
    public var cornerRadius: CGFloat
    public var elevated: Bool
    public var surfaceOpacity: Double
    @Environment(\.colorScheme) private var scheme

    public init(
        tint: Color? = nil,
        cornerRadius: CGFloat = NoopVisualStyle.cardRadius,
        elevated: Bool = false,
        surfaceOpacity: Double = 1
    ) {
        self.tint = tint
        self.cornerRadius = cornerRadius
        self.elevated = elevated
        self.surfaceOpacity = surfaceOpacity
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if os(iOS)
        // BioLog card: one flat fill, a hairline, and a soft shadow in light mode only. The tint is ignored
        // on purpose, so a metric's colour never colours its card.
        shape
            .fill(NoopVisualStyle.surface)
            .shadow(color: scheme == .light ? Color(hex: "#0F172A").opacity(0.05) : .clear, radius: 6, x: 0, y: 2)
            .overlay(shape.strokeBorder(NoopVisualStyle.border, lineWidth: 1))
            .opacity(surfaceOpacity)
        #else
        shape
            .fill(
                LinearGradient(
                    colors: [NoopVisualStyle.surfaceTop, NoopVisualStyle.surfaceBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay {
                if let tint {
                    shape.fill(
                        LinearGradient(
                            colors: [tint.opacity(0.055), tint.opacity(0.012), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [NoopVisualStyle.borderHighlight.opacity(0.72), NoopVisualStyle.border.opacity(0.52)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.8
                )
            )
            .shadow(
                color: scheme == .dark ? .black.opacity(elevated ? 0.34 : 0.18) : .black.opacity(0.10),
                radius: elevated ? 18 : 9,
                x: 0,
                y: elevated ? 10 : 5
            )
            .opacity(surfaceOpacity)
        #endif
    }
}

/// Shared edge-to-edge chrome for sheet and split-view headers. Unlike a card it has no
/// rounded outline or elevation, but it uses the same top-lit surface ramp and divider token.
public struct NoopChromeSurface: View {
    public init() {}

    public var body: some View {
        LinearGradient(
            colors: [NoopVisualStyle.surfaceTop, NoopVisualStyle.surfaceBottom],
            startPoint: .top,
            endPoint: .bottom
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(NoopVisualStyle.divider)
                .frame(height: 0.5)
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
