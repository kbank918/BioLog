import Foundation

/// Per-kilometre splits and elevation of a recorded GPS workout. Twin of the Android `RouteSplits`.
///
/// Split boundaries are interpolated between the two fixes around each kilometre. GPS altitude jumps by
/// ±10 m between fixes, so it is smoothed first, and a climb or drop only counts once it is more than
/// `hysteresisM` away from the last turning point.
/// shortcut: GPS altitude only; use the barometer (`CMAltimeter`) if steadier climbs are needed.
enum RouteSplits {
    static let splitMeters = 1000.0
    static let smoothWindow = 5
    static let hysteresisM = 3.0

    /// The last split may be shorter than a kilometre. `elevDeltaM` is nil without altitude.
    struct Split: Equatable {
        let index: Int
        let distanceM: Double
        let seconds: Double
        let elevDeltaM: Double?
        var paceSecPerKm: Double { seconds / (distanceM / 1000) }
        var isFull: Bool { distanceM >= RouteSplits.splitMeters }
    }

    struct Summary: Equatable {
        let splits: [Split]
        let gainM: Double?
        let lossM: Double?
        let maxAltM: Double?
    }

    static func compute(_ points: [WorkoutRoutePoint]) -> Summary? {
        guard points.count >= 2 else { return nil }
        // Routes saved before the active clock was stored fall back to the wall clock.
        let seconds = points.map { Double($0.elapsedMs ?? $0.tMs) / 1000 }
        let alt = smoothed(points.map(\.altM))

        var splits: [Split] = []
        var covered = 0.0, startM = 0.0
        var startSec = seconds[0], startAlt = alt[0]
        for i in 1..<points.count {
            let leg = RouteMath.haversineMeters(RouteMath.LatLng(points[i - 1].lat, points[i - 1].lon),
                                                RouteMath.LatLng(points[i].lat, points[i].lon))
            guard leg > 0 else { continue }
            while covered + leg >= startM + splitMeters {
                let f = (startM + splitMeters - covered) / leg
                let sec = seconds[i - 1] + f * (seconds[i] - seconds[i - 1])
                let height = lerp(alt[i - 1], alt[i], f)
                splits.append(Split(index: splits.count + 1, distanceM: splitMeters, seconds: sec - startSec,
                                    elevDeltaM: delta(startAlt, height)))
                startM += splitMeters
                startSec = sec
                startAlt = height
            }
            covered += leg
        }
        // Under 50 m left over is noise at the finish, not a split.
        let rest = covered - startM
        if rest >= 50 {
            splits.append(Split(index: splits.count + 1, distanceM: rest, seconds: seconds[points.count - 1] - startSec,
                                elevDeltaM: delta(startAlt, alt[points.count - 1])))
        }

        let heights = alt.compactMap { $0 }
        guard heights.count >= 2 else { return Summary(splits: splits, gainM: nil, lossM: nil, maxAltM: heights.max()) }
        var gain = 0.0, loss = 0.0, anchor = heights[0]
        for h in heights where abs(h - anchor) >= hysteresisM {
            if h > anchor { gain += h - anchor } else { loss += anchor - h }
            anchor = h
        }
        return Summary(splits: splits, gainM: gain, lossM: loss, maxAltM: heights.max())
    }

    /// Centred moving average over the neighbours that have an altitude.
    private static func smoothed(_ alt: [Double?]) -> [Double?] {
        alt.indices.map { i in
            guard alt[i] != nil else { return nil }
            let near = alt[max(0, i - smoothWindow / 2)...min(alt.count - 1, i + smoothWindow / 2)].compactMap { $0 }
            return near.reduce(0, +) / Double(near.count)
        }
    }

    private static func lerp(_ a: Double?, _ b: Double?, _ f: Double) -> Double? {
        guard let a, let b else { return a ?? b }
        return a + f * (b - a)
    }

    private static func delta(_ from: Double?, _ to: Double?) -> Double? {
        guard let from, let to else { return nil }
        return to - from
    }
}
