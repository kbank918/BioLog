import SwiftUI
#if os(macOS)
import AppKit
#endif
import StrandDesign
import StrandAnalytics
import WhoopProtocol
import WhoopStore
import OuraProtocol

/// Live: the heart rate now, the workout, and the strap.
///
/// `LiveState` publishes about once a second while a strap streams. The heart card and the workout numbers are
/// small views of their own, so a new reading redraws only them.
struct LiveView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    /// Cross-screen navigation — drives the "Manage devices" affordance to the first-class Devices
    /// manager (where bands are paired / switched). The shell (sidebar on macOS, a sheet on iOS) routes
    /// the request; LiveView never needs to know which.
    @EnvironmentObject private var router: NavRouter

    /// Which strap the user is pairing — persists across launches. Drives which
    /// BLE service we scan for so a WHOOP 4.0 scan never hangs on a WHOOP 5 wrist.
    @AppStorage("selectedWhoopModel") private var selectedModelRaw = WhoopModel.whoop4.rawValue
    private var selectedModel: WhoopModel { WhoopModel(rawValue: selectedModelRaw) ?? .whoop4 }

    /// Maps the picked strap model to the HRV-reading source so the spot caveat is honest (#537):
    /// R-R from either WHOOP generation is optical PPG over 0x2A37 (noisier than a chest strap). Mirrors
    /// the Android `LiveScreen` mapping.
    private var hrvSnapshotSource: SpotHrvReading.Source {
        switch selectedModel {
        case .whoop5mg, .whoop4: return .opticalPPG
        }
    }

    /// Effort display scale (#268) — routes the live + saved workout Effort read-outs. Display-only.
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.whoop.rawValue
    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }

    /// Whether the ACTIVE registry device is a WHOOP, resolved once and handed to the leaves.
    private var activeIsWhoop: Bool {
        LiveConsoleReadout.activeIsWhoop(
            devices: model.deviceRegistry?.devices ?? [],
            activeId: model.deviceRegistry?.activeDeviceId,
        )
    }

    /// Whether the ACTIVE registry device is an Oura ring (#2305) — the ring-only affordances below.
    private var activeIsOura: Bool {
        LiveConsoleReadout.activeIsOura(
            devices: model.deviceRegistry?.devices ?? [],
            activeId: model.deviceRegistry?.activeDeviceId,
        )
    }

    /// The live ring's link phase, mirrored off the Oura source (#2305). Meaningful only under
    /// `activeIsOura`; `.disconnected` otherwise.
    private var ringPhase: OuraLiveSource.LinkPhase { model.ouraLinkPhase }

    /// A trusted WHOOP link, for the console readouts and the bond-only controls.
    ///
    /// Gated on the active device actually BEING a WHOOP (#2075). `LiveState` is one object that every
    /// live source writes into, so `connected && bonded` stays true for a bonded strap while an Oura
    /// ring is the device on screen. That showed the WHOOP pill, the WHOOP charge and live WHOOP-only
    /// controls under the ring's name, and made the pill's own ring branch unreachable, because this one
    /// is tested first.
    private var activeConnection: Bool { activeIsWhoop && live.connected && live.bonded }

    /// A non-WHOOP live source (the Oura ring) that is connected and actively streaming live HR. It
    /// authenticates and streams but never reaches a WHOOP encrypted bond, so `bonded` stays false and
    /// `activeConnection` never trips — which left the console reading "stream not yet trusted" for a
    /// perfectly good ring stream. The status copy below treats this as a trusted live stream; the
    /// bond-only feature gates (buzz, alarm, HRV snapshot) keep keying off `activeConnection`. (#69 twin.)
    private var ringStreaming: Bool { live.connected && live.streamingLiveHR }

    /// The display name of the active device from the registry ("WHOOP", a strap's nickname, …) — what
    /// the user is connected to, or would connect to. Falls back to "WHOOP" before the registry opens or
    /// when none is resolvable, keeping the WHOOP-first tone. Drives the active-device readout + copy.
    private var activeDeviceName: String {
        guard let registry = model.deviceRegistry,
              let active = registry.devices.first(where: { $0.id == registry.activeDeviceId })
        else { return "WHOOP" }
        return active.displayName
    }

    /// Live workout mode (#238) — presents the full in-exercise screen while a manual workout is
    /// active. Auto-opens when a workout begins; closing just hides it (the workout keeps recording).
    @State private var showLiveWorkout = false
    @State private var showStartSport = false
    @State private var confirmingEndWorkout = false

    /// Manual HRV snapshot (#127) — presents the "Take an HRV reading" screen as a sheet. Entry sits in
    /// the Session console and is only enabled while bonded (the reading needs the live R-R stream).
    @State private var showHRVSnapshot = false

    var body: some View {
        ScreenScaffold(title: "Live") {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                LiveHeartCard(activeIsOura: activeIsOura)
                if let workout = model.activeWorkout {
                    activeWorkoutCard(workout)
                } else {
                    // The reading needs the live R-R stream (#127), so both wait for a connected strap.
                    if activeConnection {
                        NoopButton("Start workout", systemImage: "figure.run", kind: .primary, fullWidth: true) {
                            showStartSport = true
                        }
                        NoopButton("Take an HRV reading", kind: .secondary, fullWidth: true) { showHRVSnapshot = true }
                    }
                    if let last = model.lastWorkout { workoutSavedRow(last) }
                }
                strapCard
            }
        }
        .onAppear { refreshLiveSession(); consumeActiveWorkoutRequest() }
        .onDisappear { model.stopRealtimeHR() }
        // A fresh bond/connection re-arms the BLE stream (Apple must re-send startRealtime on a new
        // connection) WITHOUT bumping the ref-count — `refreshLiveSession`'s `startRealtimeHR` already
        // counted this screen once on `.onAppear`, balanced by the single `stopRealtimeHR` above.
        // Re-counting here (multiple bonded/connected events per appearance, one disappear) would leave
        // the stream stuck armed after leaving Live (#681 ref-count balance).
        .onChangeCompat(of: live.bonded) { _ in reconnectLiveSession() }
        .onChangeCompat(of: live.connected) { _ in reconnectLiveSession() }
        // Live workout mode (#238): open the in-exercise screen the moment a workout starts.
        .onChangeCompat(of: model.activeWorkout != nil) { active in if active { showLiveWorkout = true } }
        .sheet(isPresented: $showLiveWorkout) {
            LiveWorkoutView(onClose: { showLiveWorkout = false })
                .environmentObject(model)
                .environmentObject(live)
        }
        // Pick a named sport before starting (#519) — the live workout view then opens
        // off the activeWorkout change above, so no extra navigation is needed here.
        .workoutSelectionCover(isPresented: $showStartSport) {
            StartWorkoutSheet { name in model.startWorkout(sport: name) }
        }
        // Manual HRV snapshot (#127) — a still, seated 60s R-R reading.
        .sheet(isPresented: $showHRVSnapshot) {
            // Tell the reading where its R-R is coming from so the caveat is honest (#537): a WHOOP 5/MG
            // derives R-R from the optical pulse signal (noisier), as does a WHOOP 4, unlike an
            // electrical chest strap. Driven off the picked strap model, mirroring the Android twin.
            HRVSnapshotView(onClose: { showHRVSnapshot = false }, source: hrvSnapshotSource)
                .environmentObject(model)
                .environmentObject(live)
        }
        .alert("End this workout?", isPresented: $confirmingEndWorkout) {
            Button("Cancel", role: .cancel) { }
            Button("End workout", role: .destructive) {
                model.endWorkout()
            }
        } message: {
            Text("This stops recording and saves what's captured so far. It can't be resumed.")
        }
    }

    private func activeWorkoutCard(_ w: AppModel.ActiveWorkout) -> some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    if !w.isPaused { Circle().fill(StrandPalette.accent).frame(width: 8, height: 8) }
                    Text(verbatim: w.isPaused ? String(localized: "Paused") : w.sport).font(StrandFont.headline)
                        .foregroundStyle(w.isPaused ? StrandPalette.textSecondary : StrandPalette.textPrimary).lineLimit(1)
                    Spacer()
                    // Re-render once a second so the elapsed clock ticks without a manual Timer.
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(ActiveWorkoutClock.clock(Int(w.elapsed(at: context.date))))
                            .font(StrandFont.clock(22)).foregroundStyle(StrandPalette.textPrimary)
                    }
                }
                HStack(spacing: 0) {
                    stat("Avg", w.avgHr > 0 ? "\(w.avgHr)" : "–")
                    stat("Peak", w.peakHr > 0 ? "\(w.peakHr)" : "–")
                    stat("Strain", UnitFormatter.effortDisplay(w.liveStrain, scale: effortScale))
                }
                HStack(spacing: NoopMetrics.rowSpacing) {
                    NoopButton(w.isPaused ? "Resume" : "Pause", kind: .secondary, fullWidth: true) {
                        model.toggleWorkoutPause()
                    }
                    // Re-open the full live workout screen (#238) after it's been dismissed.
                    NoopButton("Open", kind: .secondary, fullWidth: true) { showLiveWorkout = true }
                }
                NoopButton("End workout", kind: .destructive, fullWidth: true) { confirmingEndWorkout = true }
            }
        }
    }

    private func stat(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            Text(verbatim: value).font(StrandFont.number(17)).foregroundStyle(StrandPalette.textPrimary)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func workoutSavedRow(_ row: WorkoutRow) -> some View {
        let mins = Int((row.durationS ?? 0) / 60)
        let parts = [String(localized: "\(mins) min"), row.avgHr.map { String(localized: "\($0) avg bpm") },
                     row.strain.map { String(localized: "strain \(UnitFormatter.effortDisplay($0, scale: effortScale))") }].compactMap { $0 }
        return HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(StrandPalette.accent)
            Text("Workout saved · \(parts.joined(separator: " · "))")
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }

    /// Whether the low-bandwidth standard-HR fallback note should render. The note explains that live HR
    /// is coming over the standard BLE Heart-Rate profile because the radio couldn't sustain the full
    /// stream (#80). Shown only when LiveState carries a non-empty note string; pure so it's unit-testable
    /// without standing up a SwiftUI view.
    static func shouldShowStandardHRNote(_ note: String?) -> Bool {
        guard let note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return true
    }

    // MARK: - Strap

    private var strapState: (LocalizedStringKey, StrandTone) {
        if activeConnection { return live.encryptedBond ? ("Connected", .positive) : ("Live HR (not fully paired)", .warning) }
        if ringStreaming { return ("Streaming", .positive) }
        return live.connected ? ("Connecting…", .warning) : ("Disconnected", .critical)
    }

    /// Everything about the connected device: what it is, whether it is connected, and the few things to do with it.
    private var strapCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 14) {
                Button { router.openDevices() } label: {
                    HStack(spacing: 8) {
                        Text(verbatim: activeDeviceName).font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.textPrimary).lineLimit(1)
                        Spacer(minLength: 8)
                        StatePill(strapState.0, tone: strapState.1)
                        Image(systemName: "chevron.right").font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the Devices screen, where you pair and switch bands.")

                HStack(spacing: 0) {
                    stat("Battery", batteryLabel)
                    stat("Worn", wornLabel)
                    stat("Last sync", lastSyncLabel)
                }

                // Why it is in this state and what to try. The first is the wiped-bond case: forget and pair again.
                if let guide = live.reconnectGuide { help("Your strap needs help to reconnect: steps below", guide) }
                if let hint = live.pairingHint { help("Live HR works. Free the strap to unlock buzz, alarms & sync", hint) }
                if Self.shouldShowStandardHRNote(live.standardHRMode) { detail(live.standardHRMode ?? "") }
                if live.backfilling {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); detail(String(localized: "Syncing your strap history…")) }
                } else if let error = live.lastSyncError {
                    VerdictNote(error, .watch, font: StrandFont.footnote)
                }

                // Connect, sync and buzz are the WHOOP path (#2305); a ring has only its own reconnect.
                if activeIsWhoop, !activeConnection {
                    modelPicker
                    NoopButton(live.connected ? "Re-scan" : "Connect", kind: .primary, fullWidth: true) {
                        model.scan(model: selectedModel)
                    }
                } else if activeIsWhoop {
                    HStack(spacing: NoopMetrics.rowSpacing) {
                        // historyReady is the sync's own precondition: without it the tap would be declined in silence.
                        if live.historyReady {
                            NoopButton("Sync now", kind: .secondary, fullWidth: true) { model.ble.syncNow() }
                                .disabled(live.backfilling)
                        }
                        // #921: the confirmed one-shot sequence, not a bare pattern write.
                        NoopButton("Buzz strap", kind: .secondary, fullWidth: true) { model.buzzStrapOnce() }
                    }
                } else if activeIsOura {
                    detail(LiveRingCopy.status(ringPhase, streaming: ringStreaming))
                    // In every phase: a ring parked in `.authenticating` (#2303) is the case this exists for.
                    NoopButton("Reconnect ring", kind: .primary, fullWidth: true) { model.reconnectOuraRing() }
                }
            }
        }
    }

    private func help(_ title: LocalizedStringResource, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            VerdictNote(String(localized: title), .watch, font: StrandFont.subhead)
            detail(text)
        }
        .accessibilityElement(children: .combine)
    }

    private func detail(_ text: String) -> some View {
        Text(verbatim: text).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The ACTIVE device's charge, never the strap's under a ring's name (#2075).
    private var batteryLabel: String {
        LiveConsoleReadout.batteryPercent(
            activeIsWhoop: activeIsWhoop, whoopPct: live.batteryPct, ringPct: live.ouraBatteryPct,
        ).map { "\($0)%" } ?? "–"
    }

    /// `worn` is only updated on a live link. A ring reports its own wear state, and one that streams is worn (#218).
    private var wornLabel: String {
        guard activeConnection || ringStreaming else { return "–" }
        let worn = live.ouraWearState.map { $0 == .worn } ?? (live.worn || ringStreaming)
        return worn ? String(localized: "Yes") : String(localized: "No")
    }

    private var lastSyncLabel: String {
        guard let ts = live.lastSyncedAt else { return String(localized: "Never") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: Date(timeIntervalSince1970: ts), relativeTo: Date())
    }

    /// The strap family to scan for. A switch drops the current strap's bond, so the newly picked one connects fresh.
    private var modelPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            SegmentedPillControl(
                WhoopModel.allCases,
                selection: Binding(
                    get: { selectedModel },
                    set: { newModel in
                        guard newModel.rawValue != selectedModelRaw else { return }
                        selectedModelRaw = newModel.rawValue
                        model.prepareStrapSwitch()
                    }
                ),
                label: { $0.displayName }
            )
            // The strap pairs with one app at a time, so a scan finds nothing while the WHOOP app holds it (#130).
            if selectedModel == .whoop5mg {
                Text("WHOOP 5.0/MG pairs with one app at a time. If a scan finds nothing, unpair it in the official WHOOP app and fully close that app, then Scan again.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Live tab appeared: take a ref-count on the realtime stream (arms it on the 0→1 edge) and pull a
    /// battery reading. Balanced by the single `stopRealtimeHR()` on `.onDisappear`.
    private func refreshLiveSession() {
        guard activeConnection else { return }
        model.startRealtimeHR()
        model.getBattery()
    }

    /// Honour a one-shot "Return to workout" from the Today indicator card: present the in-exercise screen
    /// for an already-running workout, then clear the flag. The #238 "a workout just started" transition
    /// trigger never fires for a session that is already in flight, so this is the path that re-opens it.
    /// Guarded on a live `activeWorkout` so a stale flag can never present an empty live-workout sheet, and
    /// it sets the SAME `showLiveWorkout` one-shot the manual re-open button uses (no new sheet machinery).
    private func consumeActiveWorkoutRequest() {
        guard router.presentActiveWorkout else { return }
        router.presentActiveWorkout = false
        if model.activeWorkout != nil { showLiveWorkout = true }
    }

    /// A fresh bond/connection landed while the Live tab is up: re-arm the BLE stream (Apple re-sends
    /// startRealtime on a new connection) and refresh battery — WITHOUT taking another ref-count, since
    /// these events can fire several times per appearance against the single `.onDisappear` release.
    private func reconnectLiveSession() {
        guard activeConnection else { return }
        model.rearmRealtimeIfWanted()
        model.getBattery()
    }
}

// MARK: - Heart rate

/// The heart rate now, its zone and the last minutes of it. One line says why there is none.
private struct LiveHeartCard: View {
    /// Resolved by the parent (#2075), so this card and the strap card speak of the same device.
    let activeIsOura: Bool
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    /// One reading per change, oldest first.
    @State private var recent: [Double] = []

    init(activeIsOura: Bool) { self.activeIsOura = activeIsOura }

    var body: some View {
        NoopCard {
            if let bpm = model.bpm {
                let zone = model.profile.hrZoneSet.zoneNumber(forBPM: Double(bpm))
                let tint = StrandPalette.hrZoneColor(max(1, zone))
                VStack(alignment: .leading, spacing: 16) {
                    ScoreHero("\(bpm)", fraction: Double(bpm) / Double(max(1, model.profile.hrMax)), tint: tint, unit: "bpm") {
                        Text(verbatim: LiveWorkoutView.zoneLabel(zone)).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Heart rate \(bpm) beats per minute")
                    if recent.count >= 2 {
                        LiquidThread(bpm: recent, tint: tint, height: 64).accessibilityHidden(true)
                    }
                }
            } else {
                Text(verbatim: status).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onChangeCompat(of: model.bpm) { bpm in
            guard let bpm else { recent = []; return }
            recent = Array((recent + [Double(bpm)]).suffix(90))
        }
    }

    private var status: String {
        // A ring reads its OWN phase (#2304): `live.connected` is whichever source last wrote it.
        if activeIsOura { return LiveRingCopy.status(model.ouraLinkPhase, streaming: live.connected && live.streamingLiveHR) }
        if live.connected { return String(localized: "Connected, waiting for a streaming state.") }
        return String(localized: "Live heart rate appears here once a strap is connected.")
    }
}

// MARK: - Ring status copy (#2305)

/// One line per ring link phase, shared by the console centrepiece caption, the above-the-fold callout
/// and the controls row so the three never disagree about what the ring is doing.
enum LiveRingCopy {
    static func status(_ phase: OuraLiveSource.LinkPhase, streaming: Bool) -> String {
        switch phase {
        case .disconnected:   return String(localized: "Ring not connected.")
        case .connecting:     return String(localized: "Connecting to the ring…")
        case .authenticating: return String(localized: "Connected, authenticating…")
        case .authenticated:
            return streaming
                ? String(localized: "Live heart rate is flowing from the ring.")
                : String(localized: "Connected, waiting for live heart rate.")
        }
    }
}
