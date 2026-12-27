import SwiftUI
import StrandDesign

/// The strap-battery levers (#477). The first switch gates the others: `AppModel.applyPowerSaving()` reads
/// every value from `PuffinExperiment` and joins each one with it.
struct PowerSavingCard: View {
    @EnvironmentObject var model: AppModel
    var startsOpen = false

    @AppStorage(PuffinExperiment.powerSavingKey) private var powerSavingEnabled = false
    @AppStorage(PuffinExperiment.powerSavingBatteryPctKey) private var powerSavingPct = 20
    /// Stored the other way round, so the switch starts ON as soon as power saving is on.
    @AppStorage(PuffinExperiment.pauseHrvDisabledKey) private var pauseHrvDisabled = false
    @AppStorage(PuffinExperiment.lowRefreshKey) private var lowRefreshEnabled = false

    var body: some View {
        SettingsCard("Power saving", icon: "battery.25",
                     info: String(localized: "The strap keeps banking data on its own, so nothing is lost — BioLog just talks to it less often to help it last until you can charge it."),
                     startsOpen: startsOpen) {
            VStack(spacing: 0) {
                SettingsToggleRow("Power saving mode",
                                  info: String(localized: "Slows background strap-sync (every 45 min instead of 15) while your strap's battery is low. No data loss — the strap banks everything, so sync just batches into larger, less frequent pulls."),
                                  isOn: $powerSavingEnabled)
                    .onChangeCompat(of: powerSavingEnabled) { _ in model.applyPowerSaving() }
                if powerSavingEnabled {
                    rowDivider
                    HStack {
                        Text("Kick in at (strap battery)").font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Spacer()
                        Text(verbatim: "\(powerSavingPct)%").font(StrandFont.subhead).foregroundStyle(StrandPalette.accent)
                    }
                    // Applied when the finger lifts, so a drag does not restart the sync timer on every step.
                    Slider(value: Binding(get: { Double(powerSavingPct) }, set: { powerSavingPct = Int($0) }),
                           in: 10...35, step: 5,
                           onEditingChanged: { editing in if !editing { model.applyPowerSaving() } })
                        .tint(StrandPalette.accent)
                        .accessibilityLabel("Kick in at (strap battery)")
                    rowDivider
                    SettingsToggleRow("Pause HRV capture",
                                      info: String(localized: "While your strap's battery is low, stop the always-on background HRV stream — the biggest continuous drain on the strap. A Live screen still shows heart rate, and it re-arms automatically once the strap is charged."),
                                      isOn: Binding(get: { !pauseHrvDisabled }, set: { pauseHrvDisabled = !$0 }))
                        .onChangeCompat(of: pauseHrvDisabled) { _ in model.applyPowerSaving() }
                    rowDivider
                    SettingsToggleRow("Low refresh",
                                      info: String(localized: "Sync in the background every hour instead of every 15 minutes, whatever the strap's charge — fewer reconnections is the biggest saving on a WHOOP 4.0. Nothing is lost: the strap banks everything and hands it over in larger batches. Pull to sync still runs straight away, and live heart rate is untouched."),
                                      isOn: $lowRefreshEnabled)
                        .onChangeCompat(of: lowRefreshEnabled) { _ in model.applyPowerSaving() }
                }
            }
        }
    }

    private var rowDivider: some View { Divider().overlay(StrandPalette.hairline).padding(.vertical, 4) }
}

/// The Mac's sidebar page. On iPhone the card is in Settings.
struct PowerSavingView: View {
    var body: some View { ScreenScaffold(title: "Power saving") { PowerSavingCard(startsOpen: true) } }
}
