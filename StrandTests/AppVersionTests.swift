import XCTest
@testable import Strand

/// "What's New" shows the app's own version and notes, and undecoded strap history is tried again on every
/// new build. Both used a version number copied from NOOP that no BioLog release changed.
@MainActor
final class AppVersionTests: XCTestCase {

    private func info(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }

    func testWhatsNewShowsTheAppsOwnVersion() {
        XCTAssertEqual(AppChangelog.currentVersion, info("CFBundleShortVersionString"))
    }

    func testTheReplayGateMovesWithTheBuildNumber() {
        XCTAssertEqual(BLEManager.appBuild, info("CFBundleVersion"))
    }

    func testTheNotesStartAtTheFirstBioLogRelease() {
        XCTAssertEqual(AppChangelog.releases.last?.version, "1.0.0")
    }
}
