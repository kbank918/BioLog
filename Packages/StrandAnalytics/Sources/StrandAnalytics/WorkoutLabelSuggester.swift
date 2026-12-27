import Foundation
import WhoopStore

/// Suggests a sport name for an auto-detected workout from the wearer's OWN past workouts (the WHOOP approach:
/// history, time of day, weekday and effort). The strap's ~1 Hz motion cannot tell court sports apart; habits can.
///
/// Nearest past workouts by a distance over start time-of-day (circular, 1.5 h scale), avg HR (12 bpm), duration
/// (log ratio, 0.5) and a weekday mismatch penalty; weighted vote among the `k` nearest within `maxDistance`.
/// Suggests only when the winner holds >= `minShare` of the vote from >= 2 rows, else nil.
///
/// Constants were checked on four WHOOP CSV exports (1,111 labelled workouts, history-only replay): 58% of
/// workouts got a suggestion and 78% of those were right. Kotlin twin: `WorkoutLabelSuggester`.
public enum WorkoutLabelSuggester {
    static let k = 7
    static let maxDistance = 3.0
    static let minShare = 0.6
    public static let lookbackDays = 180

    /// Labels that carry no sport and must never be suggested or vote.
    static let genericNames: Set<String> = ["workout", "activity", "other"]

    public static func suggest(startSec: Int, avgBpm: Int, durationMin: Int, history: [WorkoutRow],
                               timeZone: TimeZone = .current) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let candidate = Point(startSec, Double(avgBpm), Double(max(1, durationMin)), calendar)
        let near = history.compactMap { row -> (distance: Double, sport: String)? in
            let sport = row.sport.trimmingCharacters(in: .whitespacesAndNewlines)
            let minutes = (row.durationS ?? Double(row.endTs - row.startTs)) / 60
            guard row.startTs < startSec, startSec - row.startTs <= lookbackDays * 86_400,
                  !genericNames.contains(sport.lowercased()), let hr = row.avgHr, minutes > 0 else { return nil }
            let d = distance(candidate, Point(row.startTs, Double(hr), minutes, calendar))
            return d <= maxDistance ? (d, sport) : nil
        }
        .sorted { $0.distance < $1.distance }
        .prefix(k)
        guard near.count >= 2 else { return nil }
        var votes: [String: Double] = [:]
        for n in near { votes[n.sport, default: 0] += 1 / (1 + n.distance) }
        guard let best = votes.max(by: { $0.value < $1.value }),
              best.value / votes.values.reduce(0, +) >= minShare else { return nil }
        return best.key
    }

    private struct Point {
        let hour: Double, weekday: Int, hr: Double, minutes: Double
        init(_ ts: Int, _ hr: Double, _ minutes: Double, _ calendar: Calendar) {
            let c = calendar.dateComponents([.hour, .minute, .weekday],
                                            from: Date(timeIntervalSince1970: TimeInterval(ts)))
            hour = Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
            weekday = c.weekday ?? 0
            self.hr = hr
            self.minutes = minutes
        }
    }

    private static func distance(_ a: Point, _ b: Point) -> Double {
        let apart = abs(a.hour - b.hour)
        let dh = min(apart, 24 - apart) / 1.5
        let dhr = (a.hr - b.hr) / 12
        let ddur = log(a.minutes / b.minutes) / 0.5
        return dh * dh + dhr * dhr + ddur * ddur + (a.weekday != b.weekday ? 0.5 : 0)
    }
}
