import Foundation
import WhoopStore

// MARK: - Imported per-workout HR zones
//
// `zonesJSON` is the verbatim HR-zone-percentage object from the WHOOP CSV import
// (WhoopImporter writes "z1"…"z5"; the Android importer writes "zone1"…"zone5" for the
// same data — tolerate both so a cache moved between platforms still renders). Values
// are 0–100 percent of the workout's duration and may sum to less than 100 (time below
// zone 1 is not exported).
enum WorkoutZones {

    /// Percent of the session in zone 0…5, or nil when the row carries no usable zone data. Zone 0 is the
    /// rest of the session: the export leaves out the time below zone 1.
    static func percents(_ zonesJSON: String?) -> [Double]? {
        guard let zonesJSON,
              let data = zonesJSON.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        let p = (1...5).map { i -> Double in
            let v = (obj["z\(i)"] ?? obj["zone\(i)"]) as? NSNumber
            return min(max(v?.doubleValue ?? 0, 0), 100)
        }
        let sum = p.reduce(0, +)
        return sum > 0 ? [max(0, 100 - sum)] + p : nil
    }
}
