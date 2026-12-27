import SwiftUI
import UniformTypeIdentifiers
import StrandDesign
import WhoopStore
import UserNotifications

// MARK: - OnboardingWizard
//
// The first-run setup: what the app does, the strap, the four basics every score needs, and an optional import of
// earlier history. Presentation is wired centrally; this view only calls onFinished().

public struct OnboardingWizard: View {

    /// Called when the user finishes (or skips to the end of) onboarding.
    public var onFinished: () -> Void

    /// `startAt` lets the screenshot runs open a later page.
    public init(onFinished: @escaping () -> Void, startAt page: Int = 0) {
        self.onFinished = onFinished
        _step = State(initialValue: Step(rawValue: page) ?? .welcome)
    }

    // NOTE: the root deliberately does NOT observe the fast-updating model/live/profile
    // env objects — doing so re-rendered the whole animated wizard on every HR tick and
    // caused flicker. Child steps observe what they need; a hidden BondWatcher (below)
    // handles the bond→celebration transition without re-rendering the root.

    private enum Step: Int, CaseIterable {
        case welcome, what, expectations, bluetooth, wear, scan, bonded, profile, importData, notifications, appearance, done

        var isFirst: Bool { self == .welcome }
    }

    @State private var step: Step

    public var body: some View {
        VStack(spacing: 0) {
            topBar
            ZStack {
                switch step {
                case .welcome: WelcomeStep()
                case .what:    WhatItDoesStep()
                case .expectations: ExpectationsStep()
                case .bluetooth:  BluetoothStep()
                case .wear:    WearStep()
                case .scan:    ScanStep()
                case .bonded:  BondedStep()
                case .profile: ProfileStep()
                case .importData: ImportStep()
                case .notifications: NotificationsStep()
                case .appearance: AppearanceStep()
                case .done:    DoneStep()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(stepTransition)
            .id(step)
            WizardFooter(asksForProfile: step == .profile, canGoBack: !step.isFirst, title: ctaTitle,
                         onBack: back, onNext: next)
        }
        .frame(maxWidth: 620)
        .padding(.horizontal, NoopMetrics.screenPadding)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
        // Isolated so the ~1 Hz live ticks never re-evaluate the wizard while a permission prompt is up.
        .background(BondWatcher(onBonded: handleBond))
    }

    private func handleBond() {
        if step == .scan { withAnimation(StrandMotion.hero) { step = .bonded } }
    }

    private var topBar: some View {
        VStack(spacing: 14) {
            HStack {
                Text(verbatim: "BioLog").strandOverline().foregroundStyle(StrandPalette.accent)
                Spacer()
                Text(verbatim: "\(step.rawValue + 1) / \(Step.allCases.count)")
                    .font(StrandFont.captionNumber)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            ProgressView(value: Double(step.rawValue + 1), total: Double(Step.allCases.count))
                .tint(StrandPalette.accent)
                .accessibilityHidden(true)
        }
    }

    private var ctaTitle: LocalizedStringKey {
        switch step {
        case .welcome: return "Begin"
        case .profile: return "Save & Continue"
        case .done:    return "Enter BioLog"
        default:       return "Continue"
        }
    }

    // MARK: Navigation

    /// Leaving the Notifications step is where iOS is asked for permission, once. The step moves on whatever the answer.
    private func next(bonded: Bool) {
        switch step {
        case .scan where !bonded:
            show(.profile)
        case .notifications:
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                guard settings.authorizationStatus == .notDetermined else {
                    Task { @MainActor in show(.appearance) }
                    return
                }
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
                    Task { @MainActor in show(.appearance) }
                }
            }
        case .done:
            onFinished()
        default:
            if let following = Step(rawValue: step.rawValue + 1) { show(following) }
        }
    }

    private func back(bonded: Bool) {
        show(step == .profile && !bonded ? .scan : Step(rawValue: step.rawValue - 1) ?? .welcome)
    }

    private func show(_ target: Step) {
        withAnimation(StrandMotion.gentle) { step = target }
    }

    private var stepTransition: AnyTransition {
        .asymmetric(
            insertion: .move(edge: .trailing).combined(with: .opacity),
            removal: .move(edge: .leading).combined(with: .opacity)
        )
    }
}

/// Back and Continue. Continue waits for the basics every score needs, and both wait for a running import.
private struct WizardFooter: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var profile: ProfileStore
    let asksForProfile: Bool
    let canGoBack: Bool
    let title: LocalizedStringKey
    let onBack: (_ bonded: Bool) -> Void
    let onNext: (_ bonded: Bool) -> Void

