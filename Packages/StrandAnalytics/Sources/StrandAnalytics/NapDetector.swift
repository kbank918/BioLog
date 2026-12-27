import Foundation
import WhoopProtocol

/// Daytime naps the sleep detector leaves out (it needs 90 minutes in the daytime): a stretch where the wrist
/// stays still AND the heart rate stays close to resting. Found again on every scoring pass, like a night, so
/// a nap grows with its data and one the user deletes stays deleted (its tombstone).
/// Kotlin twin: `NapDetector`.
///
/// shortcut: thresholds checked on a few days of one wearer only; lying very still
/// awake for 20 minutes with a resting-level heart rate still reads as a nap. Re-check after a few weeks of naps.
public enum NapDetector {
    public static let minNapMin = 20
    /// The five-minute mean heart rate may sit this far (bpm) above resting.
    public static let hrAboveResting = 8.0
    /// The five-minute mean wrist movement (g) that still reads as lying still.
    public static let stillG = 0.08
    /// A stir or a data hole up to this long (minutes) stays inside the nap.
    public static let joinGapMin = 10

    private static let dayMin = 1_440

    /// The naps of the day that starts at `dayStart` (unix seconds, local midnight).
    ///
    /// Only a nap that BEGAN in the detector's daytime band, has ENDED (awake for longer than `joinGapMin`,
    /// so neither half a nap nor the start of the night is reported), and sits at least
    /// `SleepStageTotals.gapBridgeMaxMin` from every `recorded` sleep, which it would otherwise be joined to.
    /// `gravity` must be in time order.
    public static func find(dayStart: Int, hr: [HRSample], gravity: [GravitySample], restingHr: Double,
                            recorded: [(start: Int, end: Int)]) -> [(start: Int, end: Int)] {
        var bpm = MinuteMeans(dayStart: dayStart)
        for s in hr { bpm.add(s.ts, Double(s.bpm)) }
        var moved = MinuteMeans(dayStart: dayStart)
        for (a, b) in zip(gravity, gravity.dropFirst()) {
            if b.ts - a.ts > 5 { continue }   // across a hole the change says nothing about movement
            let dx = b.x - a.x, dy = b.y - a.y, dz = b.z - a.z
            moved.add(b.ts, (dx * dx + dy * dy + dz * dz).squareRoot())
        }
        let asleep: [Bool] = (0..<dayMin).map { m in
            guard let h = bpm.around(m), let g = moved.around(m) else { return false }
            return h <= restingHr + hrAboveResting && g <= stillG
        }
        let newest = bpm.lastMinute
        let margin = SleepStageTotals.gapBridgeMaxMin * 60
        var naps: [(start: Int, end: Int)] = []
        var m = 0
        while m < dayMin {
            if !asleep[m] { m += 1; continue }
            var last = m
            var i = m + 1
            while i < dayMin && i - last <= joinGapMin {
                if asleep[i] { last = i }
                i += 1
            }
            let start = dayStart + m * 60
            let end = dayStart + (last + 1) * 60
            let daytime = m / 60 >= SleepStager.daytimeBandStartHour && m / 60 < SleepStager.daytimeBandEndHour
            let apart = !recorded.contains { start < $0.end + margin && $0.start - margin < end }
            if last - m + 1 >= minNapMin && daytime && newest - last > joinGapMin && apart {
                naps.append((start: start, end: end))
            }
            m = last + 1
        }
        return naps
    }

    /// Per-minute means over one day, read as a centred five-minute mean.
    private struct MinuteMeans {
        let dayStart: Int
        var sum = [Double](repeating: 0, count: dayMin)
        var n = [Int](repeating: 0, count: dayMin)

        init(dayStart: Int) { self.dayStart = dayStart }

        mutating func add(_ ts: Int, _ v: Double) {
            let s = ts - dayStart
            guard s >= 0, s < dayMin * 60 else { return }
            sum[s / 60] += v
            n[s / 60] += 1
        }

        func around(_ m: Int) -> Double? {
            var total = 0.0
            var minutes = 0
            for i in max(0, m - 2)...min(dayMin - 1, m + 2) where n[i] > 0 {
                total += sum[i] / Double(n[i])
                minutes += 1
            }
            return minutes == 0 ? nil : total / Double(minutes)
        }

        var lastMinute: Int { n.lastIndex { $0 > 0 } ?? -1 }
    }
}
