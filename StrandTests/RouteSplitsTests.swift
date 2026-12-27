import XCTest
@testable import Strand

/// The same cases as the Android `RouteSplitsTest`.
final class RouteSplitsTests: XCTestCase {

    /// A point every 10 m due north at a steady 3 m/s, so a kilometre takes 333.3 s.
    private func run(_ meters: Int, alt: (Int) -> Double?) -> [WorkoutRoutePoint] {
        let step = 10 / RouteMath.haversineMeters(RouteMath.LatLng(0, 0), RouteMath.LatLng(1, 0))
        return (0...(meters / 10)).map { i in
            WorkoutRoutePoint(lat: 51.5 + Double(i) * step, lon: -0.1, accuracyM: 5, tMs: 1,
                              altM: alt(i), elapsedMs: Int64(Double(i) * 10 / 3 * 1000))
        }
    }

    func testFullKilometresAndAPartialTail() throws {
        let s = try XCTUnwrap(RouteSplits.compute(run(2500) { _ in nil }))
        XCTAssertEqual(s.splits.count, 3)
        XCTAssertEqual(s.splits[0].distanceM, 1000, accuracy: 1e-6)
        XCTAssertEqual(s.splits[0].seconds, 333.3, accuracy: 1)
        XCTAssertEqual(s.splits[1].paceSecPerKm, 333.3, accuracy: 1)
        XCTAssertEqual(s.splits[2].distanceM, 500, accuracy: 5)
        XCTAssertEqual(s.splits[2].paceSecPerKm, 333.3, accuracy: 2)
        XCTAssertNil(s.gainM)
    }

    func testSteadyClimbCountsAsGainAndNoisyFlatDoesNot() throws {
        let up = try XCTUnwrap(RouteSplits.compute(run(2000) { Double($0) * 0.1 }))
        XCTAssertEqual(try XCTUnwrap(up.gainM), 20, accuracy: 3)
        XCTAssertEqual(try XCTUnwrap(up.lossM), 0, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(up.splits[0].elevDeltaM), 10, accuracy: 1.5)

        let level = try XCTUnwrap(RouteSplits.compute(run(2000) { $0 % 2 == 0 ? 50 : 52 }))
        XCTAssertLessThan(try XCTUnwrap(level.gainM), 3, "jitter must not read as climbing")
    }

    func testTooFewFixesGiveNothing() {
        XCTAssertNil(RouteSplits.compute([WorkoutRoutePoint(lat: 0, lon: 0, accuracyM: 5, tMs: 1)]))
    }

    /// A route banked before altitude and the active clock existed must still load.
    func testPointsSavedByAnOlderVersionStillDecode() throws {
        let old = Data(#"[{"lat":51.5,"lon":-0.1,"accuracyM":5,"tMs":1000}]"#.utf8)
        let point = try XCTUnwrap(RoutePointStore.decode(old)?.first)
        XCTAssertNil(point.altM)
        XCTAssertNil(point.elapsedMs)
    }
}