    private var missing: [ProfileBasic] {
        #if os(iOS)
        return asksForProfile ? ProfileBasic.allCases.filter(profile.missing.contains) : []
        #else
        return []
        #endif
    }

    var body: some View {
        VStack(spacing: NoopMetrics.gap) {
            if !missing.isEmpty {
                Text("Still needed: \(missing.map(\.label).joined(separator: ", "))")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: NoopMetrics.gap) {
                NoopButton("Back", kind: .secondary, fullWidth: true) { onBack(model.live.bonded) }
                    .disabled(!canGoBack || model.hasActiveImport)
                NoopButton(title, kind: .primary, fullWidth: true) { onNext(model.live.bonded) }
                    .disabled(!missing.isEmpty || model.hasActiveImport)
            }
        }
        .padding(.top, NoopMetrics.gap)
    }
}

/// Hidden, isolated observer — re-renders on live updates (it's just Color.clear, so no
/// visible cost) and fires `onBonded` when the strap bonds, keeping the main wizard body
/// out of the per-tick re-render path that caused flicker.
private struct BondWatcher: View {
    @EnvironmentObject private var live: LiveState
    let onBonded: () -> Void
    var body: some View {
        Color.clear.onChangeCompat(of: live.bonded) { newValue in if newValue { onBonded() } }
    }
}

// MARK: - Step 1 · Welcome

private struct WelcomeStep: View {
    @State private var appear = false
    var body: some View {
        StepShell {
            VStack(spacing: 24) {
                Spacer()
                // The hero mark — the Engraved titanium BrandMark (open gold ring +
                // core dot on a brushed-titanium tile). Clean and flat; it draws in
                // with a calm scale + fade, no glow.
                BrandMark(size: 120)
                    .scaleEffect(appear ? 1 : 0.92)
                    .opacity(appear ? 1 : 0)
                Text("all your data, none of the cloud")
                    .font(StrandFont.title2)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .opacity(appear ? 1 : 0)
                Text("A private window into your recovery, sleep and strain. Read straight from your strap, kept only on \(Platform.deviceNounPhrase).")
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                    .opacity(appear ? 1 : 0)
                Spacer()
            }
        }
        .onAppear { withAnimation(StrandMotion.hero) { appear = true } }
    }
}

// MARK: - Step 2 · What it does

private struct WhatItDoesStep: View {
    private struct Slide: Identifiable {
        let id = UUID()
        let icon: String
        let tint: Color
        let title: String
        let body: String
    }

    private let slides: [Slide] = [
        .init(icon: "circle.dashed.inset.filled",
              tint: StrandPalette.accent,
              title: String(localized: "See recovery, beautifully"),
              body: String(localized: "A signature ring distils HRV, resting heart rate and sleep into one calm read on whether to push or rest.")),
        .init(icon: "waveform.path.ecg",
              tint: StrandPalette.accent,
              title: String(localized: "Watch your heart, live"),
              body: String(localized: "Connect a WHOOP, a heart-rate strap or a gym machine and watch each beat in real time: heart rate, variability and zones as they happen. Already have history elsewhere? Import it from WHOOP, Apple Health, Oura, Fitbit or Garmin.")),
        .init(icon: "lock.shield",
              tint: StrandPalette.statusPositive,
              title: String(localized: "Own your data, offline"),
              body: String(localized: "Everything lives on \(Platform.deviceNounPhrase). No account, no sync, no cloud. Your thread is yours alone.")),
    ]

    var body: some View {
        StepShell(title: String(localized: "What BioLog does"), subtitle: String(localized: "Three quiet promises.")) {
            VStack(spacing: 14) {
                ForEach(Array(slides.enumerated()), id: \.element.id) { index, slide in
                    SlideRow(slide: slide, index: index)
                }
            }
        }
    }

