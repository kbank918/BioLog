import Foundation
import WhoopStore

/// Keeps the days that were saved before a time-zone change. A pass puts all its days on the phone's current
/// zone, so after a flight west a night that ended in the morning ends on the day before, and saved days would
/// be replaced by days with two nights or none. A change of up to an hour is the clocks changing, not a trip.
/// Kotlin twin: `SavedZone`.
///
/// shortcut: a phone that shows a wrong zone for one pass counts as a trip and back, tell the two apart by how long
/// the zone lasts if that is ever reported.
public struct SavedZone: Equatable, Sendable {
    public let offsetSec: Int
    /// Day of the newest heart rate at the last pass: later data may still belong to it, not to the days before.
    public let lastDay: String
    /// Saved nights before this day stay as they are; on the day itself only a longer one does.
    public let keepBefore: String
    /// Days whose night the user has edited since the change. They are scored again, in the current zone.
    public let editedDays: Set<String>

    public init(offsetSec: Int, lastDay: String, keepBefore: String = "", editedDays: Set<String> = []) {
        self.offsetSec = offsetSec; self.lastDay = lastDay
        self.keepBefore = keepBefore; self.editedDays = editedDays
    }

    /// nil for a first run or an unreadable text: nothing is known about an earlier zone, so nothing is kept.
    public init?(text: String?) {
        guard let parts = text?.split(separator: "|", omittingEmptySubsequences: false), parts.count == 4,
              let offset = Int(parts[0]) else { return nil }
        self.init(offsetSec: offset, lastDay: String(parts[1]), keepBefore: String(parts[2]),
                  editedDays: Set(parts[3].split(separator: ",").map(String.init)))
    }

    public var text: String {
        [String(offsetSec), lastDay, keepBefore, editedDays.sorted().joined(separator: ",")].joined(separator: "|")
    }

    public func next(offsetSec: Int, today: String, newestDay: String?, editedDays: Set<String>) -> SavedZone {
        let moved = abs(offsetSec - self.offsetSec) > 3_600
        let before = moved ? min(max(keepBefore, lastDay), today) : keepBefore
        let edited = moved ? editedDays : self.editedDays.union(editedDays)
        return SavedZone(offsetSec: offsetSec, lastDay: newestDay ?? lastDay, keepBefore: before,
                         editedDays: edited.filter { $0 <= before })
    }

    public func keeps(_ day: String) -> Bool { day < keepBefore && !editedDays.contains(day) }

    /// The naps among minutes of sleep outside the main night, by day. After a flight west two nights can end on
    /// one saved day, and the second is no nap.
    public func napsOnly(_ minutes: [String: Double]) -> [String: Double] {
        minutes.filter { $0.key >= keepBefore || $0.value * 60 < Double(PhysiologicalSteps.minMainSleepSeconds) }
    }

    /// Puts the `saved` night back on the days to keep, and on the change day when it is the longer one. What was
    /// counted over a saved cycle (`savedCycleDays`) is written, so an activity added later or another maximum
    /// heart rate still reaches those days; the other kept days are taken out of `dailies` and stay as they are. A
    /// day without a saved row is written as usual. Returns the days whose night was put back.
    public func keepSaved(_ dailies: inout [DailyMetric], saved: [String: DailyMetric],
                          savedCycleDays: Set<String>) -> Set<String> {
        dailies.removeAll { keeps($0.day) && saved[$0.day] != nil && !savedCycleDays.contains($0.day) }
        var putBack = Set<String>()
        for index in dailies.indices {
            let fresh = dailies[index]
            guard let old = saved[fresh.day] else { continue }
            let longerNight = fresh.day == keepBefore && !editedDays.contains(fresh.day)
                && (old.totalSleepMin ?? 0) > (fresh.totalSleepMin ?? 0)
            guard keeps(fresh.day) || longerNight else { continue }
            putBack.insert(fresh.day)
            dailies[index] = DailyMetric(
                day: old.day, totalSleepMin: old.totalSleepMin, efficiency: old.efficiency, deepMin: old.deepMin,
                remMin: old.remMin, lightMin: old.lightMin, disturbances: old.disturbances, restingHr: old.restingHr,
                avgHrv: old.avgHrv, recovery: old.recovery, strain: fresh.strain ?? old.strain,
                exerciseCount: fresh.exerciseCount ?? old.exerciseCount, spo2Pct: old.spo2Pct,
                skinTempDevC: old.skinTempDevC, respRateBpm: old.respRateBpm, steps: fresh.steps ?? old.steps,
                activeKcalEst: fresh.activeKcalEst ?? old.activeKcalEst, spo2Red: old.spo2Red, spo2Ir: old.spo2Ir,
                avgSdnn: old.avgSdnn, skinTempC: old.skinTempC, sleepHrOnly: old.sleepHrOnly)
        }
        return putBack
    }
}
