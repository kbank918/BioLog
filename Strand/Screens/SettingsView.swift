import SwiftUI
#if os(macOS)
import AppKit
#endif
#if os(iOS)
import UIKit
#endif
import UniformTypeIdentifiers
import StrandDesign
import StrandAnalytics
import WhoopStore

/// Settings: one closed card per subject, in the same order as BioLog on Android.
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var profile: ProfileStore
    @EnvironmentObject var behavior: BehaviorStore

    @AppStorage(DayCycleMode.storageKey) private var dayCycleModeRaw = DayCycleMode.sleepOnset.rawValue
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    @AppStorage(UnitPrefs.skinTempDisplayKey) private var skinTempDisplayRaw = ""
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.whoop.rawValue

    @AppStorage(AppearanceMode.storageKey) private var appearanceRaw = AppearanceMode.system.rawValue
    @AppStorage(ClockFormatPreference.defaultsKey) private var clockFormatRaw = ClockFormatPreference.system.rawValue
    @AppStorage("appIcon.alt") private var useNavyIcon = false
    @AppStorage(QuietMotionPrefs.enabledKey) private var quietMotion = false

    @AppStorage(AppModel.cycleAwarenessKey) private var cycleAwareness = false
    @AppStorage(AppModel.cycleAwarenessHiddenKey) private var cycleHidden = false
    @AppStorage(HydrationStore.enabledKey) private var hydrationEnabled = false
    @AppStorage(PuffinExperiment.autoDetectWorkoutsKey) private var autoDetectWorkoutsEnabled = true
    @AppStorage(PuffinExperiment.journalReminderKey) private var journalReminderEnabled = true
    @AppStorage("workoutKeepScreenOn") private var workoutKeepScreenOn = false
    @AppStorage("noop.coachEnabled") private var coachEnabled = true

    @AppStorage(UnitPrefs.liveActivityKey) private var liveActivityEnabled = true
    @AppStorage(UnitPrefs.liftLiveActivityKey) private var liftLiveActivityEnabled = true
    @AppStorage(UnitPrefs.syncLiveActivityKey) private var syncLiveActivityEnabled = true

    @AppStorage("selectedWhoopModel") private var selectedWhoopModelRaw = WhoopModel.whoop4.rawValue
    @AppStorage(PuffinExperiment.experimentalSleepV2Key) private var experimentalSleepV2Enabled = true
    @AppStorage(PuffinExperiment.motionAwareWakeKey) private var motionAwareWakeEnabled = false
    @AppStorage(PuffinExperiment.spo2CandidateDisplayKey) private var spo2CandidateDisplayEnabled = false
    @AppStorage(PuffinExperiment.stressPersonalBaselineKey) private var stressPersonalBaseline = false
    @AppStorage(AppModel.ouraAllDayLiveHRKey) private var ouraAllDayLiveHREnabled = false

    @State private var showStepsCalibration = false
    @State private var showWhatsNew = false
    @State private var showScoringGuide = false
    @State private var showHowItWorks = false
    @State private var showDiagnostics = false
    @State private var rawCsvBusy = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false

    var body: some View {
        ScreenScaffold(title: "Settings") {
            VStack(spacing: 10) {
                #if os(macOS)
                MacProfileCard()
                #endif
                StrapSettingsCard()
                heartRateCard
                unitsCard
                appearanceCard
                wellnessCard
                PowerSavingCard()
                NoopCard(padding: 0) {
                    NavigationLink { AutomationsView() } label: { SettingsLinkLabel("Automations", icon: "bolt.fill") }
                        .buttonStyle(.plain)
                }
                #if os(iOS)
                notificationsCard
                #endif
                advancedCard
                aboutCard
            }
        }
        .alert(alertTitle, isPresented: $showAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(alertMessage)
        }
        .sheet(isPresented: $showWhatsNew) { WhatsNewView(onClose: { showWhatsNew = false }) }
        .sheet(isPresented: $showScoringGuide) { ScoringGuideView(onClose: { showScoringGuide = false }) }
        .sheet(isPresented: $showHowItWorks) { HowNoopWorksView(onClose: { showHowItWorks = false }) }
        .sheet(isPresented: $showStepsCalibration) {
            StepsCalibrationSheet(repo: model.repo, onClose: { showStepsCalibration = false })
                .environmentObject(profile)
        }
        #if os(iOS)
        .sheet(isPresented: $showDiagnostics) { DiagnosticsSheet(onClose: { showDiagnostics = false }) }
        #endif
    }

    // MARK: - Heart rate and steps

    private var heartRateCard: some View {
        SettingsCard("Heart rate and steps", icon: "heart",
                     info: String(localized: "These set your heart-rate zones, calorie estimates and step count. On the 1st of each month the app checks your max heart rate and your average resting heart rate, and moves the zones with them. The max goes up when activities on two different days come within 5 bpm of the same peak, so one wrong reading cannot change it, and an old peak slowly counts for less, about 1 bpm a year. Use − and + to set your own, and step back to the automatic number to make it automatic again.")) {
            VStack(spacing: 0) {
                SettingsFormRow("Max heart rate") {
                    VStack(alignment: .trailing, spacing: 2) {
                        StepperField(label: String(localized: "Max heart rate"), value: "\(profile.hrMax)", unit: "bpm",
                                     up: { profile.stepHRMax(by: 1) }, down: { profile.stepHRMax(by: -1) })
                        Text(profile.hrMaxOverride > 0 ? "Set by you"
                             : profile.hrMaxKnown != nil ? "Auto, from your activities" : "Auto, from your age")
                            .font(StrandFont.footnote)
                            .foregroundStyle(profile.hrMaxOverride > 0 ? StrandPalette.accent : StrandPalette.textTertiary)
                    }
                    .padding(.vertical, 4)
                }
                rowDivider
                if !profile.hasCustomHRZones {
                    HRZoneStrip(zoneSet: profile.hrZoneSet, resting: profile.hrRestMonth)
                    rowDivider
                }
                SettingsToggleRow("Custom HR zones",
                                  info: String(localized: "Set the BPM where each zone begins. Turn off to let the app set them again."),
                                  isOn: Binding(get: { profile.hasCustomHRZones },
                                                set: { profile.setCustomHRZonesEnabled($0) }))
                if profile.hasCustomHRZones {
                    ForEach(Array(profile.hrZoneThresholds.enumerated()), id: \.offset) { index, bpm in
                        rowDivider
                        SettingsFormRow("Zone \(index + 1) starts") {
                            StepperField(label: String(localized: "Zone \(index + 1) starts"), value: "\(bpm)", unit: "bpm",
                                         up: { profile.stepHRZoneThreshold(at: index, up: true) },
                                         down: { profile.stepHRZoneThreshold(at: index, up: false) })
                        }
                    }
                }
                rowDivider
                SettingsFormRow("Step calibration",
                                info: String(localized: "Counter ticks per step for a WHOOP 5/MG's own step counter. Leave at 1.0 unless your steps consistently read high. Walk a known 1,000 steps and divide BioLog's count by the real count to get your value.")) {
                    StepperField(label: String(localized: "Step calibration"),
                                 value: String(format: "%.1f", profile.stepTicksPerStep),
                                 up: { profile.stepTicksPerStep = ProfileStore.steppedStepScale(profile.stepTicksPerStep, up: true) },
                                 down: { profile.stepTicksPerStep = ProfileStore.steppedStepScale(profile.stepTicksPerStep, up: false) })
                }
                rowDivider
                SettingsFormRow("Steps estimate",
                                info: String(localized: "For a WHOOP 4.0, which sends no step count: BioLog estimates steps from motion, calibrated to your phone. Tap to see how close it is and adjust it.")) {
                    Button { showStepsCalibration = true } label: {
                        HStack(spacing: 8) {
                            Text(verbatim: stepsSummary).font(StrandFont.footnote)
                                .foregroundStyle(profile.stepsManualCoefficient > 0 ? StrandPalette.accent : StrandPalette.textTertiary)
                            chevron
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Steps estimate calibration. \(stepsSummary). Opens the calibration screen.")
                }
            }
        }
    }

    private var stepsSummary: String {
        if profile.stepsManualCoefficient > 0 { return String(localized: "Manual") }
        if profile.stepsCalibrationCoefficient > 0 {
            return String(localized: "Auto · \(StepsCalibrationFormat.confidenceLabel(profile.stepsCalibrationConfidence)) confidence")
        }
        return String(localized: "Not calibrated")
    }

    // MARK: - Units and day

    private var unitsCard: some View {
        SettingsCard("Units and day", icon: "ruler",
                     info: String(localized: "Choose body measurements and exercise distance separately. Your data is always stored the same way; these settings only change its display.")) {
            VStack(spacing: 0) {
                SettingsFormRow("Day starts",
                                info: dayCycleModeRaw == DayCycleMode.midnight.rawValue
                                    ? String(localized: "Uses a conventional local calendar day from 00:00 to 00:00.")
                                    : String(localized: "Default. The cycle follows the beginning of your detected main sleep. Before a main sleep is detected, local midnight is used.")) {
                    SegmentedPillControl([DayCycleMode.sleepOnset, .midnight], selection: Binding(
                        get: { DayCycleMode.persisted(dayCycleModeRaw) },
                        set: { mode in dayCycleModeRaw = mode.rawValue; rescore() })) {
                        $0 == .midnight ? "00:00" : String(localized: "Main sleep")
                    }
                }
                rowDivider
                SettingsFormRow("Body measurements") {
                    SegmentedPillControl([UnitSystem.metric.rawValue, UnitSystem.imperial.rawValue], selection: $unitSystemRaw) {
                        $0 == UnitSystem.metric.rawValue ? String(localized: "Metric") : String(localized: "Imperial")
                    }
                }
                rowDivider
                SettingsFormRow("Exercise distance & pace") {
                    SegmentedPillControl([UnitSystem.metric.rawValue, UnitSystem.imperial.rawValue], selection: Binding(
                        get: { UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric,
                                                         override: distanceSystemRaw).rawValue },
                        set: { distanceSystemRaw = $0 })) {
                        $0 == UnitSystem.metric.rawValue ? String(localized: "Kilometres") : String(localized: "Miles")
                    }
                }
                rowDivider
                SettingsFormRow("Temperature") {
                    SegmentedPillControl(["", TemperatureUnit.celsius.rawValue, TemperatureUnit.fahrenheit.rawValue],
                                         selection: $temperatureRaw) {
                        $0 == TemperatureUnit.celsius.rawValue ? "°C"
                            : $0 == TemperatureUnit.fahrenheit.rawValue ? "°F" : String(localized: "Follow body")
                    }
                }
                rowDivider
                SettingsFormRow("Skin temperature") {
                    SegmentedPillControl(["", SkinTempDisplay.Kind.deviation.rawValue], selection: $skinTempDisplayRaw) {
                        $0.isEmpty ? String(localized: "Temperature") : String(localized: "vs baseline")
                    }
                }
                rowDivider
                SettingsFormRow("Strain scale") {
                    SegmentedPillControl([EffortScale.hundred.rawValue, EffortScale.whoop.rawValue], selection: $effortScaleRaw) {
                        $0 == EffortScale.hundred.rawValue ? "0-100" : "0-21"
                    }
                }
            }
        }
    }

    // MARK: - Appearance

    private var appearanceCard: some View {
        SettingsCard("Appearance", icon: "circle.lefthalf.filled",
                     info: String(localized: "Choose Light, Dark, or follow your system. Dark is the signature near-black; Light keeps the same clean look on a bright canvas.")) {
            VStack(spacing: 0) {
                SettingsFormRow("Theme") {
                    SegmentedPillControl(AppearanceMode.allCases, selection: Binding(
                        get: { AppearanceMode(rawValue: appearanceRaw) ?? .system },
                        set: { appearanceRaw = $0.rawValue })) { $0.label }
                }
                rowDivider
                SettingsFormRow("Clock") {
                    SegmentedPillControl([ClockFormatPreference.system, .twelveHour, .twentyFourHour], selection: Binding(
                        get: { ClockFormatPreference(rawValue: clockFormatRaw) ?? .system },
                        set: { clockFormatRaw = $0.rawValue; AppClock.invalidate() })) {
                        $0 == .twelveHour ? String(localized: "12-hour")
                            : $0 == .twentyFourHour ? String(localized: "24-hour") : String(localized: "System")
                    }
                }
                #if os(iOS)
                rowDivider
                SettingsFormRow("Icon") {
                    SegmentedPillControl([false, true], selection: $useNavyIcon) {
                        $0 ? String(localized: "Heart on navy") : String(localized: "Heart on white")
                    }
                    .onChangeCompat(of: useNavyIcon) { applyAppIcon($0) }
                }
                #endif
                rowDivider
                SettingsToggleRow("Reduce motion in BioLog",
                                  info: String(localized: "Holds the gauges and charts still. Saves battery. Low Power Mode and the system Reduce Motion setting already do this."),
                                  isOn: $quietMotion)
            }
        }
    }

    #if os(iOS)
    /// iOS shows its own confirmation. If the change fails, the switch goes back so it matches the real icon.
    private func applyAppIcon(_ useNavy: Bool) {
        Task { @MainActor in
            let target = useNavy ? "AppIcon-Navy" : nil
            guard UIApplication.shared.supportsAlternateIcons,
                  UIApplication.shared.alternateIconName != target else { return }
            do {
                try await UIApplication.shared.setAlternateIconName(target)
            } catch {
                useNavyIcon = !useNavy
                report(String(localized: "Couldn't change the app icon"), error.localizedDescription)
            }
        }
    }
    #endif

    // MARK: - Health & wellness

    private var wellnessCard: some View {
        SettingsCard("Health & wellness", icon: "cross.case",
                     info: String(localized: "Optional, on-device wellness signals. They are computed only on \(Platform.deviceNounPhrase) from data you already have, and are never a medical diagnosis.")) {
            VStack(spacing: 0) {
                SettingsToggleRow("Illness heads-up",
                                  info: String(localized: "Watches your resting heart rate, HRV and skin temperature for the pattern that often shows up before you feel unwell, and surfaces a gentle heads-up. An observation about your own numbers, not a diagnosis."),
                                  isOn: $behavior.illnessWatch)
                    .onChangeCompat(of: behavior.illnessWatch) { on in
                        model.reevaluateIllness()
                        if on { IllnessNotifier.requestAuthorization() }
                    }
                rowDivider
                if cycleAwareness || profile.cycleAwarenessApplies {
                    SettingsToggleRow("Show cycle awareness",
                                      info: String(localized: "Shows the cycle-awareness card on Today and in Vitals. Turn off to hide it entirely: a private choice, never based on your age. You can turn it back on here any time."),
                                      isOn: Binding(get: { !cycleHidden }, set: { show in
                                          cycleHidden = !show
                                          if !show { cycleAwareness = false; refreshCycle() }
                                      }))
                    rowDivider
                    if !cycleHidden {
                        SettingsToggleRow("Cycle awareness",
                                          info: String(localized: "Reads a coarse menstrual-cycle phase from your nightly skin-temperature shift, on this device only. Awareness only: not contraception, not a fertility predictor, not a medical service."),
                                          isOn: $cycleAwareness)
                            .onChangeCompat(of: cycleAwareness) { _ in refreshCycle() }
                        rowDivider
                    }
                }
                SettingsToggleRow("Hydration tracking",
                                  info: String(localized: "Adds a fluid log and a strain-adjusted daily goal. Log a sip, cup or bottle to fill your progress ring. Data stays on this device. Also imports water from Apple Health when connected and allowed to read water data."),
                                  isOn: $hydrationEnabled)
                rowDivider
                SettingsToggleRow("Auto-detect workouts",
                                  info: String(localized: "Saves a workout by itself when your heart rate stays raised for 12 minutes or more while you move. Delete one that is wrong and it stays gone. Weights, yoga and other gentle sessions may be missed, so start those yourself."),
                                  isOn: $autoDetectWorkoutsEnabled)
                rowDivider
                SettingsToggleRow("Journal reminder",
                                  info: String(localized: "Show a Today card reminding you to log your journal"),
                                  isOn: $journalReminderEnabled)
                rowDivider
                SettingsToggleRow("Keep screen on during a workout",
                                  info: String(localized: "Holds the screen awake while you're recording a workout, so your live heart rate stays visible without the device dimming. Only applies during a recording. The screen sleeps normally the rest of the time. Leaving it on does use a bit more battery, and means your unlocked screen stays visible for the whole workout, so flip it off if that's a concern."),
                                  isOn: $workoutKeepScreenOn)
                rowDivider
                SettingsToggleRow("AI Coach",
                                  info: String(localized: "Answers questions about your numbers, using your own API key. Off stops the Coach and its daily brief; your key stays saved."),
                                  isOn: $coachEnabled)
                    .onChangeCompat(of: coachEnabled) { CoachBriefScheduler.applyMasterSwitch($0) }
            }
        }
    }

    private func refreshCycle() { Task { await model.refreshV5Signals() } }

    // MARK: - Notifications

    #if os(iOS)
    private var notificationsCard: some View {
        SettingsCard("Notifications", icon: "bell.fill",
                     info: String(localized: "Shown on the Lock Screen and in the Dynamic Island. A switch only hides one: BioLog still measures and records everything.")) {
            VStack(spacing: 0) {
                SettingsToggleRow("Live heart rate", info: String(localized: "While the strap is connected."),
                                  isOn: $liveActivityEnabled)
                rowDivider
                SettingsToggleRow("Lift Log session",
                                  info: String(localized: "Your set, rest and heart rate, and the Lock Screen light-up on a double-tap."),
                                  isOn: $liftLiveActivityEnabled)
                rowDivider
                SettingsToggleRow("Strap sync", info: String(localized: "Progress while BioLog pulls history from the strap."),
                                  isOn: $syncLiveActivityEnabled)
            }
        }
    }
    #endif

    // MARK: - Advanced

    private var advancedCard: some View {
        SettingsCard("Advanced", icon: "slider.horizontal.3",
                     info: String(localized: "How sleep is staged, two estimates still being tested, and the tools for finding a fault.")) {
            VStack(spacing: 0) {
                SettingsToggleRow("Sleep staging (V2)",
                                  info: String(localized: "A transparent cardiorespiratory recipe that recovers deep and REM better than the older V1 staging, and is now the default. It only changes how already-detected nights are split into stages (detection and scores are unchanged); turn it off to fall back to V1. Takes effect on the next nights staged."),
                                  isOn: $experimentalSleepV2Enabled)
                rowDivider
                SettingsToggleRow("Motion-aware wake refinement",
                                  info: String(localized: "Reviews each scored wake block for real evidence of getting up (walking cadence, a change in body position) instead of just a heart-rate rise. A wake block with no locomotion and a stable posture — a hot night, a brief turn-over — is folded back into light sleep; a real get-up is left alone. Self-checks how much motion detail your strap actually recorded and stays off on a night that's too sparse to trust (older WHOOP 4.0 firmware, mainly). Off by default; takes effect on the next nights staged."),
                                  isOn: $motionAwareWakeEnabled)
                rowDivider
                if selectedWhoopModelRaw == WhoopModel.whoop5mg.rawValue || model.repo.activeDeviceIsOura {
                    SettingsToggleRow("Blood Oxygen: strap estimate",
                                      info: String(localized: "Surfaces your strap's nightly SpO₂ estimate in the Blood Oxygen tile when no calibrated percentage is available: a WHOOP 5.0/MG's @82 candidate byte, or an Oura ring's own reading with each sample capped at 100% first (the ring's raw reading runs high otherwise). This is an UNVERIFIED strap-computed value: the WHOOP candidate matched a reference device closely on most nights but moved opposite on some; the Oura one has only been checked against a few nights so far. Shown as an 'estimate' and never fed into recovery or illness scoring. Off by default."),
                                      isOn: $spo2CandidateDisplayEnabled)
                        .onChangeCompat(of: spo2CandidateDisplayEnabled) { _ in rescore() }
                    rowDivider
                }
                if model.repo.activeDeviceIsOura {
                    SettingsToggleRow("Oura ring: all-day heart rate & HRV",
                                      info: String(localized: "Keeps your ring measuring heart rate through the day and stops only for your usual night, learned from your sleep history (an hour before your typical bedtime to an hour after your usual wake). Costs ring battery: the ring runs its own optical sensor all day. Until enough nights are learned it behaves as if off. A WHOOP strap is not affected. Off by default."),
                                      isOn: $ouraAllDayLiveHREnabled)
                    rowDivider
                }
                SettingsToggleRow("Stress: personal daytime baseline",
                                  info: String(localized: "Scores today's hour-by-hour stress timeline against YOUR own cross-day baseline (how your days usually run, Oura-style) instead of the day's own calm hours. The cutoff is tuned from a single-subject reference so far, so it's an alternative lens, not the default. HR-only; never fed into recovery or illness scoring. Off by default."),
                                  isOn: $stressPersonalBaseline)
            }
            HStack(spacing: 0) {
                NoopButton(rawCsvBusy ? "Exporting…" : "Export raw sensor data (CSV)",
                           systemImage: "square.and.arrow.up", kind: .secondary) { exportRawSensorCSV() }
                    .disabled(rawCsvBusy)
                InfoButton("Export raw sensor data (CSV)",
                           info: String(localized: "Saves the last 24h of decoded sensor samples (heart rate, R-R, motion, steps, SpO₂, skin temperature, respiration and events) as one CSV you can share, for tinkering with your own data. Nothing leaves \(Platform.deviceNounPhrase) unless you share it."))
            }
            VStack(spacing: 0) {
                NavigationLink { TestCentreView() } label: { rowLabel("Open Test Centre") }.buttonStyle(.plain)
                rowDivider
                NavigationLink { StorageView() } label: { rowLabel("Storage") }.buttonStyle(.plain)
                #if os(iOS)
                rowDivider
                Button { showDiagnostics = true } label: { rowLabel("Diagnostics") }.buttonStyle(.plain)
                #endif
            }
        }
    }

    /// Re-reads the recent nights after a setting that changes what they say.
    private func rescore() {
        Task { await model.intelligence.analyzeRecent(); await model.repo.refresh() }
    }

    private func report(_ title: String, _ message: String) {
        alertTitle = title
        alertMessage = message
        showAlert = true
    }

    /// The last 24 hours of decoded sensor streams as one CSV: a save panel on the Mac, the share sheet on iPhone.
    private func exportRawSensorCSV() {
        rawCsvBusy = true
        let strapId = model.repo.deviceId
        Task { @MainActor in
            defer { rawCsvBusy = false }
            guard let store = await model.repo.storeHandle() else {
                report(String(localized: "Export failed"), String(localized: "Couldn't open the local store."))
                return
            }
            do {
                let url = try await store.exportRawCSV(deviceId: strapId, since: Date().timeIntervalSince1970 - 24 * 60 * 60)
                #if os(macOS)
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.commaSeparatedText]
                panel.nameFieldStringValue = url.lastPathComponent
                panel.canCreateDirectories = true
                guard panel.runModal() == .OK, let dest = panel.url else { return }
                let fm = FileManager.default
                if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                try fm.copyItem(at: url, to: dest)
                #else
                FileExport.exportFile(at: url)
                #endif
            } catch {
                report(String(localized: "Export failed"), error.localizedDescription)
            }
        }
    }

    // MARK: - About

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    private var aboutCard: some View {
        SettingsCard("About", icon: "info.circle",
                     info: String(localized: "BioLog: all your data, none of the cloud. A personal build based on NOOP (github.com/ryanbr/noop).")) {
            HStack(spacing: 10) {
                Text(verbatim: "BioLog").font(StrandFont.title2).foregroundStyle(StrandPalette.textPrimary)
                StatePill("v\(version)", tone: .neutral, showsDot: false)
            }
            Text("A standalone companion for your WHOOP. Everything stays on this device: your history, your live stream, your numbers. Nothing is uploaded. BioLog is an independent, experimental project, not the WHOOP app.")
                .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                Button { showWhatsNew = true } label: {
                    rowLabel("What's new", "Recent changes and what to expect")
                }
                rowDivider
                Button { showScoringGuide = true } label: {
                    rowLabel("How your scores work", "Recovery, Strain and Sleep, and how they differ from WHOOP")
                }
                rowDivider
                Button { showHowItWorks = true } label: {
                    rowLabel("How BioLog works", "Sleep sorting, scores, recording, and where your numbers come from.")
                }
                rowDivider
                Link(destination: URL(string: "https://github.com/kbank918/BioLog")!) {
                    rowLabel("Project home & source", "BioLog on GitHub. Built on NOOP by ryanbr and contributors.")
                }
            }
            .buttonStyle(.plain)
            #if os(iOS)
            iphoneNotes
            #endif
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13))
                    .foregroundStyle(StrandPalette.statusWarning).accessibilityHidden(true)
                Text("BioLog is not a medical device. It is for informational and personal-insight purposes only and is not intended to diagnose, treat, cure or prevent any condition. Talk to a clinician for medical advice.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Built on").strandOverline()
                attribution("johnmiddleton12/my-whoop", String(localized: "WHOOP 4.0 protocol"))
                attribution("b-nnett/goose", String(localized: "WHOOP 5.0 protocol"))
                Text("Open-source BLE reverse-engineering work. Thank you.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            }
        }
    }

    private func attribution(_ repo: String, _ note: String) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: repo).font(StrandFont.mono(12)).foregroundStyle(StrandPalette.textPrimary)
            Text(verbatim: "· \(note)").font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
        }
        .accessibilityElement(children: .combine)
    }

    #if os(iOS)
    /// What a sideloaded build needs, behind an "i", and the day it stops opening.
    private var iphoneNotes: some View {
        VStack(alignment: .leading, spacing: 4) {
            TitleWithInfo("Using BioLog on iPhone", info: [
                String(localized: "This is a sideloaded build, installed outside the App Store. It needs re-signing periodically: roughly every 7 days on a free Apple ID, about a year on a paid developer account."),
                String(localized: "After your iPhone reboots, unlock it once. Until you do, iOS keeps BioLog's files locked (Data Protection), so new history can't be written or synced."),
                String(localized: "Background Bluetooth has OS limits: iOS may pause BioLog when it's not in the foreground, so keep it open while syncing a fresh strap."),
                String(localized: "On a beta version of iOS, things can break that work on the release build."),
            ].joined(separator: "\n\n"), font: StrandFont.headline)
            if let days = IOSDiagnostics.capture().expiryDaysRemaining() {
                Label(expiryMessage(days), systemImage: days <= 3 ? "exclamationmark.triangle.fill" : "clock.badge.checkmark")
                    .font(StrandFont.footnote)
                    .foregroundStyle(days <= 3 ? StrandPalette.statusWarning : StrandPalette.textSecondary)
            }
        }
    }

    private func expiryMessage(_ days: Int) -> String {
        if days < 0 {
            let expired = -days
            return expired == 1
                ? String(localized: "This sideloaded build expired 1 day ago. Re-sign it to keep it running.")
                : String(localized: "This sideloaded build expired \(expired) days ago. Re-sign it to keep it running.")
        }
        return days == 1
            ? String(localized: "This sideloaded build expires in 1 day. Re-sign to keep it running.")
            : String(localized: "This sideloaded build expires in \(days) days. Re-sign to keep it running.")
    }
    #endif

    // MARK: - Shared bits

    private var rowDivider: some View { Divider().overlay(StrandPalette.hairline).padding(.vertical, 4) }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
            .foregroundStyle(StrandPalette.textTertiary).accessibilityHidden(true)
    }

    private func rowLabel(_ title: LocalizedStringKey, _ detail: LocalizedStringKey? = nil) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                if let detail {
                    Text(detail).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            chevron
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

// MARK: - Strap

/// Its own view, because the strap's state changes every second and the rest of the page does not.
private struct StrapSettingsCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var live: LiveState

    @AppStorage("selectedWhoopModel") private var selectedWhoopModelRaw = WhoopModel.whoop4.rawValue
    @AppStorage(ScreenIdle.strapSyncKeepAwakeKey) private var syncKeepScreenOn = false
    @AppStorage(PuffinExperiment.keepRealtimeForDataKey) private var continuousHrvEnabled = false
    @AppStorage(PuffinExperiment.continuousHrvOvernightOnlyKey) private var continuousHrvOvernightOnly = true
    @AppStorage(UnitPrefs.hrvWindowKey) private var hrvWindowRaw = HrvWindow.whole.rawValue
    @State private var strapNameDraft = ""

    var body: some View {
        SettingsCard("Strap", icon: "antenna.radiowaves.left.and.right",
                     info: String(localized: "BioLog pairs directly with your WHOOP over Bluetooth: no WHOOP app, no cloud.")) {
            HStack(spacing: 12) {
                StatePill("\(live.connectionStatusLabel)", tone: strapTone, pulsing: live.connected)
                if let pct = live.batteryPct {
                    StatePill(live.charging == true
                              ? "Battery \(Int(pct.rounded()))% · Charging"
                              : "Battery \(Int(pct.rounded()))%",
                              tone: batteryTone(pct), showsDot: false)
                }
            }
            Text(verbatim: strapStatusDetail).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: NoopMetrics.space3) {
                NoopButton("Re-scan", systemImage: "arrow.clockwise", kind: .primary) { model.scan() }
                NoopButton("Disconnect", systemImage: "xmark.circle", kind: .secondary) { model.disconnect() }
                    .disabled(!live.connected && !live.bonded)
            }
            // The Harvard rename command exists on a WHOOP 4.0 only.
            if live.connected && selectedWhoopModelRaw == WhoopModel.whoop4.rawValue { strapName }
            VStack(spacing: 0) {
                #if os(iOS)
                SettingsToggleRow("Keep screen on while syncing",
                                  info: String(localized: "Holds the screen awake while BioLog pulls stored history from your strap, so you can watch a long sync finish without the phone locking. Only applies while a sync is running and BioLog is open. The screen sleeps normally the rest of the time. It uses a bit more battery while the screen stays on."),
                                  isOn: $syncKeepScreenOn)
                rowDivider
                #endif
                SettingsToggleRow("Continuous HRV capture",
                                  info: String(localized: "Keeps the detailed beat-to-beat heart-rate stream running all day and night, not just while a live screen is open, so BioLog captures much more for overnight HRV, recovery and sleep. Uses more battery: your strap streams heart rate continuously while connected."),
                                  isOn: $continuousHrvEnabled)
                    .onChangeCompat(of: continuousHrvEnabled) { model.ble.setKeepRealtimeForData($0) }
                rowDivider
                if continuousHrvEnabled {
                    SettingsToggleRow("Overnight only",
                                      info: String(localized: "Runs the continuous HRV stream only during your quiet hours window (22:00–07:00 by default), roughly halving the battery cost. Daytime Stress readings will be sparser. Note: continuous background HRV capture (including daytime naps) is paused outside this window. For on-demand daytime HRV readings (including naps), use the \"Take an HRV reading\" button on the Live screen."),
                                      isOn: $continuousHrvOvernightOnly)
                        .onChangeCompat(of: continuousHrvOvernightOnly) { _ in
                            model.ble.setKeepRealtimeForData(PuffinExperiment.keepRealtimeForDataEnabled)
                        }
                    rowDivider
                }
                SettingsFormRow("HRV window",
                                info: String(localized: "Whole night is BioLog's default measure; Deep sleep pools HRV over slow-wave sleep only, reading lower and matching WHOOP. Switching re-scores your recent nights over the new window and takes effect right away once you have a few nights of data.")) {
                    SegmentedPillControl([HrvWindow.whole.rawValue, HrvWindow.deep.rawValue], selection: $hrvWindowRaw) {
                        $0 == HrvWindow.deep.rawValue ? String(localized: "Deep sleep") : String(localized: "Night")
                    }
                    .onChangeCompat(of: hrvWindowRaw) { _ in
                        Task { await model.intelligence.analyzeRecent(); await model.repo.refresh() }
                    }
                }
            }
        }
    }

    private var rowDivider: some View { Divider().overlay(StrandPalette.hairline).padding(.vertical, 4) }

    private var strapName: some View {
        VStack(alignment: .leading, spacing: 8) {
            TitleWithInfo("Strap name", info: String(localized: "Changes the Bluetooth name your WHOOP 4.0 advertises (what you see when pairing). The strap reboots to apply, so the new name appears the next time it connects. WHOOP 4.0 only."))
            HStack(spacing: NoopMetrics.space3) {
                TextField(live.advertisingName ?? "WHOOP", text: $strapNameDraft)
                    .textFieldStyle(.plain)
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .padding(.horizontal, NoopMetrics.space3)
                    .frame(minHeight: 44)
                    .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .disableAutocorrection(true)
                    .accessibilityLabel("New strap name")
                NoopButton("Rename", systemImage: "pencil", kind: .primary) { model.ble.renameStrap(strapNameDraft) }
                    .disabled(strapNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let status = live.renameStatus {
                Text(verbatim: status).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            }
        }
    }

    private var strapTone: StrandTone {
        if live.connectionStatusIsActive { return .positive }
        return live.connectionStatusIsIdle ? .warning : .critical
    }

    private func batteryTone(_ pct: Double) -> StrandTone {
        pct <= 15 ? .critical : pct <= 30 ? .warning : .positive
    }

    private var strapStatusDetail: String {
        // encryptedBond, not bonded — see LiveState.connectionStatusLabel. Saying "is paired" for a
        // live-HR-only link contradicts both LiveView's pill and the buzz/alarm rows on this same screen,
        // which correctly refuse and explain that they need the full encrypted bond.
        //
        // A live-HR link falls through to the pairing hint when one is set, and otherwise to "Finishing
        // the secure pairing handshake…", which is accurate HERE because this platform still retries the
        // CLIENT_HELLO on every connect. The #1635 suppression is now ported here too, so once it latches
        // nothing is finishing any more and the old fall-through would describe a handshake that is no
        // longer being attempted. The `bonded && connected` arm below is that fix, matching the Android
        // twin (`SettingsLogic.strapStatusLine`).
        if live.encryptedBond && live.connected {
            return String(localized: "Your strap is paired and sending data. Open Live for a real-time heart rate.")
        }
        // An actionable hint outranks the generic arm: the suppression hint names the one action that
        // restores the handshake, which "not fully paired" alone does not.
        if live.connected, let hint = live.pairingHint { return hint }
        // Live HR over the UNBONDED standard profile (#69). True whenever the handshake is suppressed or
        // simply has not landed, and the honest description either way.
        if live.bonded && live.connected {
            return String(localized: "Live heart rate is streaming, but your strap is not fully paired. The encrypted pairing is what carries the strap's stored history, including motion and skin temperature — without it, sleep is staged from heart rate alone. Buzz, alarms and history sync need it too.")
        }
        if live.connected { return String(localized: "Connected. Finishing the secure pairing handshake…") }
        if live.bonded { return String(localized: "Previously paired but not currently connected. Re-scan to reconnect.") }
        return String(localized: "No strap connected. Put your WHOOP nearby and tap Re-scan to pair.")
    }
}

// MARK: - Shared rows

private struct StepperField: View {
    let label: String
    let value: String
    var unit: String? = nil
    let up: () -> Void
    let down: () -> Void

    var body: some View {
        HStack(spacing: NoopMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space1) {
                Text(verbatim: value).font(StrandFont.bodyNumber).foregroundStyle(StrandPalette.textPrimary)
                if let unit {
                    Text(verbatim: unit).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                }
            }
            Stepper(label, onIncrement: up, onDecrement: down)
                .labelsHidden()
                .accessibilityLabel(Text(verbatim: "\(label), \(value) \(unit ?? "")"))
        }
        .fixedSize()
    }
}

