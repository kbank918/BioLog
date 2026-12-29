import XCTest
@testable import Strand

/// Leaving the Add-a-WHOOP wizard must put back the strap its scan interrupted. The scan drops the pending
/// connect and points the engine at the scanned family, and nothing undid either, so a saved strap could stay
/// disconnected until a manual Connect. Bluetooth is not up yet in these tests, so a dial shows as the
/// "cannot scan yet" line that every connect attempt writes in that state.
@MainActor
final class AddStrapScanLeaveTests: XCTestCase {

    private let key = "selectedWhoopModel"
    private var savedModel: String?

    override func setUp() async throws {
        savedModel = UserDefaults.standard.string(forKey: key)
        UserDefaults.standard.set(WhoopModel.whoop4.rawValue, forKey: key)
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(savedModel, forKey: key)
    }

    private func dials(_ state: LiveState) -> Int {
        state.log.filter { $0.contains("cannot scan yet") }.count
    }

    /// The same steps as `AppModel.presentWhoopScan`.
    private func scan(_ manager: BLEManager, for model: WhoopModel) {
        manager.prepareForPresentScan(model: model)
        UserDefaults.standard.set(model.rawValue, forKey: key)
        manager.connect(model: model)
        manager.scanForWhoops()
        manager.stopWhoopScan()
    }

    func testLeavingWithoutAPickDialsTheSavedStrapInItsOwnFamily() {
        let state = LiveState()
        let manager = BLEManager(state: state, collector: nil)
        scan(manager, for: .whoop5mg)
        let before = dials(state)
        manager.endPresentScan(adopted: false)
        XCTAssertEqual(dials(state), before + 1)
        XCTAssertFalse(manager.isWhoop5)
        XCTAssertEqual(WhoopModel.persisted, .whoop4)
        manager.endPresentScan(adopted: false)
        XCTAssertEqual(dials(state), before + 1, "leaving is put back once")
    }

    func testAStrapTheUserDisconnectedStaysDisconnectedEvenAfterARescan() {
        let state = LiveState()
        let manager = BLEManager(state: state, collector: nil)
        manager.disconnect()
        scan(manager, for: .whoop5mg)
        scan(manager, for: .whoop5mg)
        let before = dials(state)
        manager.endPresentScan(adopted: false)
        XCTAssertEqual(dials(state), before)
        XCTAssertEqual(WhoopModel.persisted, .whoop4)
    }

    func testAPickedStrapThatIsNowActiveKeepsItsFamily() {
        let state = LiveState()
        let manager = BLEManager(state: state, collector: nil)
        scan(manager, for: .whoop5mg)
        let before = dials(state)
        manager.endPresentScan(adopted: true)
        manager.endPresentScan(adopted: false)   // the sheet going away afterwards
        XCTAssertEqual(dials(state), before)
        XCTAssertEqual(WhoopModel.persisted, .whoop5mg)
    }
}
