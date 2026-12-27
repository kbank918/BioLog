//  VitalsPage.swift
//  BioLog's Vitals page: what the strap measured overnight, the weekly scores and the way into the Lab Book.
//  The Mac app keeps HealthView.

#if os(iOS)
import StrandAnalytics
import StrandDesign
import SwiftUI
import WhoopStore

struct VitalsPage: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var profile: ProfileStore
    @AppStorage(AppModel.cycleAwarenessKey) private var cycleEnabled = false
    @AppStorage(AppModel.cycleAwarenessHiddenKey) private var cycleHidden = false

    var body: some View {
        ScreenScaffold(title: "Vitals", onRefresh: { model.ble.syncNow(); await repo.refresh() }) {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                if repo.days.isEmpty {
                    SyncStatusSection()
                    ComingSoon(what: "No biometrics yet. Import your WHOOP export (and Apple Health if you have it) in Data Sources to fill this in.")
                } else {
                    OvernightVitals()
                    WeeklyScores()
                    if hasSkinTempNews { SkinTempSection() }
                    NavigationLink(value: TabRoute.labBook) {
                        NoopCard(padding: 0) {
                            SettingsLinkLabel("Lab Book", icon: "books.vertical.fill",
                                              detail: "Bloods, blood pressure, body numbers")
                                .frame(minHeight: 64)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// The section only takes room when it has something to say.
    private var hasSkinTempNews: Bool {
        if let illness = model.illnessSignal, illness.level != .quiet { return true }
        if let phase = model.circadianPhase, phase.confidence != .unreadable { return true }
        return cycleEnabled ? model.cyclePhase != nil
            : ProfileStore.cycleAwarenessVisible(sex: profile.sex, hidden: cycleHidden)
    }
}

private struct OvernightVitals: View {
    @EnvironmentObject private var repo: Repository
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.skinTempDisplayKey) private var skinTempDisplayRaw = ""
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""

    @State private var spo2CandidateByDay: [String: Double] = [:]
    @State private var hrvOverCountByDay: [String: Double] = [:]
    @State private var cuffRows: [LabMarkerRow] = []

    var body: some View {
        let unit = UnitPrefs.resolveTemperature(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: temperatureRaw)
        let readings = BodyVitalSigns.readings(
            sourceRows: repo.vitalMetricRows, temperatureUnit: unit, spo2CandidateByDay: spo2CandidateByDay,
            hrvOverCountByDay: hrvOverCountByDay,
            skinTempPreferred: SkinTempDisplay.Kind(rawValue: skinTempDisplayRaw) ?? .absolute)
        let newest = readings.compactMap(\.day).max()
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let newest {
                    Text("as of \(BodyVitalReading.dayLabel(newest))")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                }
                Spacer(minLength: 0)
                InfoButton("Vital signs", info: String(localized: "SpO₂, respiratory rate and skin temperature are sleep-window aggregates from your most recent imported day; resting HR and HRV update daily. Once BioLog has 14 nights of history, in-range compares each vital to your own baseline (approximate, not medical advice); until then typical adult ranges apply."))
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                ForEach(readings) { reading in
                    if reading.key == "spo2raw", reading.value == nil {
                        // The strap has no blood-pressure sensor, so this tile shows the last cuff reading.
                        NavigationLink(value: TabRoute.labBook) { bloodPressure }
                    } else if let key = Self.metricKey[reading.key] {
                        NavigationLink(value: TabRoute.metric(key)) { tile(reading, newest: newest) }
                    } else {
                        tile(reading, newest: newest)
                    }
                }
            }
            .buttonStyle(LiquidPressStyle())
            if stagedFromHeartRateAlone {
                Text("This night was found from heart rate alone, with no motion recorded, so its timing and stages are approximate. A blank HRV or resting heart rate means that night did not carry enough usable heart-rate data to measure it. A strap that is not fully paired is the usual reason a night has no motion.")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: "\(repo.refreshSeq)-\(PuffinExperiment.spo2CandidateDisplayEnabled)") {
            func byDay(_ key: String) async -> [String: Double] {
                Dictionary(await repo.exploreSeries(key: key, source: "my-whoop", days: 14).map { ($0.day, $0.value) },
                           uniquingKeysWith: { a, _ in a })
            }
            hrvOverCountByDay = await byDay("hrv_rr_overcount")
            spo2CandidateByDay = PuffinExperiment.spo2CandidateDisplayEnabled ? await byDay("spo2_candidate") : [:]
            if let store = await repo.storeHandle() {
                cuffRows = (try? await store.labMarkers(deviceId: repo.deviceId, category: "bloodPressure")) ?? []
            }
        }
    }

    /// A reading's page in the metric catalogue.
    private static let metricKey = ["resp": "resp_rate", "spo2": "spo2", "rhr": "rhr", "hrv": "hrv", "skin": "skin_temp"]

    private var stagedFromHeartRateAlone: Bool {
        guard let night = repo.days.last(where: { $0.sleepHrOnly != nil }) else { return false }
        return night.sleepHrOnly == true && (night.avgHrv == nil || night.restingHr == nil)
    }

    private func tile(_ reading: BodyVitalReading, newest: String?) -> some View {
        tile(label: reading.label, value: reading.formattedValue, verdict: reading.verdict,
             trail: reading.sparkline ?? [], color: reading.metricColor, note: reading.note(newest: newest))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(reading.accessibilityText)
    }

    private var bloodPressure: some View {
        let mean = LabBookProjection.meanArterialRows(cuffRows).max { $0.takenAt < $1.takenAt }
        func half(_ key: String) -> Int? {
            cuffRows.first { $0.markerKey == key && $0.takenAt == mean?.takenAt && $0.source == mean?.source }?
                .value.map { Int($0.rounded()) }
        }
        var value: String?
        if let sys = half(LabBookProjection.bpSystolicKey), let dia = half(LabBookProjection.bpDiastolicKey) {
            value = "\(sys)/\(dia)"
        }
        let label = String(localized: "Blood pressure")
        let note = mean.map { BodyVitalReading.dayLabel($0.day) } ?? String(localized: "Add a health reading")
        // Shown, never judged.
        return tile(label: label, value: value, verdict: nil, trail: [], color: StrandPalette.metricRose, note: note)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: [label, value, note].compactMap { $0 }.joined(separator: ", ")))
    }

    private func tile(label: String, value: String?, verdict: Verdict?, trail: [Double], color: Color,
                      note: String?) -> some View {
        NoopCard(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(verbatim: label).strandOverline().lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    VerdictDot(verdict)
                }
                Spacer(minLength: 0)
                Text(verbatim: value ?? "—").font(StrandFont.number(24))
                    .foregroundStyle(value == nil ? StrandPalette.textTertiary : StrandPalette.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                if trail.count > 1 {
                    Sparkline(values: trail, gradient: Gradient(colors: [color.opacity(0.5), color]), showsHover: false)
                        .frame(height: 20)
                }
                if let note {
                    Text(verbatim: note).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        .lineLimit(2).minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}

/// Fitness Age, VO₂ max and Vitality in one row, or what is still missing for them.
private struct WeeklyScores: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var router: NavRouter
    @EnvironmentObject private var intelligence: IntelligenceEngine
    @State private var latest: [String: Double]?
    @State private var refreshing = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            if let latest {
                let tiles = tiles(latest)
                SectionHeader("Weekly scores", info: info(latest))
                if !tiles.isEmpty {
                    NoopCard(padding: 16) {
                        HealthTileRows(tiles: tiles, route: { card in
                            switch card {
                            case .fitnessAge: return .metric("fitness_age")
                            case .vo2max: return .metric("vo2max_est")
                            default: return .metric("vitality")
                            }
                        })
                    }
                }
                if latest["fitness_age"] == nil { checklist }
            }
        }
        .task(id: repo.refreshSeq) { await load() }
    }

    private func load() async {
        var found: [String: Double] = [:]
        for key in ["fitness_age", "vo2max_est", "vitality", "body_age"] {
            found[key] = await repo.exploreSeries(key: key, source: "my-whoop").last?.value
        }
        latest = found
    }

    private func tiles(_ latest: [String: Double]) -> [HealthTile] {
        [
            latest["fitness_age"].map { HealthTile.fitnessAge($0, age: profile.age) },
            latest["vo2max_est"].map { HealthTile(card: .vo2max, value: "\(Int($0.rounded()))") },
            latest["vitality"].map { score in
                HealthTile(card: .vitality, value: "\(Int(score.rounded()))", verdict: Verdict.vitality(score),
                           note: latest["body_age"].map { String(localized: "Body Age \(Int($0.rounded()))") })
            },
        ].compactMap { $0 }
    }

    private func info(_ latest: [String: Double]) -> String {
        var lines: [String] = []
        if latest["vitality"] != nil {
            let drivers = VitalityEngine.contributions(IntelligenceEngine.vitalityInputs(
                gateDays: Array(repo.days.suffix(7)), age: Double(profile.age), today: Repository.localDayKey(Date())))
                .sorted { $0.lnHazard < $1.lnHazard }
            if let best = drivers.first, best.lnHazard < 0 { lines.append(String(localized: "Helping most: \(best.label)")) }
            if let worst = drivers.last, worst.lnHazard > 0 { lines.append(String(localized: "Holding you back: \(worst.label)")) }
        }
        lines.append(String(localized: "Fitness Age: ± \(Int(FitnessAgeEngine.displayBandYears)) yr · a fitness comparison, not a biological age"))
        if let age = latest["fitness_age"], !fitnessAgeBoundSymbol(age).isEmpty {
            lines.append(String(localized: "Fitness Age stops here. VO₂max keeps moving."))
        }
        if profile.waistCm <= 0 { lines.append(String(localized: "Add your waist for a more accurate VO₂max")) }
        lines.append(String(localized: "Vitality: A wellness estimate from your habits, not a clinical biological age."))
        return lines.joined(separator: "\n\n")
    }

    private var checklist: some View {
        let week = repo.days.suffix(7)
        let rhrDays = week.compactMap(\.restingHr).count
        let missing = profile.missing
        let hasAge = !missing.contains(.birthday), hasSex = !missing.contains(.sex)
        return ReadinessChecklistCard(
            readiness: FitnessAgeEngine.assessReadiness(
                hasAge: hasAge, hasSex: hasSex, rhrDays: rhrDays, activityDays: week.compactMap(\.strain).count,
                hasHeightWeight: !missing.contains(.height) && !missing.contains(.weight), hasWaist: profile.waistCm > 0),
            lead: fitnessReadyLeadCopy(rhrDays: rhrDays, hasAge: hasAge, hasSex: hasSex),
            onFix: { router.openLabBook() },
            onRefresh: {
                guard !refreshing else { return }
                refreshing = true
                Task {
                    await intelligence.recomputeWeeklyScores()
                    await load()
                    refreshing = false
                }
            },
            refreshing: refreshing, fixLabel: String(localized: "Fix in Lab Book"))
    }
}
#endif