    private struct SlideRow: View {
        let slide: Slide
        let index: Int
        @State private var shown = false
        var body: some View {
            StrandCard {
                HStack(spacing: 16) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(slide.tint.opacity(0.14))
                            .frame(width: 46, height: 46)
                        Image(systemName: slide.icon)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(slide.tint)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(slide.title)
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.textPrimary)
                        Text(slide.body)
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 14)
            .onAppear {
                withAnimation(StrandMotion.gentle.delay(Double(index) * 0.10)) { shown = true }
            }
        }
    }
}

// MARK: - Step 2.5 · What to expect (independent / experimental / 5-MG framing)

private struct ExpectationsStep: View {
    @State private var shown = false
    var body: some View {
        StepShell(title: String(localized: "What to expect"),
                  subtitle: String(localized: "A few honest words, so nothing's a surprise.")) {
            VStack(spacing: 12) {
                ForEach(Array(AppChangelog.expectations.enumerated()), id: \.element.id) { index, e in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: e.icon)
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(StrandPalette.accent)
                            .frame(width: 26)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(e.title).font(StrandFont.headline)
                                .foregroundStyle(StrandPalette.textPrimary)
                            Text(e.body).font(StrandFont.subhead)
                                .foregroundStyle(StrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .frame(maxWidth: 520, alignment: .leading)
                    .background(NoopPanelSurface(cornerRadius: 14))
                    .opacity(shown ? 1 : 0)
                    .offset(y: shown ? 0 : 8)
                    .animation(StrandMotion.gentle.delay(Double(index) * 0.08), value: shown)
                }

                #if os(iOS)
                // The iPhone-only reality: this is a sideloaded build, so set the re-sign + unlock
                // expectation up front rather than letting it surprise people later (#222 / cert expiry).
                expectationRow(
                    icon: "iphone.gen3",
                    title: String(localized: "Installed outside the App Store"),
                    body: String(localized: "On iPhone this is a sideloaded build. Re-sign it about every 7 days on a free Apple ID (longer on a paid account). After your phone reboots, unlock it once so BioLog can read and sync its data.")
                )
                .opacity(shown ? 1 : 0)
                .offset(y: shown ? 0 : 8)
                .animation(StrandMotion.gentle.delay(Double(AppChangelog.expectations.count) * 0.08), value: shown)
                #endif
            }
        }
        .onAppear { shown = true }
    }

    /// One expectation callout, matching the data-driven rows above so the iOS-only addition is visually
    /// identical to the rest of the list.
    private func expectationRow(icon: String, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(StrandPalette.accent)
                .frame(width: 26)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(body).font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: 520, alignment: .leading)
        .background(NoopPanelSurface(cornerRadius: 14))
    }
}

// MARK: - Step 3 · Bluetooth priming

private struct BluetoothStep: View {
    var body: some View {
        StepShell(title: String(localized: "A quick word before we connect"),
                  subtitle: String(localized: "\(Platform.deviceNoun) will ask for Bluetooth in a moment.")) {
            VStack(spacing: 24) {
                IconBadge(icon: "wave.3.right")

                InfoCard(
                    icon: "lock.fill",
                    tint: StrandPalette.statusPositive,
                    title: String(localized: "Nothing leaves your \(Platform.deviceNoun)"),
                    message: String(localized: "BioLog talks to your strap directly over Bluetooth Low Energy. There's no server in the middle. The connection is local, and so is every reading it pulls in.")
                )

                Text("When the system prompt appears, choose Allow so BioLog can find your strap.")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }
        }
    }
}

// MARK: - Step 4 · Wear & wake

private struct WearStep: View {
    var body: some View {
        StepShell(title: String(localized: "Put your strap on"),
                  subtitle: String(localized: "And make sure it's charged.")) {
            VStack(spacing: 22) {
                IconBadge(icon: "applewatch.side.right")

                VStack(spacing: 12) {
                    Checkline(text: String(localized: "Wear it snug on your wrist or bicep, sensor against skin."))
                    Checkline(text: String(localized: "Give it a few minutes of charge if the battery is low."))
                    Checkline(text: String(localized: "Keep it within about a metre of \(Platform.deviceNounPhrase)."))
                }
                .frame(maxWidth: 440)
            }
        }
    }
}

// MARK: - Step 5 · Scan

