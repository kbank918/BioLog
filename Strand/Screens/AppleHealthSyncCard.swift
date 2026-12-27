#if os(iOS)
import SwiftUI
import StrandDesign

/// Apple Health, live: asks for permission once, then reads new data in and writes BioLog's strap data back.
struct AppleHealthSyncCard: View {
    @EnvironmentObject private var health: HealthKitBridge
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NoopCard(padding: 18) {
            VStack(alignment: .leading, spacing: NoopMetrics.cardInnerSpacing) {
                HStack(spacing: 10) {
                    Image(systemName: "heart.text.square.fill").font(.system(size: 18))
                        .foregroundStyle(StrandPalette.accent).frame(width: 24).accessibilityHidden(true)
                    TitleWithInfo("Apple Health",
                                  info: String(localized: "Read your heart rate, HRV, blood oxygen, respiratory rate, sleep, steps and energy straight from Apple Health, and write BioLog's strap data back: sleep with full stages, continuous heart rate, workouts, and nightly vitals. Everything stays on \(Platform.deviceNounPhrase)."),
                                  font: StrandFont.headline)
                }
                switch health.auth {
                case .unavailable:
                    note("Apple Health isn't available on \(Platform.deviceNounPhrase).")
                case .entitlementMissing:
                    // Decided by how the install was signed, so there is no permission here to turn on.
                    note("This install was signed without Apple's Health permission, so it can't connect directly. Import a Health export under Other sources, or let Shortcuts Export put your strap data into Health.")
                    NavigationLink { ShortcutExportSettingsView() } label: { Text("Shortcuts Export") }
                        .buttonStyle(NoopButtonStyle(.secondary, fullWidth: true))
                case .unknown, .denied:
                    NoopButton("Enable Apple Health", systemImage: "heart.fill", kind: .primary, fullWidth: true) {
                        Task {
                            await health.requestAuthorization()
                            await sync()
                        }
                    }
                    if health.auth == .denied {
                        note("If you don't see the prompt, enable BioLog under Settings › Health › Data Access & Devices.")
                    }
                case .authorized:
                    StatePill(health.syncing ? "Syncing" : "Connected", tone: .positive, pulsing: health.syncing)
                    if let last = health.lastSync {
                        note("Last synced \(relativeAgo(last.timeIntervalSince1970)).")
                    } else {
                        note("New strap data is written automatically, when iOS allows it.")
                    }
                    NoopButton("Sync now", systemImage: "arrow.triangle.2.circlepath", kind: .secondary, fullWidth: true) {
                        Task { await sync() }
                    }
                    .disabled(health.syncing)
                }
                if let error = health.lastError {
                    Text(error).font(StrandFont.footnote).foregroundStyle(StrandPalette.statusCritical)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sync() async {
        await HealthSyncRefreshCoordinator.run(
            sync: { await health.sync() },
            refresh: { await model.refreshAfterAppleHealthSync(authorized: health.auth == .authorized) }
        )
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif
