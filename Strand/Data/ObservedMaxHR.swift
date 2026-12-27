import Foundation
import StrandAnalytics
import WhoopProtocol

/// The heart-rate range the zones are built on, learned from finished months. Kotlin twin: `ui/ObservedMaxHr.kt`.
enum ObservedMaxHR {
    /// Another day must come this close to a peak before the peak counts.
    static let agreeBpm = 5
    /// A peak this far above the age estimate is a wrong reading, however often it comes back.
    static let maxOverAgeBpm = 20
    /// The strap must hold a peak this long, so a jump of a few seconds is not one.
    static let heldS = 20
    /// Max heart rate falls about this much a year (Tanaka 2001).
    static let fadePerYear = 0.7
    /// Fewer nights than this say too little about a month.
    static let minNights = 7

    /// What a peak from `day` is worth by `now`: about 1 bpm less for each full year, so an old best can go down.
    static func fadedPeak(_ bpm: Int, day: Date, now: Date) -> Int {
        let years = Calendar.current.dateComponents([.year], from: day, to: now).year ?? 0
        return bpm - Int((fadePerYear * Double(years)).rounded())
    }

    /// The highest heart rate really reached, from the best of each day, or 0 when no two days agree.
    ///
    /// Wrist sensors misread hard movement, so one day alone never sets it.
    static func confirmed(bestOfEachDay: [Int], ageMax: Int) -> Int {
        let peaks = bestOfEachDay.filter { $0 <= ageMax + maxOverAgeBpm }.sorted(by: >)
        return zip(peaks, peaks.dropFirst()).first { $0 - $1 <= agreeBpm }?.0 ?? 0
    }
}

extension Repository {
    /// Learn the heart-rate range from finished months only, so it can change on the 1st only:
    /// `ProfileStore.hrMaxSeen` from the activities, `ProfileStore.hrRestMonth` from the 30 nights before.
    ///
    /// WHOOP staff describe the same idea: it follows the heart rate reached in an activity, after quality checks
    /// they do not publish. The checks and the monthly step here are BioLog's own.
    func refreshHeartRange(profile: ProfileStore, today: Date = Date()) async {
        let calendar = Calendar.current
        guard let month = calendar.dateInterval(of: .month, for: today)?.start,
              let firstNight = calendar.date(byAdding: .day, value: -30, to: month),
              let lastNight = calendar.date(byAdding: .day, value: -1, to: month) else { return }
        let ageMax = profile.hrMaxTanaka
        var best: [Date: Int] = [:]
        for w in await storedWorkouts(from: 0, to: Int(month.timeIntervalSince1970) - 1) {
            guard let stored = w.maxHr, stored > ageMax - ObservedMaxHR.agreeBpm else { continue }
            let hr = await hrSamples(from: w.startTs, to: w.endTs, limit: 100_000)
            // An imported workout has only its peak, which its own app already cleaned.
            var peak = stored
            if !hr.isEmpty {
                guard let held = StrainScorer.sustainedPeak(hr, samples: ObservedMaxHR.heldS,
                                                            windowS: ObservedMaxHR.heldS + 10) else { continue }
                peak = Int(held)
            }
            let day = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(w.startTs)))
            best[day] = max(best[day] ?? 0, ObservedMaxHR.fadedPeak(peak, day: day, now: month))
        }
        let seen = ObservedMaxHR.confirmed(bestOfEachDay: Array(best.values), ageMax: ageMax)
        // Written only on a change: every write redraws the screens that read the profile.
        if profile.hrMaxSeen != seen { profile.hrMaxSeen = seen }

        let nights = Self.localDayKey(firstNight)...Self.localDayKey(lastNight)
        let resting = days.filter { nights.contains($0.day) }.compactMap(\.restingHr)
        guard resting.count >= ObservedMaxHR.minNights else { return }
        let rest = Int((Double(resting.reduce(0, +)) / Double(resting.count)).rounded())
        if profile.hrRestMonth != rest { profile.hrRestMonth = rest }
    }
}