private struct ScanStep: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState

    @State private var scanning = false
    @State private var showHelp = false

    /// Which strap to look for — shared with the Live screen via the same key.
    @AppStorage("selectedWhoopModel") private var selectedModelRaw = WhoopModel.whoop4.rawValue
    private var selectedModel: WhoopModel { WhoopModel(rawValue: selectedModelRaw) ?? .whoop4 }

    var body: some View {
        StepShell(title: String(localized: "Find your strap"),
                  subtitle: live.bonded ? String(localized: "Bonded. You're set.") : String(localized: "Pick your strap below, then tap Scan. BioLog will find it.")) {
            VStack(spacing: 24) {
                IconBadge(icon: live.bonded ? "checkmark" : "dot.radiowaves.left.and.right",
                          tint: live.bonded ? StrandPalette.statusPositive : StrandPalette.accent)

                statusLine

                if !live.bonded {
                    VStack(spacing: 8) {
                        Text("Which strap are you pairing?").font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                        SegmentedPillControl(
                            WhoopModel.allCases,
                            selection: Binding(
                                get: { selectedModel },
                                set: { restartScan(for: $0) }
                            ),
                            label: { $0.displayName }
                        )
                    }

                    // Proactive 5/MG guidance (#130): the strap bonds to one host at a time, so a scan
                    // here finds nothing while it's still paired in the official WHOOP app.
                    if selectedModel == .whoop5mg {
                        Text("WHOOP 5.0/MG pairs with one app at a time. If nothing's found, unpair it in the official WHOOP app and fully close that app, then Scan.")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 360)
                    }

                    Button(action: { startScan() }) {
                        Label(scanning ? "Scanning…" : "Scan", systemImage: "dot.radiowaves.left.and.right")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(scanning)

                    DisclosureToggle(open: $showHelp, label: String(localized: "Don't see it?"))

                    if showHelp { reassurance }

                    // WHOOP is NOOP's primary band, so onboarding leads with it — but it isn't required.
                    // Make that obvious so a non-WHOOP user doesn't feel stuck here: they can continue now
                    // and pair a heart-rate strap or import data afterwards (in Devices / Data Sources).
                    Text("No WHOOP? You can still continue. Pair a heart-rate strap (Polar, Wahoo, Coospo, Garmin HRM…) or a gym machine under Devices, or import from WHOOP, Apple Health, Oura, Fitbit, Garmin and more under Data Sources. You can do either any time.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 360)
                }
            }
        }
        .onDisappear { scanning = false }
    }

    private var statusLine: some View {
        Group {
            if live.bonded {
                StatePill("Connected", tone: .positive)
            } else if live.connected {
                StatePill("Connecting…", tone: .warning, pulsing: true)
            } else if scanning {
                StatePill("Searching", tone: .accent, pulsing: true)
            } else {
                StatePill("Ready to scan", tone: .neutral, showsDot: false)
            }
        }
    }

    private func startScan(model scanModel: WhoopModel? = nil) {
        let modelToScan = scanModel ?? selectedModel
        scanning = true
        showHelp = false
        model.scan(model: modelToScan)
        // Surface the reassurance card if we haven't bonded after a calm beat.
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
            if !live.bonded {
                scanning = false
                withAnimation(StrandMotion.gentle) { showHelp = true }
            }
        }
    }

    private func restartScan(for newModel: WhoopModel) {
        selectedModelRaw = newModel.rawValue
        guard !live.bonded else { return }
        model.disconnect()
        startScan(model: newModel)
    }

    // The calm, never-alarmist "can't find it" card.
    private var reassurance: some View {
        StrandCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(StrandPalette.statusWarning)
                    Text("Don't see it? That's normal.")
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                }

                Text("You don't pair a WHOOP strap from your \(Platform.deviceNoun)'s Bluetooth settings. It advertises on a custom profile that only apps like BioLog can find, so don't try to pair it there. If a WHOOP is already listed there from an earlier pairing, leave it unless BioLog's re-pair steps ask you to forget it.")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider().overlay(StrandPalette.hairline)

                VStack(alignment: .leading, spacing: 10) {
                    Checkline(text: String(localized: "It's charged and worn. The sensor needs skin contact to wake."))
                    Checkline(text: String(localized: "It isn't held by the WHOOP phone app. Only one host at a time: close the app or turn off its Bluetooth."))
                    Checkline(text: String(localized: "It's within about a metre of \(Platform.deviceNounPhrase)."))
                }

                Button(action: retry) {
                    Label("Try again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: 480)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private func retry() {
        withAnimation(StrandMotion.gentle) { showHelp = false }
        startScan()
    }
}

