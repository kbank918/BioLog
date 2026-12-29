import Foundation

/// Pure scheduling policy for iOS's best-effort Apple Health write-back refresh.
///
/// The BackgroundTasks framework decides the actual delivery time; this interval is only the earliest
/// time at which NOOP asks to be considered again. Keeping the policy framework-free makes the cadence
/// and authorization gate testable in the macOS-hosted app test target.
enum HealthWritebackSchedulePolicy {
    static let refreshInterval: TimeInterval = 60 * 60

    static func shouldSchedule(isAuthorized: Bool) -> Bool {
        isAuthorized
    }

    static func earliestBeginDate(after date: Date) -> Date {
        date.addingTimeInterval(refreshInterval)
    }

    /// The heart-rate export remembers how far it has written, per strap, and looks at most 48 h behind that mark.
    static let heartRateMarkPrefix = "hkHRWriteCursor.v1."

    /// For when older heart rate was added: without a mark the next export writes its whole window again.
    static func forgetHeartRateMarks(in defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(heartRateMarkPrefix) {
            defaults.removeObject(forKey: key)
        }
    }
}
