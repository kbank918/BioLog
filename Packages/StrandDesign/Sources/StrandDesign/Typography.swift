import SwiftUI
import CoreText

// MARK: - Strand Typography (§9.2)
//
// Plus Jakarta Sans (four files in Resources, licence in ATTRIBUTION.md), the same sizes as the Android
// `NoopType`. Named styles follow the iPhone's text size. SF Mono is kept for logs.

public enum StrandFont {

    // MARK: Family

    /// Runs once, on the first font asked for: a package's fonts are not in the app's Info.plist.
    private static let registered: Void = {
        for face in ["Regular", "Medium", "SemiBold", "Bold"] {
            guard let url = Bundle.module.url(forResource: "PlusJakartaSans-\(face)", withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()

    private static func name(_ weight: Font.Weight) -> String {
        _ = registered
        switch weight {
        case .bold, .heavy, .black: return "PlusJakartaSans-Bold"
        case .semibold:             return "PlusJakartaSans-SemiBold"
        case .medium:               return "PlusJakartaSans-Medium"
        default:                    return "PlusJakartaSans-Regular"
        }
    }

    private static func text(_ size: CGFloat, _ weight: Font.Weight, _ style: Font.TextStyle) -> Font {
        .custom(name(weight), size: size, relativeTo: style)
    }

    // MARK: Scale

    /// A score's own number: bold. Use with `displayTracking(_:)`.
    public static func display(_ size: CGFloat = 72) -> Font { number(size, weight: .bold) }

    /// The tight tracking for big display numbers (≈ -0.04em).
    public static func displayTracking(_ size: CGFloat = 72) -> CGFloat { -size * 0.04 }

    public static func rounded(_ size: CGFloat, weight: Font.Weight = .bold) -> Font { number(size, weight: weight) }

    public static let title1 = text(30, .bold, .title)
    public static let title2 = text(20, .bold, .title2)
    public static let headline = text(16, .semibold, .headline)
    public static let body = text(15, .regular, .body)
    public static let subhead = text(14, .regular, .subheadline)
    public static let caption = text(13, .regular, .caption)
    public static let footnote = text(12, .regular, .footnote)

    /// A small label over a value or a group, in sentence case.
    public static let overline = text(13, .semibold, .caption)

    /// `overline` at another size, for a small container.
    public static func overlineScaled(_ size: CGFloat) -> Font { text(size, .semibold, .caption) }

    /// Mono 13 (SF Mono) — raw / log views. Tabular by nature.
    public static let mono = Font.system(size: 13, weight: .regular, design: .monospaced)

    // MARK: Numbers

    /// A number at an arbitrary size, which does not follow the text size setting.
    public static func number(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .custom(name(weight), fixedSize: size)
    }

    /// A running clock: digits of equal width, so it does not shake every second. This font's equal-width 1
    /// has a foot, so other numbers use the plain digits.
    public static func clock(_ size: CGFloat) -> Font { number(size).monospacedDigit() }

    public static let bodyNumber = text(15, .medium, .body)
    public static let captionNumber = text(12, .medium, .caption)

    /// Mono at an arbitrary size.
    public static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

// MARK: - Text helpers

public extension Text {
    /// Style as a small label over a value or a group.
    func strandOverline() -> some View {
        self.font(StrandFont.overline)
            .foregroundStyle(StrandPalette.textSecondary)
    }
}

public extension View {
    /// Convenience: an overline-styled label string.
    static func strandOverline(_ string: String) -> some View {
        Text(string).strandOverline()
    }
}

#if DEBUG
#Preview("Typography") {
    ScrollView {
        VStack(alignment: .leading, spacing: 18) {
            Text("88").font(StrandFont.display(72)).tracking(StrandFont.displayTracking(72)).foregroundStyle(StrandPalette.textPrimary)
            Text("Title 1 / Bold 30").font(StrandFont.title1).foregroundStyle(StrandPalette.textPrimary)
            Text("Title 2 / Bold 20").font(StrandFont.title2).foregroundStyle(StrandPalette.textPrimary)
            Text("Headline / Semibold 16").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
            Text("Body / Regular 15 — the thread of you, read in full.")
                .font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
            Text("Subhead 14").font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
            Text("Caption 13").font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            Text("Footnote 12").font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            Text("Overline").strandOverline()
            Text("0xAA 41 00 1c crc32=f3a1  mono 13").font(StrandFont.mono).foregroundStyle(StrandPalette.textSecondary)
            HStack(spacing: 4) {
                Text("HRV").font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                Text("62").font(StrandFont.bodyNumber).foregroundStyle(StrandPalette.textPrimary)
                Text("ms").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .frame(width: 520, height: 620)
    .background(StrandPalette.surfaceBase)
    .preferredColorScheme(.dark)
}
#endif