// MARK: - Step 6 · Bonding celebration

private struct BondedStep: View {
    @EnvironmentObject private var live: LiveState

    var body: some View {
        StepShell {
            VStack(spacing: 24) {
                ZStack {
                    RecoveryRing(score: 100, supporting: nil, diameter: 200, lineWidth: 14, showsLabel: false)
                    Image(systemName: "checkmark")
                        .font(.system(size: 44, weight: .bold))
                        .foregroundStyle(StrandPalette.statusPositive)
                }
                .accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text("You're connected.")
                        .font(StrandFont.title1)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text(batteryLine)
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            }
            .padding(.top, 60)
        }
    }

    private var batteryLine: String {
        if let pct = LiveConsoleReadout.batteryPercent(activeIsWhoop: true, whoopPct: live.batteryPct, ringPct: nil) {
            return String(localized: "Your strap is bonded · \(pct)% battery.")
        }
        return String(localized: "Your strap is bonded and ready to stream.")
    }
}

// MARK: - Step 7 · Profile

private struct ProfileStep: View {
    @EnvironmentObject private var profile: ProfileStore
    // The stored profile is always SI. Body measurements and exercise distance can follow the regional
    // conventions independently; an unset distance choice follows the body choice for compatibility.
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    private var unitSystem: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }
    private var distanceUnitSystem: UnitSystem {
        UnitPrefs.resolveDistance(system: unitSystem, override: distanceSystemRaw)
    }

    var body: some View {
        StepShell(title: String(localized: "About you"),
                  subtitle: String(localized: "So your zones, calories and on-device scoring start from the right numbers.")) {
            VStack(spacing: 16) {
                NoopCard(padding: 18) {
                    #if os(iOS)
                    ProfileBasicsRows(profile: profile) { WeightRow(profile: profile) }
                    #else
                    macRows
                    #endif
                }
                NoopCard(padding: 18) {
                    VStack(alignment: .leading, spacing: 14) {
                        units("Body measurements", metric: String(localized: "Metric"), imperial: String(localized: "Imperial"), unitSystem) {
                            unitSystemRaw = $0.rawValue
                        }
                        Divider().overlay(StrandPalette.hairline)
                        units("Exercise distance & pace", metric: String(localized: "Kilometres"), imperial: String(localized: "Miles"), distanceUnitSystem) {
                            distanceSystemRaw = $0.rawValue
                        }
                    }
                }
                if !profile.missing.contains(.birthday) {
                    HStack(spacing: 8) {
                        Image(systemName: "heart").foregroundStyle(StrandPalette.accent).accessibilityHidden(true)
                        Text("Estimated max heart rate · \(profile.hrMax) bpm")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                }
            }
        }
    }

    private func units(_ title: LocalizedStringKey, metric: String, imperial: String, _ value: UnitSystem,
                       _ onPick: @escaping (UnitSystem) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).strandOverline()
            SegmentedPillControl([UnitSystem.metric, .imperial], selection: Binding(get: { value }, set: onPick),
                                 fillsAvailableWidth: true) { $0 == .metric ? metric : imperial }
        }
    }

    #if os(macOS)
    private var macRows: some View {
        VStack(spacing: 18) {
            DatePicker(selection: $profile.dateOfBirth, in: ProfileStore.dateOfBirthRange, displayedComponents: .date) {
                FieldRow(label: String(localized: "Date of birth"), value: String(localized: "\(profile.age) yrs"))
            }
            Picker("Sex", selection: $profile.sex) {
                Text("Male").tag("male")
                Text("Female").tag("female")
                Text("Other").tag("nonbinary")
            }
            .pickerStyle(.segmented)
            Stepper(value: $profile.weightKg, in: 30...250, step: 0.5) {
                FieldRow(label: String(localized: "Weight"),
                         value: UnitFormatter.massFromKilograms(profile.weightKg, system: unitSystem))
            }
            Stepper(value: $profile.heightCm, in: 120...230, step: 1) {
                FieldRow(label: String(localized: "Height"),
                         value: UnitFormatter.heightFromCentimeters(profile.heightCm, system: unitSystem))
            }
        }
    }
    #endif
}

// MARK: - Step 8 · Import (optional)

private struct ImportStep: View {
    @EnvironmentObject private var model: AppModel
    #if os(iOS)
    @EnvironmentObject private var health: HealthKitBridge
    #endif
    @State private var showingImporter = false
    @State private var importTarget: ImportTarget = .whoop

    var body: some View {
        StepShell(title: String(localized: "Bring your history"),
                  subtitle: String(localized: "Optional: import now, or continue and return to Data Sources later.")) {
            VStack(spacing: 18) {
                IconBadge(icon: "square.and.arrow.down")

                InfoCard(
                    icon: "clock.arrow.circlepath",
                    tint: StrandPalette.accent,
                    title: String(localized: "History fills the dashboard immediately"),
                    message: String(localized: "A WHOOP export backfills recovery, strain, sleep and workouts. Apple Health can add HR, HRV, sleep, SpO₂, steps, workouts and weight.")
                )

                StrandCard {
                    VStack(spacing: 10) {
                        ImportActionButton(
                            title: model.isImporting(.whoop) ? String(localized: "Importing…") : String(localized: "Import WHOOP export"),
                            systemImage: "tray.and.arrow.down",
                            disabled: model.hasActiveImport
                        ) {
                            presentImporter(.whoop)
                        }
                        ImportActionButton(
                            title: model.isImporting(.appleHealth) ? String(localized: "Working…") : String(localized: "Import Apple Health export"),
                            systemImage: "heart.fill",
                            disabled: model.hasActiveImport
                        ) {
                            presentImporter(.appleHealth)
                        }
                    }
                }
                .frame(maxWidth: 480)

                #if os(iOS)
                if health.auth != .unavailable && health.auth != .entitlementMissing { AppleHealthSyncCard() }
                #endif

                if model.hasActiveImport {
                    ProgressView()
                        .controlSize(.small)
                        .tint(StrandPalette.accent)
                }

                // Show the summary for the source the user last imported, styled off the typed
                // failure flag (not a substring match) so real errors read as warnings.
                if let summary = lastSummary {
                    Text(summary)
                        .font(StrandFont.subhead)
                        .foregroundStyle(model.importFailed(importKind) ? StrandPalette.statusWarning : StrandPalette.statusPositive)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                }
            }
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: importTarget.allowedContentTypes,
            allowsMultipleSelection: false
        ) { result in
            handleImportResult(result, for: importTarget)
        }
    }

    /// The AppModel source kind matching the last-chosen import target.
    private var importKind: DataSourceImportKind {
        switch importTarget {
        case .whoop: return .whoop
        case .appleHealth: return .appleHealth
        }
    }

    /// The summary for the source the user last imported in this step.
    private var lastSummary: String? {
        switch importTarget {
        case .whoop: return model.whoopImportSummary
        case .appleHealth: return model.appleHealthImportSummary
        }
    }

    private func presentImporter(_ target: ImportTarget) {
        importTarget = target
        #if os(iOS)
        // As in Data Sources: the picker that copies also fetches a file still in iCloud (#179).
        Task {
            guard let url = await DocumentPicker.importFile(target.allowedContentTypes) else { return }
            handleImportResult(.success([url]), for: target)
        }
        #else
        showingImporter = true
        #endif
    }

    private func handleImportResult(_ result: Result<[URL], Error>, for target: ImportTarget) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        switch target {
        case .whoop:
            model.importWhoop(url: url)
        case .appleHealth:
            model.importAppleHealth(url: url)
        }
    }

    private enum ImportTarget {
        case whoop
        case appleHealth

        var allowedContentTypes: [UTType] {
            // See DataSourcesView: `.folder` is a macOS-only affordance (pick an unzipped export
            // directory). On iOS it greys out the .zip in the Files picker (issue #179), so iOS
            // offers only the concrete file types.
            switch self {
            case .whoop:
                #if os(macOS)
                return [.zip, .folder]
                #else
                return [.zip]
                #endif
            case .appleHealth:
                #if os(macOS)
                return [.zip, .xml, .folder]
                #else
                return [.zip, .xml]
                #endif
            }
        }
    }
}

// MARK: - Step 9 · Notifications (wrist alerts priming)

private struct NotificationsStep: View {
    var body: some View {
        StepShell(title: String(localized: "Stay in the loop"),
                  subtitle: String(localized: "BioLog can tap your wrist when your \(Platform.deviceNoun) needs you. No glance at the screen required.")) {
            VStack(spacing: 24) {
                IconBadge(icon: "bell.badge")

                #if os(iOS)
                // iOS gives an app no way to observe *other* apps' notifications, and the per-app picker
                // behind it is NSWorkspace-based (macOS-only). So drop the cross-app relay claim here and
                // keep only what iOS genuinely does: NOOP's own strain nudges + smart alarm buzz the strap
                // directly over BLE.
                InfoCard(
                    icon: "applewatch.radiowaves.left.and.right",
                    tint: StrandPalette.statusPositive,
                    title: String(localized: "A buzz, not a banner"),
                    message: String(localized: "BioLog taps your strap so an alert lands on your wrist instead of your screen. No need to reach for it. Everything stays on \(Platform.deviceNounPhrase).")
                )

                VStack(spacing: 12) {
                    Checkline(text: String(localized: "Strain nudges and your smart alarm tap your wrist the moment they fire."))
                    Checkline(text: String(localized: "It all stays on your strap and \(Platform.deviceNounPhrase): no account, no cloud."))
                }
                .frame(maxWidth: 460)
                #else
                InfoCard(
                    icon: "applewatch.radiowaves.left.and.right",
                    tint: StrandPalette.statusPositive,
                    title: String(localized: "A buzz, not a banner"),
                    message: String(localized: "When the \(Platform.deviceNoun) apps you choose send a notification, BioLog taps your strap: Slack, Calendar, Messages, whatever matters. Everything stays on \(Platform.deviceNounPhrase).")
                )

                VStack(spacing: 12) {
                    Checkline(text: String(localized: "Pick which apps reach your wrist in Settings → Notifications."))
                    Checkline(text: String(localized: "Strain nudges and your smart alarm tap your wrist the same way."))
                }
                .frame(maxWidth: 460)
                #endif
            }
        }
    }
}

// MARK: - Step 10 · Done

private struct DoneStep: View {
    var body: some View {
        StepShell {
            VStack(spacing: 22) {
                IconBadge(icon: "checkmark", tint: StrandPalette.statusPositive)
                VStack(spacing: 10) {
                    Text("Your thread starts here.")
                        .font(StrandFont.title1)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text("Every beat, every night, every day, woven into one quiet picture of you. Welcome to BioLog.")
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.top, 120)
        }
    }
}

// MARK: - Step shell (shared layout for each page)

/// Lets a brand-new user pick the app's look up front (and learn it's changeable) — the same
/// System / Light / Dark setting that lives in Settings → Appearance. Selecting re-themes the whole
/// app live (the shared `@AppStorage(AppearanceMode.storageKey)` drives `preferredColorScheme`), so
/// the wizard itself IS the preview.
private struct AppearanceStep: View {
    @AppStorage(AppearanceMode.storageKey) private var appearanceRaw = AppearanceMode.system.rawValue
    @Environment(\.colorScheme) private var scheme
    private var binding: Binding<AppearanceMode> {
        Binding(get: { AppearanceMode(rawValue: appearanceRaw) ?? .system },
                set: { appearanceRaw = $0.rawValue })
    }

    var body: some View {
        StepShell(title: String(localized: "Make it yours"),
                  subtitle: String(localized: "BioLog follows your system by default, or pick Light or Dark. You can change this any time in Settings → Appearance.")) {
            VStack(spacing: 18) {
                HStack(spacing: NoopMetrics.gap) {
                    ThemeSwatch(title: "Light", scheme: .light, selected: scheme == .light) { binding.wrappedValue = .light }
                    ThemeSwatch(title: "Dark", scheme: .dark, selected: scheme == .dark) { binding.wrappedValue = .dark }
                }
                NoopCard(padding: 18) {
                    SettingsFormRow("Theme") {
                        SegmentedPillControl(AppearanceMode.allCases, selection: binding) { $0.label }
                    }
                }
            }
        }
    }
}

/// A small sample of the light or the dark look. Tap to choose it.
private struct ThemeSwatch: View {
    let title: LocalizedStringKey
    let scheme: ColorScheme
    let selected: Bool
    let onPick: () -> Void

