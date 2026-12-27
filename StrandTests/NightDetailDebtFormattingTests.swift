import XCTest
import StrandDesign
import StrandAnalytics
@testable import Strand

final class NightDetailDebtFormattingTests: XCTestCase {
    func testDebtIsGreenUnderTenMinutesAndRedFromAnHour() {
        XCTAssertEqual(nightDetailDebtCaption(9.9), String(localized: "On target"))
        XCTAssertEqual(sleepDebtVerdict(9.9), .good)
        XCTAssertEqual(nightDetailDebtCaption(10), String(localized: "Below need"))
        XCTAssertEqual(sleepDebtVerdict(10), .watch)
        XCTAssertEqual(sleepDebtVerdict(60), .bad)
        XCTAssertNil(sleepDebtVerdict(nil))
    }
}
