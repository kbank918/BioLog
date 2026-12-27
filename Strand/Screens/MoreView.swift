import SwiftUI
import StrandDesign

/// Everything that is not on the bottom bar, in one flat card.
struct MoreView: View {
    @AppStorage("noop.coachEnabled") private var coachEnabled = true

    private struct Row: Identifiable {
        let title: LocalizedStringKey
        let icon: String
        let route: TabRoute
        var id: TabRoute { route }
    }

    private var rows: [Row] {
        var rows = [Row(title: "Journal", icon: "pencil", route: .journal)]
        if coachEnabled { rows.append(Row(title: "Coach", icon: "sparkles", route: .coach)) }
        return rows + [
            Row(title: "Workouts", icon: "dumbbell.fill", route: .workouts),
            Row(title: "Lab Book", icon: "cross.case.fill", route: .labBook),
            Row(title: "Stress", icon: "leaf.fill", route: .stress),
            Row(title: "Alarms", icon: "alarm.fill", route: .alarms),
            Row(title: "Devices", icon: "dot.radiowaves.left.and.right", route: .devices),
            Row(title: "Data Sources", icon: "externaldrive.fill", route: .dataSources),
            Row(title: "Backup & Sync", icon: "arrow.triangle.2.circlepath", route: .backupSync),
            Row(title: "Settings", icon: "gearshape.fill", route: .settings),
        ]
    }

    var body: some View {
        ScreenScaffold(title: "More") {
            NoopCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                        if i > 0 { Divider().overlay(StrandPalette.hairline).padding(.leading, 58) }
                        NavigationLink(value: row.route) {
                            HStack(spacing: 14) {
                                Image(systemName: row.icon).font(.system(size: 18))
                                    .foregroundStyle(StrandPalette.accent).frame(width: 24)
                                Text(row.title).font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(StrandPalette.textTertiary)
                            }
                            .padding(.horizontal, 20)
                            .frame(minHeight: 56)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
