#if !os(watchOS)
import SwiftUI

public struct DayMark: Equatable {
    public let text: String
    public let color: Color
    public init(text: String, color: Color) { self.text = text; self.color = color }
}

/// Day-key arithmetic for the calendar. Keys are `yyyy-MM-dd`, months `yyyy-MM`.
public enum MonthDays {
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    static func firstDay(of month: String) -> Date? {
        let parts = month.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, (1...12).contains(parts[1]) else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: 1))
    }

    /// Weeks of day keys, with nil for the cells before the 1st and after the last day. 1 = Sunday.
    public static func grid(month: String, firstWeekday: Int) -> [[String?]] {
        guard let first = firstDay(of: month), let days = calendar.range(of: .day, in: .month, for: first) else { return [] }
        let lead = (calendar.component(.weekday, from: first) - firstWeekday + 7) % 7
        var cells = [String?](repeating: nil, count: lead) + days.map { day -> String? in String(format: "%@-%02d", month, day) }
        while cells.count % 7 != 0 { cells.append(nil) }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<$0 + 7]) }
    }

    /// The newest marked day in the nearest month before or after `day` that has any.
    public static func adjacent(_ days: [String], from day: String, forward: Bool) -> String? {
        let month = day.prefix(7)
        let months = Set(days.map { $0.prefix(7) })
        guard let target = forward ? months.filter({ $0 > month }).min() : months.filter({ $0 < month }).max()
        else { return nil }
        return days.filter { $0.prefix(7) == target }.max()
    }

    static func title(of month: String) -> String {
        guard let first = firstDay(of: month) else { return month }
        let f = DateFormatter()
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("LLLL yyyy")
        return f.string(from: first)
    }

    /// Fits a day cell: thousands become "12.3k".
    public static func cellValue(_ value: Double, format: (Double) -> String) -> String {
        abs(value) >= 1000 ? String(format: "%.1fk", value / 1000) : format(value)
    }
}

/// One month of dated values. Tap a day to see it in `detail` below.
public struct MonthCalendar<Detail: View>: View {
    private let marks: [String: DayMark]
    private let detail: (String) -> Detail
    @State private var picked: String?

    public init(marks: [String: DayMark], @ViewBuilder detail: @escaping (String) -> Detail) {
        self.marks = marks; self.detail = detail
    }

    public var body: some View {
        if let day = picked.flatMap({ marks[$0] == nil ? nil : $0 }) ?? marks.keys.max() {
            VStack(spacing: NoopMetrics.gap) {
                NoopCard(padding: 12) { month(day) }
                detail(day)
            }
        }
    }

    private func month(_ day: String) -> some View {
        let month = String(day.prefix(7))
        let days = Array(marks.keys)
        let first = Calendar.current.firstWeekday
        let names = Calendar.current.shortStandaloneWeekdaySymbols
        return VStack(spacing: 4) {
            HStack {
                arrow("chevron.left", "Previous month", to: MonthDays.adjacent(days, from: day, forward: false))
                Text(verbatim: MonthDays.title(of: month)).font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary).frame(maxWidth: .infinity)
                arrow("chevron.right", "Next month", to: MonthDays.adjacent(days, from: day, forward: true))
            }
            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { i in
                    Text(verbatim: names[(first - 1 + i) % 7]).font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            ForEach(Array(MonthDays.grid(month: month, firstWeekday: first).enumerated()), id: \.offset) { _, week in
                HStack(spacing: 4) {
                    ForEach(0..<7, id: \.self) { i in cell(week[i], chosen: week[i] == day) }
                }
            }
        }
    }

    private func arrow(_ icon: String, _ label: LocalizedStringKey, to target: String?) -> some View {
        Button { picked = target } label: {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(StrandPalette.textPrimary.opacity(target == nil ? 0.3 : 1))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(target == nil)
        .accessibilityLabel(Text(label))
    }

    @ViewBuilder private func cell(_ key: String?, chosen: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        if let key, let mark = marks[key] {
            Button { picked = key } label: {
                VStack(spacing: 0) {
                    Text(verbatim: String(Int(key.suffix(2)) ?? 0)).font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                    Text(verbatim: mark.text).font(StrandFont.number(12)).foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(shape.fill(mark.color.opacity(0.18)))
                .overlay { if chosen { shape.strokeBorder(mark.color, lineWidth: 2) } }
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: "\(key), \(mark.text)"))
            .accessibilityAddTraits(chosen ? .isSelected : [])
        } else {
            Text(verbatim: key.map { String(Int($0.suffix(2)) ?? 0) } ?? "").font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .frame(maxWidth: .infinity, minHeight: 46)
        }
    }
}
#endif
