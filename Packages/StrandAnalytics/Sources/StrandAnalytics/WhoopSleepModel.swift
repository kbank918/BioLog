import Foundation
import WhoopStore

/// WHOOP-style sleep need, sleep debt and consistency. Kotlin twin: `WhoopSleepModel`, which holds the evidence.
///
/// One recurrence over the nights, oldest first (day = the morning the night ends):
///   need(D)   = base + debt(D) + strainMin × yesterday's strain (WHOOP 0–21) − naps taken yesterday
///   debt(D+1) = carry × max(0, need(D) − asleep(D))
/// "Need" is WHOOP's meaning: tonight's target INCLUDING the carried debt. Imported WHOOP figures still win
/// per day wherever an export carried them.
public enum WhoopSleepModel {
    public static let baseNeedMin: Double = 438.0
    /// Minutes of extra need per point of yesterday's strain on WHOOP's 0–21 scale.
    public static let needMinPerStrain: Double = 4.25
    public static let debtCarry: Double = 0.53
    /// Floor so a long nap can never ask for an absurdly short night.
    public static let minNeedMin: Double = 300.0
    /// Stored strain is the 0–100 Effort; WHOOP's need term was fitted on its 0–21 strain.
    private static let effortToWhoop = 21.0 / 100.0
    /// Weights of the last four nights, newest first.
    private static let consistencyWeights = [0.373, 0.282, 0.195, 0.150]
    private static let daySec = 86_400

    public struct Night: Hashable, Sendable {
        public let needMin: Double
        public let debtMin: Double
    }

    /// `day` moved by `n` calendar days, nil when it is not a yyyy-MM-dd key.
    static func shift(_ day: String, by n: Int) -> String? {
        let start = AnalyticsEngine.dayStartUtcSeconds(day)
        return start == 0 ? nil : AnalyticsEngine.dayString(start + n * daySec)
    }

    /// One wake day's blocks split into its main night and the rest.
    private static func split(_ blocks: [CachedSleepSession], offsetSec: Int, habitualMidsleepSec: Int?)
        -> (main: [CachedSleepSession], naps: [CachedSleepSession]) {
        let idx = SleepStageTotals.mainNightGroupIndices(
            blocks.map { SleepStageTotals.NightBlock(start: $0.effectiveStartTs, end: $0.endTs) },
            offsetSec: offsetSec, habitualMidsleepSec: habitualMidsleepSec) ?? []
        return (idx.map { blocks[$0] }, blocks.indices.filter { !idx.contains($0) }.map { blocks[$0] })
    }

    private static func byWakeDay(_ sleeps: [CachedSleepSession], offsetSec: Int) -> [String: [CachedSleepSession]] {
        Dictionary(grouping: sleeps) { AnalyticsEngine.dayString($0.endTs, offsetSec: offsetSec) }
    }

    /// WHOOP-style sleep consistency (0-1) per wake day: how much of the clock each night shares, asleep or
    /// awake, with the four nights before it. Naps are left out. A night with fewer than two of those four has
    /// none.
    public static func consistencyByDay(_ sleeps: [CachedSleepSession], offsetSec: Int,
                                        habitualMidsleepSec: Int?) -> [String: Double] {
        let nights: [String: (start: Int, end: Int)] = byWakeDay(sleeps, offsetSec: offsetSec).compactMapValues { blocks in
            let main = split(blocks, offsetSec: offsetSec, habitualMidsleepSec: habitualMidsleepSec).main
            guard let start = main.map(\.effectiveStartTs).min(), let end = main.map(\.endTs).max() else { return nil }
            return (start, end)
        }
        var out: [String: Double] = [:]
        for (day, night) in nights {
            var sum = 0.0, weight = 0.0
            var seen = 0
            for back in 1...consistencyWeights.count {
                guard let key = shift(day, by: -back), let prev = nights[key] else { continue }
                let moved = back * daySec
                let shared = max(0, min(night.end, prev.end + moved) - max(night.start, prev.start + moved))
                let apart = (night.end - night.start) + (prev.end - prev.start) - 2 * shared
                let w = consistencyWeights[back - 1]
                sum += w * (1.0 - Double(apart) / Double(daySec))
                weight += w
                seen += 1
            }
            if seen >= 2 { out[day] = max(0.0, min(1.0, -1.113 + 2.011 * sum / weight)) }
        }
        return out
    }

