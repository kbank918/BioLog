#if !os(watchOS)
import SwiftUI

/// The "i" that opens an explanation. Long texts live behind it, not on the page.
public struct InfoButton: View {
    private let title: LocalizedStringKey
    private let info: String
    @State private var open = false

    public init(_ title: LocalizedStringKey, info: String) { self.title = title; self.info = info }

    public var body: some View {
        Button { open = true } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 17))
                .foregroundStyle(StrandPalette.textTertiary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -10)
        .accessibilityLabel(Text("About \(Text(title))"))
        .alert(Text(title), isPresented: $open) {
            Button("Close", role: .cancel) {}
        } message: {
            Text(verbatim: info)
        }
    }
}

public struct TitleWithInfo: View {
    private let title: LocalizedStringKey
    private let info: String?
    private let font: Font

    public init(_ title: LocalizedStringKey, info: String? = nil, font: Font = StrandFont.subhead) {
        self.title = title; self.info = info; self.font = font
    }

    public var body: some View {
        HStack(spacing: 0) {
            Text(title).font(font).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let info, !info.isEmpty { InfoButton(title, info: info) }
        }
    }
}

/// A settings group that is one line until it is tapped.
public struct SettingsCard<Content: View>: View {
    private let title: LocalizedStringKey
    private let icon: String
    private let info: String?
    private let status: String?
    private let content: () -> Content
    @State private var open: Bool

    public init(_ title: LocalizedStringKey, icon: String, info: String? = nil, status: String? = nil,
                startsOpen: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.icon = icon; self.info = info; self.status = status; self.content = content
        _open = State(initialValue: startsOpen)
    }

    public var body: some View {
        NoopCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Button(action: toggle) {
                        HStack(spacing: 12) {
                            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(StrandPalette.accent)
                                .frame(width: 24)
                            Text(title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                    }
                    .accessibilityValue(Text(open ? "Open" : "Closed"))
                    if open, let info, !info.isEmpty { InfoButton(title, info: info) }
                    Button(action: toggle) {
                        HStack(spacing: 8) {
                            Spacer(minLength: 8)
                            if let status {
                                Text(verbatim: status).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                            }
                            Image(systemName: "chevron.down").font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(StrandPalette.textTertiary)
                                .rotationEffect(.degrees(open ? 180 : 0))
                        }
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                    }
                    .layoutPriority(-1)   // it holds a Spacer, which would take half the row from the title
                    .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)
                if open {
                    VStack(alignment: .leading, spacing: 16) { content() }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 20)
                }
            }
        }
    }

    private func toggle() { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } }
}

/// The row of a card that opens another page.
public struct SettingsLinkLabel: View {
    private let title: LocalizedStringKey
    private let icon: String
    private let detail: LocalizedStringKey?

    public init(_ title: LocalizedStringKey, icon: String, detail: LocalizedStringKey? = nil) {
        self.title = title; self.icon = icon; self.detail = detail
    }

    public var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(StrandPalette.accent).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                if let detail { Text(detail).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary) }
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                .foregroundStyle(StrandPalette.textTertiary)
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }
}

public struct SettingsToggleRow: View {
    private let title: LocalizedStringKey
    private let info: String?
    @Binding private var isOn: Bool

    public init(_ title: LocalizedStringKey, info: String? = nil, isOn: Binding<Bool>) {
        self.title = title; self.info = info; _isOn = isOn
    }

    public var body: some View {
        HStack(spacing: 16) {
            TitleWithInfo(title, info: info)
            Spacer(minLength: 0)
            Toggle(isOn: $isOn) { Text(title) }.labelsHidden().tint(StrandPalette.accent)
        }
        .frame(minHeight: 44)
    }
}

public struct SettingsFormRow<Control: View>: View {
    private let title: LocalizedStringKey
    private let info: String?
    private let control: () -> Control

    public init(_ title: LocalizedStringKey, info: String? = nil, @ViewBuilder control: @escaping () -> Control) {
        self.title = title; self.info = info; self.control = control
    }

    public var body: some View {
        HStack(spacing: 16) {
            TitleWithInfo(title, info: info, font: StrandFont.body).frame(minWidth: 72, alignment: .leading)
            Spacer(minLength: 0)
            control().layoutPriority(1)
        }
        .frame(minHeight: 44)
    }
}

/// The quiet "Customize" line at the end of a page.
public struct CustomizeFooter: View {
    private let label: LocalizedStringKey
    private let action: () -> Void

    public init(_ label: LocalizedStringKey, action: @escaping () -> Void) { self.label = label; self.action = action }

    public var body: some View {
        Button(action: action) {
            Label("Customize", systemImage: "slider.horizontal.3")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}
#endif
