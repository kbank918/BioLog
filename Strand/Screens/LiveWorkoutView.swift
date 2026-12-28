import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

/// Live workout mode (#238) — the in-exercise screen: a big live heart rate, the current HR zone,
/// elapsed time, and live effort building, all from the SAME live feed and scorers the rest of the
/// app uses (no invented numbers). Presented while a manual workout is active, entered from the
/// Start-workout control on Live. End stops the workout and dismisses.
///
/// Live HR is the smoothed `AppModel.bpm`; the zone is derived from the user's HR-max via the shared
/// `HRZones` model; elapsed time ticks from the workout's start (a TimelineView, no manual Timer);
/// effort is the running `ActiveWorkout.liveStrain` (StrainScorer over the captured window).
struct LiveWorkoutView: View {
    @EnvironmentObject private var model: AppModel
    // PERF (scroll/recompose): this screen deliberately does NOT observe `LiveState` directly. A connected
    // strap publishes `LiveState` ~1 Hz (HR + each R-R packet, plus sensor frames), and an
    // `@EnvironmentObject live` here would invalidate the WHOLE body on every tick — the HR hero, effort
    // gauge, zone rail and stats grid all re-evaluate even though they read from `model` (smoothed bpm +
    // scorers), not `live`. The only region that genuinely needs `live` is the additive sensor readout
    // (speed / cadence / power), so it's extracted into the small `SensorRowIfPresent` leaf below that
    // owns its OWN `@EnvironmentObject live`. A sensor/R-R packet now re-renders just that row, not the
    // hero. (`model.live` is its own ObservableObject, so the leaf's `live` is the one that sees the
    // @Published changes — exactly as the parent's direct observation did before.)
    let onClose: () -> Void

