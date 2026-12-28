import Foundation
import StrandAnalytics
import WhoopProtocol
import WhoopStore

/// The rules for saving the workouts the strap saw without asking. Kotlin twin: `ui/AutoWorkoutSave.kt`.
///
/// The bar is WHOOP's own as far as four exports show it: its unnamed "Activity" rows start at 12 minutes and
/// strain 4. Resting + 30 bpm alone saved too many light stretches.
enum AutoWorkoutSave {
    /// Until this long after a workout, what looks like its end could still be a short drop.
    static let settleS = AutoWorkoutDetector.maxDipS + 60
    /// WHOOP's unnamed "Activity" rows start at strain 4 on the 0-21 scale.
    static let minStrain = StrainScorer.effortValue(fromWhoopStrain: 4)
    /// Share of heart-rate reserve that counts as working. An ordinary evening at home stays below it.
    static let minReserve = 0.35
    /// Under this many steps a minute nobody was out on foot: kitchen work counts about 40, a walk about 100.
    static let minStepsOnFoot = 60.0
    /// Raise this when the saving rule changes: what the old rule saved in the last days is then judged again.
    static let rule = 4
    static let ruleKey = "workouts.autoSaveRule"

    /// Why a found workout is not saved, or nil to save it. `motion` is nil when the strap sent none.
    static func skipReason(strain: Double?, motion: Double?) -> String? {
        // A raised heart rate in a still body is stress, a fever or a sauna.
        if let motion, motion < AutoWorkoutDetector.motionConfirmMean { return "no movement" }
        guard let strain, strain >= minStrain else { return "too light" }
        return nil
    }

    /// The `suggested` sport, or no name when the strap's `stepsPerMin` says a walk or a run cannot be right.
    static func label(suggested: String?, stepsPerMin: Double?) -> String {
        guard let suggested else { return "detected" }
        if let stepsPerMin, stepsPerMin < minStepsOnFoot, WorkoutCatalog.isOnFoot(suggested) { return "detected" }
        return suggested
    }

    /// Which of the `found` workouts to save now, each with the auto-saved rows it replaces.
    ///
    /// One the wearer logged, imported or deleted is left alone. One saved earlier is replaced only by a longer
    /// one: the strap hands its history over in pieces, so the first look at a workout can be cut short.
    static func toSave(found: [DetectedWorkout], newestHr: Int, stored: [WorkoutRow],
                       dismissed: [(start: Int, end: Int)], sleeps: [(start: Int, end: Int)])
        -> [(workout: DetectedWorkout, replaces: [WorkoutRow])] {
        found.compactMap { w in
            func meets(_ start: Int, _ end: Int) -> Bool { w.startSec < end && start < w.endSec }
            let overlapping = stored.filter { meets($0.startTs, $0.endTs) }
            let auto = overlapping.filter { WorkoutSource.classify($0.source) == .detected }
            let middle = (w.startSec + w.endSec) / 2
            let longer = auto.allSatisfy { w.startSec <= $0.startTs && $0.endTs <= w.endSec }
                && !auto.contains { $0.startTs == w.startSec && $0.endTs == w.endSec }
            guard newestHr - w.endSec >= settleS, auto.count == overlapping.count, longer,
                  !dismissed.contains(where: { meets($0.start, $0.end) }),
                  !sleeps.contains(where: { $0.start <= middle && middle <= $0.end }) else { return nil }
            return (w, auto)
        }
    }
}