    var body: some View {
        Button(action: onPick) {
            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    Circle().fill(StrandPalette.accent).frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 5) {
                        Capsule().fill(StrandPalette.surfaceRaised).frame(width: 46, height: 7)
                        Capsule().fill(StrandPalette.hairlineStrong).frame(width: 32, height: 7)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                .background(StrandPalette.surfaceBase, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? StrandPalette.accent : StrandPalette.hairline, lineWidth: selected ? 2 : 1))
                .environment(\.colorScheme, scheme)
                Text(title)
                    .font(StrandFont.footnote)
                    .foregroundStyle(selected ? StrandPalette.accent : StrandPalette.textTertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct StepShell<Content: View>: View {
    var title: String? = nil
    var subtitle: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 20) {
                if title != nil || subtitle != nil {
                    VStack(spacing: 8) {
                        if let title {
                            Text(title)
                                .font(StrandFont.title1)
                                .foregroundStyle(StrandPalette.textPrimary)
                                .multilineTextAlignment(.center)
                        }
                        if let subtitle {
                            Text(subtitle)
                                .font(StrandFont.body)
                                .foregroundStyle(StrandPalette.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(.top, 8)
                }
                content()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        }
        #if os(iOS)
        // #697/#horizontal-swipe parity, see ScreenScaffold. First-run wizard, every step routes
        // through this one shell, so a single fix here covers the whole onboarding flow.
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        #endif
    }
}

// MARK: - Reusable pieces

private struct IconBadge: View {
    let icon: String
    var tint = StrandPalette.accent
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 34, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 86, height: 86)
            .background(tint.opacity(0.14), in: Circle())
            .accessibilityHidden(true)
    }
}

private struct InfoCard: View {
    let icon: String
    let tint: Color
    let title: String
    let message: String
    var body: some View {
        StrandCard {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(tint.opacity(0.14))
                        .frame(width: 40, height: 40)
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text(message)
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: 480)
    }
}

private struct Checkline: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14))
                .foregroundStyle(StrandPalette.statusPositive)
                .padding(.top, 1)
            Text(text)
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

private struct FieldRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack {
            Text(label).strandOverline()
            Spacer()
            Text(value)
                .font(StrandFont.bodyNumber)
                .foregroundStyle(StrandPalette.textPrimary)
        }
    }
}

private struct DisclosureToggle: View {
    @Binding var open: Bool
    let label: String
    var body: some View {
        Button {
            withAnimation(StrandMotion.gentle) { open.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: open ? "chevron.up" : "chevron.down")
                Text(label)
            }
            .font(StrandFont.subhead)
            .foregroundStyle(StrandPalette.accent)
        }
        .buttonStyle(.plain)
    }
}

private struct ImportActionButton: View {
    let title: String
    let systemImage: String
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 18)
                Text(title)
                    .font(StrandFont.subhead.weight(.semibold))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(SecondaryButtonStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.55 : 1)
    }
}

// MARK: - Button styles

private struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(StrandFont.subhead.weight(.semibold))
            .foregroundStyle(StrandPalette.textPrimary)
            .padding(.vertical, 11)
            .padding(.horizontal, 18)
            .background(NoopPanelSurface(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(configuration.isPressed ? StrandPalette.hairlineStrong : StrandPalette.hairline, lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(StrandMotion.interactive, value: configuration.isPressed)
    }
}

// MARK: - Preview

#if DEBUG
private struct OnboardingPreview: View {
    @StateObject private var model = AppModel()
    var body: some View {
        OnboardingWizard(onFinished: {})
            .environmentObject(model)
            .environmentObject(model.live)
            .environmentObject(model.profile)
            .frame(width: 1100, height: 780)
    }
}

#Preview("Onboarding") { OnboardingPreview() }
#endif