    /// Effort display scale (#268) — routes the live Effort read-out through the shared helper so it
    /// matches every other surface. Display-only; the captured value stays stored 0–100.
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.whoop.rawValue
    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }

    /// Keep the screen awake while recording (#703). Opt-in, default off; the toggle lives in Settings.
    /// Read here so we can hold the idle timer off only while this in-exercise screen is up and release it
    /// the moment it leaves, which is exactly the bounded usage Apple asks for. iOS-only (no-op on Mac).
    @AppStorage("workoutKeepScreenOn") private var keepScreenOn = false

    /// Guards the destructive End action behind a confirm (#517) — a stray tap on the compact exit
    /// control must not end the workout instantly with no way back.
    @State private var showEndConfirm = false
    @State private var showDeleteConfirm = false

    @Environment(\.colorScheme) private var scheme

    private var zoneSet: HRZoneSet { model.profile.hrZoneSet }
    private var zone: Int { model.bpm.map { zoneSet.zoneNumber(forBPM: Double($0)) } ?? 0 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
                header
                clock
                heartCard
                WorkoutStats([
                    ("Avg", beats(model.activeWorkout?.avgHr)),
                    ("Peak", beats(model.activeWorkout?.peakHr)),
                    ("Strain", UnitFormatter.effortDisplay(model.activeWorkout?.liveStrain ?? 0, scale: effortScale)),
                ])
                // These two watch their own source, so a GPS fix or a sensor packet redraws only them.
                DistancePaceRowIfPresent(recorder: model.gpsRecorder)
                SensorRowIfPresent()
            }
            .screenPadding()
            .padding(.vertical, NoopMetrics.space6)
            .padding(.bottom, NoopMetrics.space8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        #if os(iOS)
        // #697/#horizontal-swipe parity, see ScreenScaffold. This is the full-screen in-exercise
        // tracker, up for the whole workout, so worth the same defensive fix.
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        #endif
        // Outside the scroll, so End is always in view.
        .safeAreaInset(edge: .bottom, spacing: 0) { controls }
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
        // If the workout ended elsewhere (process restart cleared it), close the screen.
        .onChangeCompat(of: model.activeWorkout == nil) { gone in if gone { onClose() } }
        // Arm the realtime HR stream while the in-exercise screen is up (#681). On a WHOOP 5/MG live HR
        // only flows while the puffin realtime stream is armed; previously only the Live tab armed it, so
        // starting a manual workout straight from Workouts (Live never opened) left `model.bpm == nil` —
        // captureWorkoutSample bailed on every sample and endWorkout silently discarded the empty
        // session. Ref-counted in AppModel, so when this sheet sits over an already-armed Live tab the
        // two balance and neither disarms the other (mirrors Android LiveWorkoutScreen's DisposableEffect
        // requestRealtimeHr/releaseRealtimeHr). Balanced: one start on appear, one stop on disappear.
        .onAppear {
            model.startRealtimeHR()
            // Hold the display awake for the session only if the user opted in (#703).
            if keepScreenOn { ScreenIdle.keepAwake(true) }
        }
        .onDisappear {
            model.stopRealtimeHR()
            // Always release on the way out so the system idle timer resumes. Even if the toggle was
            // flipped off mid-workout, this clears any hold we placed.
            ScreenIdle.keepAwake(false)
        }
        // Confirm before ending (#517): ending still requires an explicit confirm so a stray tap on the
        // compact exit control cannot discard the in-progress recording with no way back.
        .alert("End this workout?",
               isPresented: $showEndConfirm) {
            Button("Cancel", role: .cancel) { }
            Button("End", role: .destructive) {
                model.endWorkout()
                onClose()
            }
        } message: {
            Text("This stops recording and saves what's captured so far. It can't be resumed.")
        }
        .confirmationDialog("Delete", isPresented: $showDeleteConfirm,
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                model.discardWorkout()
                onClose()
            }
            Button("Cancel", role: .cancel) { }
        }
    }

    private var header: some View {
        HStack {
            Text(WorkoutSource.displaySport(model.activeWorkout?.sport ?? "")).font(StrandFont.title1)
                .foregroundStyle(StrandPalette.textPrimary).lineLimit(1)
            Spacer(minLength: 8)
            if model.activeWorkout?.isPaused == true { StatePill("Paused", tone: .neutral) }
            else { StatePill("Recording", tone: .accent) }
        }
    }

    private var clock: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let text = ActiveWorkoutClock.clock(Int(model.activeWorkout?.elapsed() ?? 0))
            Text(verbatim: text).font(StrandFont.clock(56)).foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(Text("Elapsed time")).accessibilityValue(Text(verbatim: text))
        }
    }

    /// The heart rate, its zone, and where that zone sits among the others.
    private var heartCard: some View {
        NoopCard(padding: 18) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    Text(model.bpm == nil ? String(localized: "No heart rate yet") : Self.zoneLabel(zone))
                        .font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: model.bpm.map(String.init) ?? "–").font(StrandFont.display(72))
                        .foregroundStyle(model.bpm == nil ? StrandPalette.textTertiary : StrandPalette.textPrimary)
                    Text("bpm").font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                }
                .accessibilityElement(children: .combine)
                zoneRail
            }
        }
    }

    private var zoneRail: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(0...5, id: \.self) { z in
                    let active = model.bpm != nil && z == zone
                    let color = StrandPalette.hrZoneColor(z)
                    // The zone colours run light to dark in light mode and dark to light in dark mode.
                    let onColor: Color = (scheme == .dark ? z >= 3 : z <= 2) ? .black : .white
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(active ? color : color.opacity(0.18))
                        .frame(height: active ? 44 : 34)
                        .overlay(Text("Z\(z)").font(StrandFont.captionNumber)
                            .foregroundStyle(active ? onColor : StrandPalette.textTertiary))
                }
            }
            .accessibilityHidden(true)
            Group {
                if let band = zoneSet.zones.first(where: { $0.number == zone }) {
                    Text("Zone \(zone): \(Int(band.lower))-\(Int(band.upper)) bpm (\(Int(band.lowerPct * 100))-\(Int(band.upperPct * 100))% max HR)")
                } else {
                    Text("Warming up. Keep moving to climb into Zone 1.")
                }
            }
            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
        }
    }

    private var controls: some View {
        HStack(spacing: NoopMetrics.rowSpacing) {
            NoopButton(model.activeWorkout?.isPaused == true ? "Resume" : "Pause", kind: .secondary, fullWidth: true) {
                model.toggleWorkoutPause()
            }
            NoopButton("Delete", kind: .secondary, fullWidth: true) { showDeleteConfirm = true }
            NoopButton("End", kind: .primary, fullWidth: true) { showEndConfirm = true }
        }
        .screenPadding()
        .padding(.vertical, NoopMetrics.space3)
        .background(StrandPalette.surfaceBase)
    }

    // MARK: - Helpers

    private func beats(_ value: Int?) -> String {
        guard let value, value > 0 else { return "–" }
        return "\(value)"
    }

    static func zoneLabel(_ zone: Int) -> String {
        zone >= 1 ? String(localized: "Zone \(zone) · \(zoneName(zone))") : String(localized: "Below Zone 1")
    }

    private static func zoneName(_ zone: Int) -> String {
        switch zone {
        case 1: return String(localized: "Recovery")
        case 2: return String(localized: "Fat burn")
        case 3: return String(localized: "Aerobic")
        case 4: return String(localized: "Threshold")
        case 5: return String(localized: "Maximum")
        default: return ""
        }
    }
}