    private static let lock = NSLock()
    private static var stored: [String: Double] = [:]
    private static var naps: [String: Double] = [:]
    /// `consistencyByDay` of the stored nights, for the surfaces that hold only the daily rows (widget, recap,
    /// weekly digest). The repository refreshes it before it hands those out.
    public static var storedConsistency: [String: Double] {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); defer { lock.unlock() }; stored = newValue }
    }
    /// `napMinutesByDay` of the stored nights, for the same surfaces and refreshed at the same place.
    public static var storedNapMinutes: [String: Double] {
        get { lock.lock(); defer { lock.unlock() }; return naps }
        set { lock.lock(); defer { lock.unlock() }; naps = newValue }
    }

    /// Need and debt per day key. `napMinByDay` is keyed by the nap's local day, so naps on day D lower the
    /// need of the night ending D+1. A missing strain uses the series' mean (without the newest day, whose
    /// strain is still climbing), and a night with no sleep total carries its debt forward unchanged.
    public static func run(_ days: [DailyMetric], napMinByDay: [String: Double] = storedNapMinutes) -> [String: Night] {
        run(days.map { Row($0) }, napMinByDay: napMinByDay)
    }

    /// The three fields of a day the model reads.
    private struct Row {
        let day: String
        let strain: Double?
        let sleptMin: Double?
        init(day: String) { self.day = day; strain = nil; sleptMin = nil }
        init(_ d: DailyMetric) { day = d.day; strain = d.strain; sleptMin = d.totalSleepMin }
    }

    private static func run(_ days: [Row], napMinByDay: [String: Double]) -> [String: Night] {
        var seen = Set<String>()
        let sorted = days.filter { !$0.day.isEmpty && seen.insert($0.day).inserted }.sorted { $0.day < $1.day }
        var strainByDay: [String: Double] = [:]
        for d in sorted { if let s = d.strain { strainByDay[d.day] = s * effortToWhoop } }
        let known = sorted.dropLast().compactMap { strainByDay[$0.day] }
        let meanStrain = known.isEmpty ? 0.0 : known.reduce(0, +) / Double(known.count)
        var out: [String: Night] = [:]
        var debt = 0.0
        for d in sorted {
            let prev = shift(d.day, by: -1)
            let strain = prev.flatMap { strainByDay[$0] } ?? meanStrain
            let nap = max(0.0, prev.flatMap { napMinByDay[$0] } ?? 0.0)
            let need = max(minNeedMin, baseNeedMin + debt + needMinPerStrain * strain - nap)
            out[d.day] = Night(needMin: need, debtMin: debt)
            if let slept = d.sleptMin, slept > 0 { debt = debtCarry * max(0.0, need - slept) }
        }
        return out
    }

    /// The night still to come: the one after the newest day, so it carries the debt that day's sleep left and
    /// that day's own strain and naps. A newest day with no sleep yet (a row opened after midnight) IS it.
    public static func tonight(_ days: [DailyMetric], napMinByDay: [String: Double] = storedNapMinutes) -> Night {
        guard let upcoming = upcomingDay(days) else { return Night(needMin: baseNeedMin, debtMin: 0) }
        return run(days.map { Row($0) } + [Row(day: upcoming)], napMinByDay: napMinByDay)[upcoming]
            ?? Night(needMin: baseNeedMin, debtMin: 0)
    }

    private static func upcomingDay(_ days: [DailyMetric]) -> String? {
        guard let newest = days.filter({ !$0.day.isEmpty }).max(by: { $0.day < $1.day }) else { return nil }
        if (newest.totalSleepMin ?? 0) <= 0 { return newest.day }
        return shift(newest.day, by: 1) ?? newest.day
    }

    /// The Rest score of `day` against its own night's need. `days` is the history the need is built from.
    public static func rest(_ day: DailyMetric, days: [DailyMetric], napMinByDay: [String: Double] = storedNapMinutes,
                            consistency: Double? = nil) -> Double? {
        restByDay([day], days: days, napMinByDay: napMinByDay,
                  consistency: consistency.map { [day.day: $0] } ?? [:])[day.day]
    }

    /// `rest` for many days at once, so a list of nights runs the recurrence one time.
    public static func restByDay(_ wanted: [DailyMetric], days: [DailyMetric],
                                 napMinByDay: [String: Double] = storedNapMinutes,
                                 consistency: [String: Double] = [:]) -> [String: Double] {
        let nights = run(days, napMinByDay: napMinByDay)
        let known = storedConsistency
        var out: [String: Double] = [:]
        for d in wanted {
            out[d.day] = AnalyticsEngine.Rest.composite(
                daily: d, needHours: nights[d.day].map { $0.needMin / 60.0 } ?? AnalyticsEngine.Rest.defaultNeedHours,
                consistency: consistency[d.day] ?? known[d.day])
        }
        return out
    }

    /// Minutes asleep outside each day's main night, keyed by the local day the nap ends, so the saved scores
    /// and the Sleep tab subtract the same naps.
    public static func napMinutesByDay(_ sleeps: [CachedSleepSession], offsetSec: Int,
                                       habitualMidsleepSec: Int?) -> [String: Double] {
        byWakeDay(sleeps, offsetSec: offsetSec).mapValues { blocks in
            split(blocks, offsetSec: offsetSec, habitualMidsleepSec: habitualMidsleepSec).naps.reduce(0.0) { acc, s in
                let json = SleepStageTotals.clampStagesToOnset(s.stagesJSON, onsetSec: s.effectiveStartTs)
                return acc + (SleepStageTotals.minutes(fromStagesJSON: json)?.asleep ?? 0)
            }
        }
    }

    /// Per-day need in HOURS for the Rest score, with `fallback` for a day the history does not reach.
    public struct NeedHours: Sendable {
        /// What the day cache keys on, so any change to the needs invalidates cached days. The upcoming night is
        /// left out of it: that one follows today's strain and would drop the cache every pass. So is
        /// `consistency`, which only enters the Rest score, and that is worked out again on every pass.
        public let signature: String
        public let consistency: [String: Double]
        private let nights: [String: Night]
        private let upcoming: (day: String, night: Night)?
        private let fallback: Double

        public init(days: [DailyMetric], napMinByDay: [String: Double], fallback: Double,
                    consistency: [String: Double] = [:]) {
            let nights = WhoopSleepModel.run(days, napMinByDay: napMinByDay)
            self.nights = nights
            upcoming = WhoopSleepModel.upcomingDay(days).map {
                (day: $0, night: WhoopSleepModel.tonight(days, napMinByDay: napMinByDay))
            }
            self.fallback = fallback
            self.consistency = consistency
            // Sorted text, not hashValue: Swift seeds its hashes per launch.
            signature = "\(fallback)/" + nights.keys.sorted()
                .map { "\($0):\(nights[$0]!.needMin.bitPattern)" }.joined(separator: ",")
        }

        public func at(_ day: String) -> Double {
            if let n = nights[day] { return n.needMin / 60.0 }
            if let u = upcoming, u.day == day { return u.night.needMin / 60.0 }
            return fallback
        }
    }
}
