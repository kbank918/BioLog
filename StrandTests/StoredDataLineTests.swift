import XCTest
@testable import Strand

/// The backup page names the size of the stored data, and warns once a restore of it would ask again.
@MainActor
final class StoredDataLineTests: XCTestCase {

    func testOnlyADatabaseOverTheRestoreLimitCarriesTheWarning() {
        let limit = DataBackup.maxBackupSQLiteBytes
        let warning = "needs one extra confirmation"
        XCTAssertTrue(BackupSyncView.storedDataLine(bytes: 5_000_000).hasSuffix(StorageView.format(5_000_000)))
        XCTAssertFalse(BackupSyncView.storedDataLine(bytes: limit).contains(warning))
        XCTAssertTrue(BackupSyncView.storedDataLine(bytes: limit + 1).contains(warning))
    }
}
