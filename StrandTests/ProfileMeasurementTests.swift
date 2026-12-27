import XCTest
import StrandAnalytics
import StrandImport
import WhoopStore
@testable import Strand

/// The typed and imported body numbers: device forms, the glasses prescription, and what the profile takes over.
@MainActor
final class ProfileMeasurementTests: XCTestCase {
    private func rows(_ form: DeviceForm, _ entries: [String: String]) -> [LabMarkerRow] {
        deviceReadingRows(form, entries: entries, takenAt: Date(timeIntervalSince1970: 1_766_000_000), note: " ",
                          deviceId: "my-whoop")
    }

    func testEveryBoxHasAMarker() {
        for key in DeviceForm.allCases.flatMap(\.keys) { XCTAssertNotNil(MarkerCatalog.definition(for: key), key) }
    }

    func testBlankBoxesAreSkippedAndACommaDecimalIsRead() {
        let saved = rows(.scale, ["weight": "72,4", "body_fat": "", "muscle_mass": "55.1"])
        XCTAssertEqual(saved.map(\.markerKey), ["weight", "muscle_mass"])
        XCTAssertEqual(saved.map(\.value), [72.4, 55.1])
        XCTAssertNil(saved.first?.note)
    }

    func testABadNumberOrHalfABloodPressureSavesNothing() {
        XCTAssertTrue(rows(.scale, ["weight": "72.4", "body_fat": "1.2.3"]).isEmpty)
        XCTAssertTrue(rows(.bloodPressure, ["bp_systolic": "120", "resting_pulse": "60"]).isEmpty)
        XCTAssertEqual(rows(.bloodPressure, ["bp_systolic": "120", "bp_diastolic": "78"]).count, 2)
    }

    func testTheEcgResultIsKeptAsWords() {
        let saved = rows(.ecg, ["ecg_result": "Normal sinus rhythm"])
        XCTAssertEqual(saved.map(\.valueText), ["Normal sinus rhythm"])
        XCTAssertNil(saved.first?.value ?? nil)
    }

    func testSyncingACuffReadingTwiceGivesTheSameRows() {
        let read = { bloodPressureRows(takenAt: Date(timeIntervalSince1970: 1_766_000_000), systolic: 121, diastolic: 79, deviceId: "x") }
        XCTAssertEqual(read().map(\.id), read().map(\.id))
        XCTAssertEqual(read().map(\.markerKey), ["bp_systolic", "bp_diastolic"])
        XCTAssertEqual(read().map(\.value), [121, 79])
    }

    func testTheProfileTakesTheNewestWeightAndATypedOneWinsItsDay() {
        func typed(_ day: String, _ kg: Double, at: Int = 0) -> LabMarkerRow {
            LabMarkerRow(id: "\(day)-\(at)", deviceId: "my-whoop", markerKey: "weight", category: "bodyMeasurement", day: day,
                         takenAt: at, value: kg, valueText: nil, unit: "kg", source: "manual", note: nil, referenceText: nil)
        }
        func imported(_ day: String, _ kg: Double?) -> AppleDaily {
            AppleDaily(day: day, steps: nil, activeKcal: nil, basalKcal: nil, vo2max: nil, avgHr: nil, maxHr: nil,
                       walkingHr: nil, weightKg: kg)
        }
        let scale = [imported("2026-09-25", 72.4), imported("2026-09-20", 73), imported("2026-09-26", nil)]
        XCTAssertEqual(MeasuredProfile.newestWeight(typed: [], imported: scale), 72.4)
        XCTAssertEqual(MeasuredProfile.newestWeight(typed: [typed("2026-09-27", 71.5)], imported: scale), 71.5)
        XCTAssertEqual(MeasuredProfile.newestWeight(typed: [typed("2026-09-21", 71.5)], imported: scale), 72.4)
        let twice = [typed("2026-09-25", 71, at: 1), typed("2026-09-25", 71.5, at: 2)]
        XCTAssertEqual(MeasuredProfile.newestWeight(typed: twice, imported: scale), 71.5)
        XCTAssertNil(MeasuredProfile.newestWeight(typed: [], imported: []))
    }

    func testTheEyePrescriptionReadsBackWhatItWroteAndDropsTheRest() {
        var eyes = EyePrescription()
        eyes.right = EyeLens(sph: -1.25, cyl: -0.5, axis: 90)
        eyes.left.sph = 2
        eyes.ipd = 63.5
        XCTAssertEqual(EyePrescription(eyes.encoded), eyes)
        XCTAssertEqual(eyes.encoded, "-1.25,-0.5,90;2.0,,;63.5")
        XCTAssertEqual(EyePrescription(""), EyePrescription())
        XCTAssertEqual(EyePrescription("-1.3,99,200;x;20"), EyePrescription(), "off the wheel")
        XCTAssertEqual(dioptres(1.5), "+1.50")
        XCTAssertEqual(dioptres(0), "0.00")
    }

    /// The first-run setup asks for exactly what is not saved yet; the stand-ins never count as an answer.
    func testOnlyWhatIsNotSavedIsMissing() {
        let keys = ["profile.dateOfBirth", "profile.age", "profile.sex", "profile.weightKg", "profile.heightCm"]
        let before = keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (key, value) in before { UserDefaults.standard.set(value, forKey: key) } }
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        let profile = ProfileStore()
        XCTAssertEqual(profile.missing, Set(ProfileBasic.allCases))
        profile.sex = "female"
        profile.dateOfBirth = ProfileStore.dateOfBirth(forAge: 30)
        XCTAssertEqual(profile.missing, [.weight, .height])
        XCTAssertEqual(ProfileStore().missing, [.weight, .height])
    }
}