extension Repository {
    /// Save the workouts the strap saw, without asking, the way WHOOP does. Runs after each scored strap sync.
    /// Returns whether anything changed.
    @discardableResult
    func autoSaveWorkouts(profile: ProfileStore, log: (String) -> Void) async -> Bool {
        guard PuffinExperiment.autoDetectWorkoutsEnabled, let store = await storeHandle() else { return false }
        let now = Int(Date().timeIntervalSince1970)
        let today = Calendar.current.startOfDay(for: Date())
        // shortcut: workouts older than this when the strap finally syncs are not saved, widen if that happens.
        let from = Int((Calendar.current.date(byAdding: .day, value: -2, to: today) ?? today).timeIntervalSince1970)
        let hr = await hrSamples(from: from, to: now, limit: 300_000)
        guard let newestHr = hr.last?.ts else { return false }
        let restingHr = days.last(where: { $0.restingHr != nil })?.restingHr
        let reserve = Double(profile.hrMax - (restingHr ?? AutoWorkoutDetector.defaultRestingHR))
        let margin = max(AutoWorkoutDetector.elevatedMarginBPM,
                         Int((AutoWorkoutSave.minReserve * reserve).rounded()))
        let samples = hr.map { (ts: $0.ts, bpm: $0.bpm) }
        let tracing = TestCentre.active(.workouts)
        // Off the main thread: this is up to three days of one-second heart rate.
        let (found, trace) = await Task.detached(priority: .utility) { () -> ([DetectedWorkout], [String]) in
            guard tracing else {
                return (AutoWorkoutDetector.detect(hr: samples, restingBpm: restingHr, elevatedMargin: margin), [])
            }
            let traced = AutoWorkoutDetector.detectTrace(hr: samples, restingBpm: restingHr, elevatedMargin: margin)
            return (traced.results, traced.trace)
        }.value
        trace.forEach { workoutsLog?($0) }

        let dayBefore = from - 86_400
        var stored = await storedWorkouts(from: dayBefore - WorkoutLabelSuggester.lookbackDays * 86_400, to: now)
        var changed = false
        if UserDefaults.standard.integer(forKey: AutoWorkoutSave.ruleKey) < AutoWorkoutSave.rule {
            // Renamed or logged ones have another source, so these are only rows nobody touched.
            let old = stored.filter { $0.startTs >= from && WorkoutSource.classify($0.source) == .detected }
            for row in old { await forgetDetected(row, store: store) }
            stored.removeAll { old.contains($0) }
            changed = !old.isEmpty
            log("Auto workout: new rule, judging \(old.count) saved activities again")
        }
        let dismissed = WorkoutSource.parseDismissedSpans(
            UserDefaults.standard.stringArray(forKey: WorkoutSource.dismissedDefaultsKey) ?? [])
        let sleeps = await sleepSessions(from: dayBefore, to: now) + computedSleepSessions(from: dayBefore, to: now)
        let toSave = AutoWorkoutSave.toSave(
            found: found, newestHr: newestHr, stored: stored.filter { $0.endTs >= dayBefore },
            dismissed: dismissed, sleeps: sleeps.map { (start: $0.effectiveStartTs, end: $0.endTs) })

        let user = UserProfile(weightKg: profile.weightKg, heightCm: profile.heightCm, age: Double(profile.age),
                               sex: profile.sex, stepTicksPerStep: profile.stepTicksPerStep)
        // Only names the wearer or WHOOP gave count as habits.
        let history = stored.filter { [WorkoutSource.manual, .whoop].contains(WorkoutSource.classify($0.source)) }
        let id = computedReadIds[0]
        for (w, replaces) in toSave {
            let motion = AutoWorkoutDetector.motionPoints(
                await gravitySamplesUnion(from: w.startSec, to: w.endSec)).map(\.intensity)
            let meanMotion = motion.isEmpty ? nil : motion.reduce(0, +) / Double(motion.count)
            let scored = ManualWorkoutRescore.scored(
                windowSamples: hr.filter { $0.ts >= w.startSec && $0.ts <= w.endSec }, profile: user,
                hrMax: Double(profile.hrMax), restingHR: restingHr.map(Double.init),
                effortMethod: PuffinExperiment.effortMethod)
            let skip = AutoWorkoutSave.skipReason(strain: scored?.strain, motion: meanMotion)
            log("Auto workout: \(w.durationMin) min, avg \(w.avgBpm) bpm, "
                + "motion \(meanMotion.map { String(format: "%.3f", $0) } ?? "unknown"), "
                + "strain \((scored?.strain).map { String(format: "%.0f/100", $0) } ?? "unknown"), "
                + (skip.map { "skipped (\($0))" } ?? "saved"))
            guard skip == nil else { continue }
            var stepsPerMin: Double?
            for strap in importedReadIds where stepsPerMin == nil {
                let steps = (try? await store.stepSamples(deviceId: strap, from: w.startSec, to: w.endSec,
                                                          limit: 20_000)) ?? []
                guard steps.count > 1 else { continue }
                stepsPerMin = Double(StepsCounter.stepsInWindow(steps) ?? 0)
                    / profile.stepTicksPerStep / Double(max(1, w.durationMin))
            }
            let suggested = WorkoutLabelSuggester.suggest(startSec: w.startSec, avgBpm: w.avgBpm,
                                                          durationMin: w.durationMin, history: history)
            let sport = AutoWorkoutSave.label(suggested: suggested, stepsPerMin: stepsPerMin)
            let row = WorkoutRow(
                startTs: w.startSec, endTs: w.endSec, sport: sport, source: id,
                durationS: Double(w.endSec - w.startSec), energyKcal: scored?.kcal, avgHr: w.avgBpm,
                maxHr: w.peakBpm,
                strain: StrainScorer.renamedStrain(scored?.strain, from: "", to: sport, seconds: w.endSec - w.startSec),
                distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
            // Written first, so a failed write keeps the shorter version.
            guard (try? await store.upsertWorkouts([row], deviceId: id)) != nil else { continue }
            changed = true
            for old in replaces where (old.source, old.startTs, old.sport) != (row.source, row.startTs, row.sport) {
                await forgetDetected(old, store: store)
            }
        }
        UserDefaults.standard.set(AutoWorkoutSave.rule, forKey: AutoWorkoutSave.ruleKey)
        return changed
    }

    /// Drop an auto-saved workout without the marker `dismissDetected` leaves, so it can be found again.
    private func forgetDetected(_ row: WorkoutRow, store: WhoopStore) async {
        _ = try? await store.deleteWorkouts(deviceId: row.source, sport: row.sport, from: row.startTs, to: row.startTs)
    }
}
