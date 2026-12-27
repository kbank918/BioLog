//  DayActivity.swift
//  What Today says about one day besides the scores: its sleeps and workouts, and how far last night's sleep has
//  come from the strap. Pure logic; the views are in TodayPage.swift.

import Foundation
import StrandAnalytics
import StrandDesign
import WhoopStore

/// One stretch of sleep on a day. `asleepMin` is nil when only the time in bed is known.
struct DaySleep: Equatable {
    let startTs: Int
    let endTs: Int
    let asleepMin: Double?
    let isNap: Bool
}

enum DayActivity: Identifiable {
    case sleep(DaySleep)
    case workout(WorkoutRow)

    var startTs: Int {
        switch self {
        case .sleep(let s): return s.startTs
        case .workout(let w): return w.startTs
        }
    }

    var id: String {
        switch self {
        case .sleep(let s): return "sleep-\(s.startTs)"
        case .workout(let w): return "workout-\(w.startTs)-\(w.sport)"
        }
    }
}

/// Everything recorded on one day, newest first. A sleep belongs to the day it ends on, a workout to the day it
/// starts on. The blocks of one night are one entry; every other block is a nap. `nightAsleepMin` is the day's own
/// sleep total, so the row says the same as the Sleep page.
@MainActor
func dayActivities(workouts: [WorkoutRow], sleeps: [CachedSleepSession], dayStart: Int, nextDayStart: Int,
                   habitualMidsleepSec: Int? = nil, nightAsleepMin: Double? = nil) -> [DayActivity] {
    let day = dayStart..<max(dayStart, nextDayStart)
    let blocks = sleeps.filter { day.contains($0.endTs) }
    let night = SleepView.mainNightGroup(blocks, habitualMidsleepSec: habitualMidsleepSec)
    func entry(_ parts: [CachedSleepSession], isNap: Bool) -> DayActivity {
        let decoded = parts.reduce(0) {
            $0 + SleepView.decodedAsleepMinutes($1.stagesJSON, effectiveStartTs: $1.effectiveStartTs)
        }
        return .sleep(DaySleep(startTs: parts[0].effectiveStartTs, endTs: parts[parts.count - 1].endTs,
                               asleepMin: (isNap ? nil : nightAsleepMin) ?? (decoded > 0 ? decoded : nil),
                               isNap: isNap))
    }
    var slept: [DayActivity] = night.isEmpty ? [] : [entry(night, isNap: false)]
    slept += blocks.filter { !night.contains($0) }.map { entry([$0], isNap: true) }
    let worked = WorkoutSource.dedupCrossSource(workouts.filter { day.contains($0.startTs) }).map(DayActivity.workout)
    return (slept + worked).sorted { $0.startTs > $1.startTs }
}

/// "7h 32m", or "48m" under an hour.
func hoursMinutesText(_ minutes: Double) -> String {
    let m = max(0, Int(minutes.rounded()))
    return m < 60 ? "\(m)m" : "\(m / 60)h \(m % 60)m"
}

// MARK: - Strain against the day's target

/// Inside the target is good, above it is worth watching, below it is simply not there yet.
/// `strain` is on the 0–21 scale.
@MainActor
func strainVerdict(_ strain: Double?, recovery: Double?) -> Verdict? {
    guard let strain, let band = CoupledView.optimalStrainRange(recovery: recovery) else { return nil }
    if strain > Double(band.upperBound) { return .watch }
    return strain >= Double(band.lowerBound) ? .good : nil
}

// MARK: - Ending a sleep

/// The sleep taps Today has to remember, in unix seconds. 0 = never.
struct SleepTaps: Equatable {
    var bedAt = 0
    var askedAt = 0
    var handledDay = ""

    static let bedKey = "sleepProcess.bedAt"
    static let askedKey = "sleepProcess.askedAt"
    static let handledKey = "sleepProcess.handledDay"

    /// Remember a tap. A wake tap asks for the night's result; a bedtime tap starts a new night.
    static func record(_ type: SleepMarkType, at now: Date = Date(), defaults: UserDefaults = .standard) {
        let ts = Int(now.timeIntervalSince1970)
        defaults.set(type == .bedtime ? 0 : ts, forKey: askedKey)
        if type == .bedtime { defaults.set(ts, forKey: bedKey) }
    }
}

enum SleepProcessStep { case asleep, ready, reading, scoring, strapNeeded, notFound, done }

/// Where the current sleep is between "going to bed" and its result, or nil when Today has nothing to ask.
func sleepProcessStep(taps: SleepTaps, now: Int, hour: Int, today: String, sleepEnd: Int?,
                      linked: Bool, reading: Bool, scoring: Bool, lastReadAt: Int?) -> SleepProcessStep? {
    if now - taps.askedAt < 6 * 3600 {
        if reading { return .reading }
        if scoring { return .scoring }
        if (lastReadAt ?? 0) >= taps.askedAt { return (sleepEnd ?? 0) > taps.bedAt ? .done : .notFound }
        // The strap needs a moment to answer.
        return linked && now - taps.askedAt < 30 ? .reading : .strapNeeded
    }
    // A forgotten bedtime tap runs out after 16 hours.
    if taps.bedAt > taps.askedAt && now - taps.bedAt < 16 * 3600 { return .asleep }
    if (lastReadAt == nil && !linked) || taps.handledDay == today || !(4...13).contains(hour) { return nil }
    return sleepEnd.map { now - $0 < 90 * 60 } ?? true ? .ready : nil
}

// MARK: - Today's layout

/// The cards of Today, in the order they start with.
enum TodayCard: String, CaseIterable, Identifiable {
    case scores, health, heartRate, activities, energy, cycle

    static let storageKey = "today.cards"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .scores: return String(localized: "Recovery / Strain / Sleep")
        case .health: return String(localized: "Health monitor")
        case .heartRate: return String(localized: "Heart Rate")
        case .activities: return String(localized: "Activities")
        case .energy: return String(localized: "Energy")
        case .cycle: return String(localized: "Menstrual Cycle")
        }
    }

    var icon: String {
        switch self {
        case .scores: return "circle.circle"
        case .health: return "heart.text.square"
        case .heartRate: return "heart"
        case .activities: return "figure.run"
        case .energy: return "bolt"
        case .cycle: return "calendar"
        }
    }

    /// The saved cards in the saved order, or every card when nothing valid is saved.
    static func decode(_ raw: String) -> [TodayCard] {
        let saved = raw.split(separator: ",").compactMap { TodayCard(rawValue: String($0)) }
        return saved.isEmpty ? allCases : saved.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    static func encode(_ cards: [TodayCard]) -> String { cards.map(\.rawValue).joined(separator: ",") }
}
