import Foundation

/// Single source of truth for the in-app "What's New" screen and the expectation-setting copy used
/// in onboarding.
enum AppChangelog {

    /// The app's own version. The "What's New" sheet shows automatically when the stored last-seen
    /// version differs from it, so add a release below when the version goes up.
    static let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    struct Release: Identifiable {
        let version: String
        let title: String
        let date: String
        let items: [String]
        var id: String { version }
    }

    /// Newest first.
    static let releases: [Release] = [
        Release(
            version: "1.0.0",
            title: "The first BioLog",
            date: "December 2026",
            items: [
                "Recovery, Sleep, Strain and activity calories are tuned to read closer to WHOOP's own numbers.",
                "The longest sleep of the day is the main sleep. Sleep hours, resting heart rate and HRV come from it alone.",
                "Activities and daytime naps save themselves.",
                "Max heart rate and the heart rate zones adjust by themselves as activities show a higher peak.",
                "New design with shorter pages: green means good, yellow means careful, red means bad.",
                "BioLog is a fork of NOOP, and almost everything that makes it work is NOOP's.",
            ]
        ),
    ]

    /// Expectation-setting points shown during onboarding and at the top of "What's New". This is the
    /// “what is this and what should I expect” story, so people don't have to go read GitHub.
    struct Expectation: Identifiable {
        let icon: String      // SF Symbol
        let title: String
        let body: String
        var id: String { title }
    }

    static let expectations: [Expectation] = [
        Expectation(
            icon: "flask",
            title: String(localized: "Independent, and experimental"),
            body: String(localized: "BioLog is a personal, open project: not the WHOOP app, and not affiliated with WHOOP. It reads a strap you own, on your own device. Treat it as a capable work-in-progress rather than a finished product.")),
        Expectation(
            icon: "checkmark.seal",
            title: String(localized: "WHOOP 4.0 is the most tested path"),
            body: String(localized: "WHOOP 4.0 is tested and works end to end. WHOOP 5.0/MG is newer: live heart rate and strap history work, and BioLog scores sleep, recovery and strain from them on your device. Some overnight inputs are still incomplete on 5/MG, so its sleep stages are approximate. BioLog always tells you what's live versus still building.")),
        Expectation(
            icon: "hourglass",
            title: String(localized: "Your scores build over a few nights"),
            body: String(localized: "Live heart rate is instant. Recovery, strain and sleep sharpen as BioLog learns your baseline over your first nights of wear. Want your history now? Import your WHOOP export in Data Sources and it backfills in about a minute.")),
        Expectation(
            icon: "lock.shield",
            title: String(localized: "Everything stays on your device"),
            body: String(localized: "No account, no cloud, no sync. BioLog talks only to your strap and keeps everything local. Your data is yours alone.")),
    ]
}