/// Zones 0 to 5 at a glance: each colour with the heart rate it starts at.
private struct HRZoneStrip: View {
    let zoneSet: HRZoneSet
    let resting: Int

    var body: some View {
        let starts = zoneSet.zones.map { Int($0.lower.rounded(.up)) }
        VStack(alignment: .leading, spacing: 8) {
            Text("Heart rate zones").font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
            HStack(spacing: 4) {
                ForEach(0...starts.count, id: \.self) { zone in
                    VStack(alignment: .leading, spacing: 4) {
                        RoundedRectangle(cornerRadius: 3).fill(StrandPalette.hrZoneColor(zone)).frame(height: 6)
                        Text(verbatim: "Z\(zone)").strandOverline()
                        Text(verbatim: zone == 0 ? "<\(starts.first ?? 0)" : "\(starts[zone - 1])")
                            .font(StrandFont.number(15)).foregroundStyle(StrandPalette.textPrimary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Text(resting > 0 ? "Auto, from your max and your resting heart rate (\(resting) bpm)" : "Auto, from your max")
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Zone 0 below \(starts.first ?? 0) bpm, "
            + starts.enumerated().map { "zone \($0.offset + 1) from \($0.element)" }.joined(separator: ", ")))
    }
}

#if os(macOS)
/// On iPhone the profile lives in Lab Book. The Mac's Lab Book has no profile, so it stays here.
private struct MacProfileCard: View {
    @EnvironmentObject var profile: ProfileStore
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue

    var body: some View {
        let units = UnitSystem(rawValue: unitSystemRaw) ?? .metric
        let imperial = units == .imperial
        SettingsCard("Profile", icon: "person.fill",
                     info: String(localized: "These power your heart-rate zones, calorie estimates and recovery baselines. Keep them accurate.")) {
            VStack(spacing: 0) {
                SettingsFormRow("Birthday") {
                    DatePicker("Birthday", selection: $profile.dateOfBirth, in: ProfileStore.dateOfBirthRange,
                               displayedComponents: .date).labelsHidden()
                }
                SettingsFormRow("Sex") {
                    SegmentedPillControl(["male", "female", "nonbinary"], selection: $profile.sex) {
                        $0 == "male" ? String(localized: "Male")
                            : $0 == "female" ? String(localized: "Female") : String(localized: "Non-binary")
                    }
                }
                row("Weight", $profile.weightKg, 30...250, step: imperial ? 1 / UnitFormatter.poundsPerKilogram : 0.5,
                    text: UnitFormatter.massFromKilograms(profile.weightKg, system: units))
                row("Height", $profile.heightCm, 120...230, step: imperial ? UnitFormatter.centimetersPerInch : 1,
                    text: UnitFormatter.heightFromCentimeters(profile.heightCm, system: units))
                SettingsFormRow("Waist (optional)",
                                info: String(localized: "VO₂max builds from about 4 nights of heart rate; a waist makes it more accurate. Measure around your middle, at the navel.")) {
                    StepperField(label: String(localized: "Waist"),
                                 value: profile.waistCm > 0 ? "\(Int(profile.waistCm.rounded()))" : String(localized: "Not set"),
                                 unit: profile.waistCm > 0 ? "cm" : nil,
                                 up: { profile.waistCm = min(160, max(80, profile.waistCm + 1)) },
                                 down: { profile.waistCm = profile.waistCm <= 60 ? 0 : profile.waistCm - 1 })
                }
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                     step: Double, text: String) -> some View {
        SettingsFormRow(title) {
            Text(verbatim: text).font(StrandFont.bodyNumber).foregroundStyle(StrandPalette.textPrimary)
            Stepper(text, value: value, in: range, step: step).labelsHidden()
        }
    }
}
#endif

// MARK: - iOS diagnostics sheet

#if os(iOS)
/// A read-only environment dump for bug reports: device, iOS+build, Data Protection (#222),
/// background refresh, low-power, sideload + cert expiry — with a one-tap Copy.
private struct DiagnosticsSheet: View {
    let onClose: () -> Void

    /// Captured once at presentation; a snapshot, not a live monitor.
    private let lines: [String] = IOSDiagnostics.capture().summaryLines()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Diagnostics").font(StrandFont.title2)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text("Attach this to a bug report.").font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding(20)

            Divider().overlay(StrandPalette.hairline)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if lines.isEmpty {
                        Text("No iOS diagnostics available.")
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textTertiary)
                    } else {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(StrandFont.mono(12))
                                .foregroundStyle(StrandPalette.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StrandPalette.surfaceInset,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(20)
            }
            #if os(iOS)
            // #697/#horizontal-swipe parity, see ScreenScaffold.
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            #endif

            Divider().overlay(StrandPalette.hairline)

            HStack {
                Spacer()
                Button {
                    // UIPasteboard via the shared cross-platform wrapper.
                    PlatformPasteboard.copy(lines.joined(separator: "\n"))
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .frame(minWidth: 120)
                }
                .buttonStyle(NoopButtonStyle(.primary))
                .disabled(lines.isEmpty)
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StrandPalette.surfaceBase)
    }
}
#endif

// MARK: - Steps estimate calibration

/// Small shared formatters for the steps-estimate calibration UI — kept apart from the sheet so the
/// Settings row and the sheet agree on the confidence wording. Mirrors the Android
/// `StepsCalibrationFormat` object.
enum StepsCalibrationFormat {
    /// A 0–1 confidence as Low / Medium / High — the honest read-out the sheet and the summary row share.
    /// Thirds: < 0.34 Low, < 0.67 Medium, else High. A manual coefficient is confidence 1.0 → "High".
    static func confidenceLabel(_ confidence: Double) -> String {
        switch confidence {
        case ..<0.34: return String(localized: "Low")
        case ..<0.67: return String(localized: "Medium")
        default:      return String(localized: "High")
        }
    }
}

/// One recent day's estimated-vs-phone steps comparison row, for the sheet's accuracy table.
private struct StepsComparisonRow: Identifiable {
    let day: String          // yyyy-MM-dd
    let estimated: Int
    let actual: Int
    var id: String { day }
    /// Signed error of the estimate against the phone count, as a percentage (estimate − actual) / actual.
    var errorPct: Double { actual > 0 ? Double(estimated - actual) / Double(actual) * 100 : 0 }
}

/// WHOOP 4.0 steps-ESTIMATE calibration — honest explainer + current fit + a recent estimated-vs-phone
/// table + a manual coefficient override with a live preview. Presented as a sheet from Settings →
/// Profile → "Steps estimate". Reads the SAME data the engine fits against (the computed `steps_est`
/// series and the phone's `steps`), never recomputing the headline. Mirrors Android `StepsCalibrationScreen`.
// Internal (not file-private) so the Today Steps tile can present the SAME calibration sheet directly
// when it's showing an ESTIMATE for a WHOOP 4.0 user — one shared entry point, no duplicated screen (H6).
struct StepsCalibrationSheet: View {
    let repo: Repository
    let onClose: () -> Void
    @EnvironmentObject var profile: ProfileStore

    /// Recent days that have BOTH an estimate and a real phone step count, newest first — the accuracy table.
    @State private var comparison: [StepsComparisonRow] = []
    /// A representative recent motion volume (median of recent days' motion), used so the manual-coefficient
    /// preview reflects a TYPICAL day. nil until loaded / no recent estimated day with a known motion.
    @State private var sampleMotion: Double?

    /// The draft manual coefficient the slider edits, committed to ProfileStore on release. 0 = auto-fit.
    @State private var draftManual: Double = 0
    @State private var didLoad = false

    /// The strap has banked no motion, and we have looked.
    ///
    /// Named once because two places depend on it and they must stay exactly complementary: the
    /// no-motion banner appears, and the calibration countdown does NOT. Written as two separate
    /// expressions they drifted immediately — the guard's first draft tested `sampleMotion == nil`
    /// alone, which is also true during the load, so the countdown vanished in a window where the
    /// banner had not appeared yet and the card explained nothing at all.
    private var strapHasNoMotion: Bool { didLoad && sampleMotion == nil }

    /// #107: the sheet's guidance depends on the strap family. A WHOOP 4.0 streams motion automatically, so
    /// "let it sync" is right; a 5/MG only streams motion once the experimental deep-data unlock is on, so
    /// the 4.0 advice is futile there and the empty state must say so instead.
    @AppStorage("selectedWhoopModel") private var selectedWhoopModelRaw = WhoopModel.whoop4.rawValue
    @AppStorage(PuffinExperiment.deepDataKey) private var deepDataEnabled = false
    private var is5MG: Bool { selectedWhoopModelRaw == WhoopModel.whoop5mg.rawValue }

    /// The coefficient the slider's max anchors to — generous headroom over whatever the auto-fit found so
    /// a manual nudge in either direction is reachable. Floor keeps the slider usable before any fit.
    private var sliderMax: Double {
        max(profile.stepsCalibrationCoefficient, profile.stepsManualCoefficient, 50) * 2
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(StrandPalette.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
                    explainerCard
                    if strapHasNoMotion { noMotionNote }
                    currentFitCard
                    comparisonCard
                    manualAdjustCard
                }
                .padding(20)
            }
            #if os(iOS)
            // #697/#horizontal-swipe parity, see ScreenScaffold.
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            #endif
            Divider().overlay(StrandPalette.hairline)
            footerBar
        }
        #if os(macOS)
        .frame(width: 560, height: 680)
        #else
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .noopSheetPresentation(largeFirst: true)
        #endif
        .background(StrandPalette.surfaceBase)
        .task { await loadIfNeeded() }
    }

    // MARK: Header / footer

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("STEPS ESTIMATE").font(StrandFont.overline)
                    .tracking(StrandFont.overlineTracking)
                    .foregroundStyle(StrandPalette.textTertiary)
                Text("Calibrate your steps").font(StrandFont.rounded(26, weight: .bold))
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(is5MG ? "WHOOP 5.0 / MG · motion → steps" : "WHOOP 4.0 · motion → steps").font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(20)
    }

    private var footerBar: some View {
        HStack {
            Spacer()
            Button(action: onClose) {
                Text("Done").frame(minWidth: 120)
            }
            .buttonStyle(NoopButtonStyle(.primary))
            .keyboardShortcut(.defaultAction)
        }
        .padding(NoopMetrics.space4)
    }

    // MARK: Cards

    /// The honest "it's an estimate, not a step counter" framing — reused verbatim from the engine doc.
    private var explainerCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("How this works", systemImage: "figure.walk.motion")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(is5MG
                     ? String(localized: "On a WHOOP 5.0/MG, the Steps tile shows your strap's own step counter (adjust it with Step calibration) or your phone's count. On days that have neither, BioLog estimates steps from your WHOOP's stored motion, calibrated to your phone's step count. That's what this screen tunes. It's an estimate, not a step counter; normal WHOOP 5/MG history sync supplies the motion data.")
                     : String(localized: "BioLog estimates your steps from your WHOOP's motion, calibrated to your phone's step count. It's an estimate, not a step counter. A WHOOP 4.0 doesn't transmit steps."))
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("On the days your phone also counted steps, BioLog learns how much your motion maps to steps, then applies that to the strap-only days. The more matching days it has, the more it trusts the estimate.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Shown when the strap has banked NO motion yet (sampleMotion is nil) — the real reason a fresh
    /// WHOOP 4.0 shows zero steps (#37 bringiton321). Steps are built from the strap's synced motion
    /// history, so without a backfill there is nothing to estimate from — calibration can't help yet.
    ///
    /// #107: family-aware. A 4.0 streams motion automatically → "let it sync" is right. A 5/MG only streams
    /// motion once the experimental deep-data unlock is ON — so on a 5/MG the honest advice is "turn that on
    /// and reconnect", not "wait for a sync" (which never comes). Imports don't supply strap motion either.
    private var noMotionNote: some View {
        NoopCard(tint: StrandPalette.metricAmber) {
            VStack(alignment: .leading, spacing: 10) {
                Label("No motion synced yet", systemImage: "antenna.radiowaves.left.and.right.slash")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(noMotionLead)
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(noMotionAction)
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The "why it's empty" line — a 5/MG needs the deep-data unlock before it streams motion at all.
    private var noMotionLead: String {
        if is5MG {
            return String(localized: "We're not seeing motion from your WHOOP 5.0 / MG yet. Keep BioLog connected and let strap history finish syncing; the experimental R22 flags are not required. Account or Apple Health imports do not contain the raw strap motion this estimate needs.")
        }
        return String(localized: "We're not seeing any motion from your strap yet. Steps are estimated from your WHOOP's banked motion history, so your strap needs to sync that history before BioLog has anything to count.")
    }

    /// The "what to do" line — 5/MG points at the deep-data toggle (unless it's already on, then just sync).
    private var noMotionAction: String {
        if is5MG && !deepDataEnabled {
            return String(localized: "Open BioLog near the strap and let WHOOP 5/MG history finish syncing. The step estimate and calibration fill in once enough stored motion has arrived; the legacy R22 experiment is not required.")
        }
        if is5MG {
            return String(localized: "Deep data is on — open BioLog near your strap and let it sync its motion history (a full first-run sync can take a while). Once a day or two of motion lands, your step estimate and the calibration below fill in.")
        }
        return String(localized: "Open BioLog near your strap and let it catch up (a full history sync can take a while on first run). Once a day or two of motion lands, your step estimate and the calibration below will start to fill in.")
    }

    /// The current calibration read-out: coefficient, sample days, and a Low/Medium/High confidence —
    /// or, if nothing's fit yet and no manual value is set, an honest "what we still need" prompt.
    private var currentFitCard: some View {
        NoopCard(tint: StrandPalette.accent) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Current calibration").strandOverline()
                if profile.stepsCalibrationCoefficient > 0 || profile.stepsManualCoefficient > 0 {
                    let coeff = profile.stepsManualCoefficient > 0
                        ? profile.stepsManualCoefficient : profile.stepsCalibrationCoefficient
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(String(format: "%.1f", coeff))
                            .font(StrandFont.number(30))
                            .foregroundStyle(StrandPalette.accent)
                        Text("steps per motion unit")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                    if profile.stepsManualCoefficient > 0 {
                        statLine(String(localized: "Source"), String(localized: "Manual (you set this by hand)"))
                    } else {
                        statLine(String(localized: "Fitted from"),
                                 profile.stepsCalibrationSampleDays == 1
                                     ? String(localized: "1 day your phone also counted")
                                     : String(localized: "\(profile.stepsCalibrationSampleDays) days your phone also counted"))
                        statLine(String(localized: "Confidence"), "\(StepsCalibrationFormat.confidenceLabel(profile.stepsCalibrationConfidence)) · \(Int((profile.stepsCalibrationConfidence * 100).rounded()))%")
                    }
                } else {
                    Text("Not calibrated yet")
                        .font(StrandFont.bodyNumber)
                        .foregroundStyle(StrandPalette.textPrimary)
                    // Only ask for phone-step days when phone-step days are what is actually missing.
                    //
                    // A step estimate is `motion * coefficient` (`StepsEstimateEngine.estimate`) and a
                    // calibration point is the ratio `steps / motion`, so BOTH halves are required. With no
                    // banked strap motion neither the estimate nor the fit can move however many days the
                    // phone counts. The countdown below then names the half the user already has and hides
                    // the half they do not — a field report asked whether entering Apple Health steps by
                    // hand would start the calibration, which is exactly the conclusion it invites.
                    //
                    // The no-motion banner at the top of this sheet already explains the real blocker, so
                    // the honest move is to stop competing with it rather than to add more copy.
                    if !strapHasNoMotion {
                    // #589: a concrete countdown instead of a vague "a few days". Headline comes straight
                    // from the engine's needsMoreDays state so the wording matches the Today steps tile.
                    // #693: drive `have` off `profile.stepsCalibrationSampleDays` — the value the engine
                    // persists for the not-yet-calibrated case (IntelligenceEngine.swift sets it to the
                    // usable-day `have`, the SAME source the Today tile reads). `usableMatchedDays` can't be
                    // used here: `loadIfNeeded` early-returns before computing it when coeff == 0 (no fit
                    // yet), so it would always read 0 and the card was stuck on "Need 3 more days".
                    Text(StepsEstimateEngine.CalibrationStatus
                        .needsMoreDays(have: profile.stepsCalibrationSampleDays,
                                       need: StepsEstimateEngine.minCalibrationDays)
                        .headline)
                        .font(StrandFont.bodyNumber)
                        .foregroundStyle(StrandPalette.accent)
                    Text("These are the days where your phone also counted steps, so BioLog can learn how your motion maps to steps. Or set the coefficient manually below.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// The accuracy table: recent days that have BOTH an estimate and a phone count, side by side, so the
    /// user can SEE how close the estimate runs. Empty until enough both-have days exist.
    private var comparisonCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Estimated vs your phone").strandOverline()
                if comparison.isEmpty {
                    Text("No days yet where both BioLog and your phone counted steps. Once your phone logs a few days alongside the strap, they'll appear here so you can see how close the estimate is.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    // Column header.
                    HStack {
                        Text("Day").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("Est.").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            .frame(width: 64, alignment: .trailing)
                        Text("Phone").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            .frame(width: 64, alignment: .trailing)
                        Text("Δ").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            .frame(width: 52, alignment: .trailing)
                    }
                    ForEach(comparison) { row in
                        HStack {
                            Text(Self.shortDay(row.day))
                                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(Self.grouped(row.estimated))
                                .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textPrimary)
                                .frame(width: 64, alignment: .trailing)
                            Text(Self.grouped(row.actual))
                                .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textPrimary)
                                .frame(width: 64, alignment: .trailing)
                            Text(String(format: "%+.0f%%", row.errorPct))
                                .font(StrandFont.captionNumber)
                                .foregroundStyle(abs(row.errorPct) <= 15
                                                 ? StrandPalette.metricCyan : StrandPalette.statusWarning)
                                .frame(width: 52, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(Self.shortDay(row.day)): estimated \(row.estimated) steps, phone \(row.actual) steps, \(Int(row.errorPct.rounded())) percent difference")
                    }
                    Text("These days are excluded from the estimate (your phone's real count is shown instead). They're here only so you can judge the estimate's accuracy.")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
        }
    }

    /// Manual override: a slider bound to a draft, committed on release, with a live preview of what a
    /// typical recent day would estimate at the chosen coefficient. 0 returns to auto-fit.
    private var manualAdjustCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Adjust manually").strandOverline()
                Text("Override the automatic fit with your own steps-per-motion value. Useful if your phone has no step history to learn from, or the estimate runs consistently high or low. Set it back to auto by dragging to the far left.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(draftManual > 0 ? String(format: "%.1f", draftManual) : String(localized: "Auto"))
                        .font(StrandFont.number(24))
                        .foregroundStyle(draftManual > 0 ? StrandPalette.accent : StrandPalette.textSecondary)
                    Text(draftManual > 0 ? "steps / motion unit" : "fit from your phone")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                    Spacer()
                }

                Slider(value: $draftManual, in: 0...sliderMax, step: 0.5) {
                    Text("Manual steps coefficient")
                } minimumValueLabel: {
                    Text("Auto").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                } maximumValueLabel: {
                    Text("High").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                } onEditingChanged: { editing in
                    // Commit on release — snap a tiny drag back to 0 (auto) so "auto" is reachable.
                    if !editing { profile.stepsManualCoefficient = draftManual < 0.5 ? 0 : draftManual }
                }
                .tint(StrandPalette.accent)
                .accessibilityValue(draftManual > 0
                                    ? "\(String(format: "%.1f", draftManual)) steps per motion unit"
                                    : "Automatic")

                // Live preview: a typical recent day re-estimated at the draft coefficient.
                if let motion = sampleMotion {
                    let effective = draftManual > 0 ? draftManual : profile.stepsCalibrationCoefficient
                    if effective > 0 {
                        let preview = Int((motion * effective).rounded())
                        statLine(String(localized: "A typical recent day"),
                                 draftManual > 0
                                     ? String(localized: "≈ \(Self.grouped(preview)) steps at this setting")
                                     : String(localized: "≈ \(Self.grouped(preview)) steps (auto)"))
                    }
                }
                if draftManual > 0 {
                    Text("Takes effect on the next analytics pass (after the next sync).")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
        }
    }

    /// A small "label … value" line shared by the fit + preview cards.
    private func statLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            Spacer(minLength: 12)
            Text(value).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                .multilineTextAlignment(.trailing)
        }
    }

    // MARK: Data

    /// Build the comparison table + a typical-day motion, once. The engine stores `steps_est` ONLY for
    /// strap-only days (a phone-covered day uses the phone's real count), so an estimate and a phone count
    /// never co-exist in storage. To still SHOW "how close the estimate is", we reconstruct what the
    /// estimate WOULD have been on recent phone-covered days: read each day's motion volume the same way
    /// the engine does (gravity over [localMidnight, +24h)) and run the public `StepsEstimateEngine` with
    /// the live calibration. This reuses the engine, never invents a number, and needs no extra storage.
    private func loadIfNeeded() async {
        guard !didLoad else { return }
        didLoad = true
        draftManual = profile.stepsManualCoefficient

        // Effective calibration in force right now: a manual override wins, else the persisted auto-fit.
        let coeff = profile.stepsManualCoefficient > 0
            ? profile.stepsManualCoefficient : profile.stepsCalibrationCoefficient

        // Phone reference steps from Apple Health daily rows (steps > 0 only), newest first.
        let appleRows = await repo.appleDailyRows()
        let phoneDays = appleRows
            .compactMap { row -> (day: String, steps: Int)? in
                guard let s = row.steps, s > 0 else { return nil }
                return (row.day, s)
            }
            .sorted { $0.day > $1.day }

        // Reconstruct the estimate for the most recent phone-covered days, motion-by-motion.
        guard coeff > 0 else { return }
        let cal = StepsEstimateEngine.Calibration(coefficient: coeff,
                                                  sampleDays: profile.stepsCalibrationSampleDays,
                                                  confidence: profile.stepsCalibrationConfidence,
                                                  manual: profile.stepsManualCoefficient > 0)
        let dayParser = DateFormatter(); dayParser.locale = Locale(identifier: "en_US_POSIX"); dayParser.dateFormat = "yyyy-MM-dd"
        let calendar = Calendar.current
        var rows: [StepsComparisonRow] = []
        var motions: [Double] = []
        for entry in phoneDays.prefix(10) {           // scan a few extra to fill 7 after motion gaps
            guard let dayDate = dayParser.date(from: entry.day) else { continue }
            let mid = Int(calendar.startOfDay(for: dayDate).timeIntervalSince1970)
            // #1643: the UNION, not `repo.deviceId` alone — a re-added strap leaves motion under both the
            // active id and the canonical one, and reading either by itself makes this screen disagree
            // with the estimator it is supposed to be reconstructing.
            let grav = await repo.gravitySamplesUnion(from: mid, to: mid + 86_400 - 1)
            let motion = StepsEstimateEngine.dayMotionIntensity(grav)
            guard motion > 0, let est = StepsEstimateEngine.estimate(motion: motion, calibration: cal) else { continue }
            motions.append(motion)
            rows.append(StepsComparisonRow(day: entry.day, estimated: est, actual: entry.steps))
            if rows.count >= 7 { break }
        }
        comparison = rows
        // #693: the "Need N more days…" countdown is now driven by `profile.stepsCalibrationSampleDays`
        // (the engine-persisted usable-day count, read directly in the card) — NOT a local match count
        // computed here. This scan reaches here ONLY when coeff > 0 (already calibrated), so a local count
        // would never reflect the not-yet-calibrated state the countdown describes. The rows still feed the
        // accuracy table (`comparison`) above.

        // Typical recent day's motion for the live preview = median of the motions we just measured.
        if !motions.isEmpty {
            let s = motions.sorted()
            sampleMotion = s[s.count / 2]
        }
    }

    // MARK: Formatting

    private static func grouped(_ n: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }
    /// "yyyy-MM-dd" → "EEE d MMM" for the table's day column.
    private static func shortDay(_ key: String) -> String {
        let inF = DateFormatter(); inF.locale = Locale(identifier: "en_US_POSIX"); inF.dateFormat = "yyyy-MM-dd"
        guard let d = inF.date(from: key) else { return key }
        let outF = DateFormatter(); outF.dateFormat = "EEE d MMM"
        return outF.string(from: d)
    }
}

// MARK: - Preview

#if DEBUG
#Preview("Settings") {
    let model = AppModel()
    model.live.bonded = true
    model.live.connected = true
    model.live.batteryPct = 64
    return SettingsView()
        .environmentObject(model)
        .environmentObject(model.live)
        .environmentObject(model.profile)
        .environmentObject(model.behavior)
        .frame(width: 402, height: 900)
        .background(StrandPalette.surfaceBase)
        .preferredColorScheme(.dark)
}
#endif