/// A row of small numbers on one card.
private struct WorkoutStats: View {
    private let items: [(LocalizedStringKey, String)]
    init(_ items: [(LocalizedStringKey, String)]) { self.items = items }

    var body: some View {
        NoopCard {
            HStack(spacing: 8) {
                ForEach(items.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(items[i].0).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                        Text(verbatim: items[i].1).font(StrandFont.number(24)).foregroundStyle(StrandPalette.textPrimary)
                    }
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// Speed, cadence and power from a connected fitness sensor. Only the values it sends are shown.
private struct SensorRowIfPresent: View {
    @EnvironmentObject private var live: LiveState
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    private var distanceUnitSystem: UnitSystem {
        UnitPrefs.resolveDistance(
            system: UnitSystem(rawValue: unitSystemRaw) ?? .metric,
            override: distanceSystemRaw)
    }

    var body: some View {
        if live.hasSensorMetrics {
            let speed = UnitFormatter.speedFromKilometersPerHour(
                live.sensorSpeedKmh, system: distanceUnitSystem)
            let cadence = LiveState.formatCadence(live.sensorCadence)
            let power = LiveState.formatPowerWatts(live.sensorPowerWatts)
            let items: [(LocalizedStringKey, String)?] = [
                speed.map { ("Speed", $0) }, cadence.map { ("Cadence", "\($0)/min") }, power.map { ("Power", "\($0) W") },
            ]
            WorkoutStats(items.compactMap { $0 })
        }
    }
}

/// Live GPS distance + average pace on the active-workout screen, for distance sports (#1195). The main
/// gap this closes: the recorder already computes and publishes `distanceM` / `paceSecPerKm` on every
/// accepted fix, but they were only ever shown in the post-workout detail view — never live.
///
/// A standalone leaf that owns its OWN `@ObservedObject` on the recorder (the parent `LiveWorkoutView`
/// does not observe it), so a GPS fix re-renders only this card — not the HR hero / effort gauge above,
/// the same scroll-stutter isolation as `SensorRowIfPresent`. Self-gates to nothing until the first
/// accepted fix, so a denied-permission or GPS-less (Mac) session shows no empty card. Mirrors Android's
/// gated distance/pace row in `LiveWorkoutScreen`.
private struct DistancePaceRowIfPresent: View {
    @ObservedObject var recorder: GpsWorkoutRecorder
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    private var distanceUnitSystem: UnitSystem {
        UnitPrefs.resolveDistance(
            system: UnitSystem(rawValue: unitSystemRaw) ?? .metric,
            override: distanceSystemRaw)
    }

    var body: some View {
        // `isRecording` is essential, not just `pointCount > 0`: the recorder is a single long-lived
        // object and `stop()` leaves `pointCount`/`distanceM` intact (only `start()` resets them, and it
        // runs solely for distance sports). Without the `isRecording` guard a non-GPS workout started
        // after a GPS one would show the previous session's stale distance. Together they mean "a GPS
        // recording is live AND has at least one accepted fix" — the Android `gpsEnabled && track` twin.
        if recorder.isRecording, recorder.pointCount > 0 {
            WorkoutStats([
                ("Distance", UnitFormatter.distanceFromMeters(recorder.distanceM, system: distanceUnitSystem)),
                ("Pace", UnitFormatter.paceFromSecPerKm(recorder.paceSecPerKm, system: distanceUnitSystem)),
            ])
        }
    }
}
