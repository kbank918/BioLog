//  ProfileFields.swift
//  The wearer's own basics (birthday, sex, height, weight) and glasses prescription, as shown in the Lab Book and
//  in the first-run setup.

import StrandDesign
import SwiftUI

/// One eye of a glasses prescription. A nil value has not been entered.
struct EyeLens: Equatable {
    var sph: Double? = nil
    var cyl: Double? = nil
    var axis: Int? = nil
}

struct EyePrescription: Equatable {
    var right = EyeLens()
    var left = EyeLens()
    /// The distance between the pupils, in millimetres.
    var ipd: Double? = nil

    static let sph = quarterSteps(20)
    static let cyl = quarterSteps(10)
    static let axis = Array(1...180)
    static let ipd = (80...160).map { Double($0) / 2 }

    private static func quarterSteps(_ limit: Int) -> [Double] { (-limit * 4...limit * 4).map { Double($0) / 4 } }

    init() {}

    /// Reads what `encoded` wrote. Anything outside the steps the app offers is dropped.
    init(_ raw: String) {
        let parts = raw.components(separatedBy: ";")
        func eye(_ i: Int) -> EyeLens {
            let v = parts.indices.contains(i) ? parts[i].components(separatedBy: ",") : []
            func field(_ k: Int) -> String { v.indices.contains(k) ? v[k] : "" }
            return EyeLens(sph: Double(field(0)).flatMap { Self.sph.contains($0) ? $0 : nil },
                           cyl: Double(field(1)).flatMap { Self.cyl.contains($0) ? $0 : nil },
                           axis: Int(field(2)).flatMap { Self.axis.contains($0) ? $0 : nil })
        }
        right = eye(0)
        left = eye(1)
        ipd = (parts.count > 2 ? Double(parts[2]) : nil).flatMap { Self.ipd.contains($0) ? $0 : nil }
    }

    /// `sph,cyl,axis;sph,cyl,axis;ipd` for the right eye, the left eye and the pupils. The same text as on Android.
    var encoded: String {
        func eye(_ lens: EyeLens) -> String {
            [lens.sph.map { "\($0)" }, lens.cyl.map { "\($0)" }, lens.axis.map { "\($0)" }]
                .map { $0 ?? "" }.joined(separator: ",")
        }
        return "\(eye(right));\(eye(left));\(ipd.map { "\($0)" } ?? "")"
    }
}

func dioptres(_ value: Double) -> String { value == 0 ? "0.00" : String(format: "%+.2f", value) }

#if os(iOS)
/// A value that opens a wheel to change it. A `title` names the sheet and is what VoiceOver says.
struct WheelField: View {
    let title: String
    let value: String
    let options: [String]
    /// The row the wheel starts on.
    let selected: Int
    var alignment: Alignment = .trailing
    let onSelect: (Int) -> Void

    @State private var open = false
    @State private var choice = 0

    var body: some View {
        Button {
            choice = selected
            open = true
        } label: {
            Text(verbatim: value).font(StrandFont.bodyNumber).foregroundStyle(StrandPalette.accent)
                .frame(minWidth: 44, minHeight: 44, alignment: alignment).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(title), \(value)"))
        .sheet(isPresented: $open) {
            NavigationStack {
                Picker(title, selection: $choice) {
                    ForEach(options.indices, id: \.self) { Text(verbatim: options[$0]).tag($0) }
                }
                .pickerStyle(.wheel).labelsHidden()
                .navigationTitle(Text(verbatim: title)).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { open = false } }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { onSelect(choice); open = false } }
                }
            }
            .tint(StrandPalette.accent)
            .presentationDetents([.height(320)])
        }
    }
}

private let notSet = String(localized: "Not set")

/// Birthday, sex, height and weight as rows. `weight` replaces the weight row once a measured weight exists.
struct ProfileBasicsRows<Weight: View>: View {
    @ObservedObject var profile: ProfileStore
    @ViewBuilder var weight: () -> Weight

    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @State private var pickingBirthday = false
    @State private var birthday = Date()

    private static var heights: [Double] { Array(stride(from: 120, through: 230, by: 1)) }

    var body: some View {
        let units = UnitSystem(rawValue: unitSystemRaw) ?? .metric
        VStack(spacing: 0) {
            SettingsFormRow("Birthday") { birthdayField }
            Divider().overlay(StrandPalette.hairline)
            SettingsFormRow("Sex") {
                SegmentedPillControl(["male", "female", "nonbinary"] as [String?], selection: Binding(
                    get: { profile.missing.contains(.sex) ? nil : profile.sex },
                    set: { if let sex = $0 { profile.sex = sex } })) { Self.sexLabel($0) }
            }
            .padding(.vertical, 8)
            Divider().overlay(StrandPalette.hairline)
            SettingsFormRow("Height") {
                WheelField(title: String(localized: "Height"),
                           value: profile.missing.contains(.height) ? notSet
                               : UnitFormatter.heightFromCentimeters(profile.heightCm, system: units),
                           options: Self.heights.map { UnitFormatter.heightFromCentimeters($0, system: units) },
                           selected: nearest(profile.heightCm, Self.heights)) { profile.heightCm = Self.heights[$0] }
            }
            Divider().overlay(StrandPalette.hairline)
            weight()
        }
    }

    private static func sexLabel(_ sex: String?) -> String {
        switch sex {
        case "male": return String(localized: "Male")
        case "female": return String(localized: "Female")
        default: return String(localized: "Non-binary")
        }
    }

    private var birthdayField: some View {
        let unset = profile.missing.contains(.birthday)
        return Button {
            birthday = profile.dateOfBirth
            pickingBirthday = true
        } label: {
            VStack(alignment: .trailing, spacing: 0) {
                Text(verbatim: unset ? notSet : profile.dateOfBirth
                    .formatted(.dateTime.day().month(.abbreviated).year().locale(AppLanguage.activeLocale)))
                    .font(StrandFont.bodyNumber).foregroundStyle(StrandPalette.accent)
                if !unset {
                    Text("\(profile.age) years old").font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $pickingBirthday) {
            NavigationStack {
                DatePicker("Birthday", selection: $birthday, in: ProfileStore.dateOfBirthRange, displayedComponents: .date)
                    .datePickerStyle(.wheel).labelsHidden()
                    .navigationTitle("Birthday").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { pickingBirthday = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { profile.dateOfBirth = birthday; pickingBirthday = false }
                        }
                    }
            }
            .tint(StrandPalette.accent)
            .presentationDetents([.height(320)])
        }
    }
}

struct WeightRow: View {
    @ObservedObject var profile: ProfileStore
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    private static var weights: [Double] { Array(stride(from: 30, through: 250, by: 0.5)) }

    var body: some View {
        let units = UnitSystem(rawValue: unitSystemRaw) ?? .metric
        SettingsFormRow("Weight") {
            WheelField(title: String(localized: "Weight"),
                       value: profile.missing.contains(.weight) ? notSet
                           : UnitFormatter.massFromKilograms(profile.weightKg, system: units),
                       options: Self.weights.map { UnitFormatter.massFromKilograms($0, system: units) },
                       selected: nearest(profile.weightKg, Self.weights)) { profile.weightKg = Self.weights[$0] }
        }
    }
}

private func nearest(_ value: Double, _ steps: [Double]) -> Int {
    steps.indices.min { abs(steps[$0] - value) < abs(steps[$1] - value) } ?? 0
}

struct EyePrescriptionCard: View {
    @Binding var value: EyePrescription

    var body: some View {
        NoopCard(padding: 16) {
            VStack(alignment: .leading, spacing: 0) {
                eye(String(localized: "Right eye"), $value.right)
                Divider().overlay(StrandPalette.hairline).padding(.vertical, 8)
                eye(String(localized: "Left eye"), $value.left)
                Divider().overlay(StrandPalette.hairline).padding(.vertical, 8)
                SettingsFormRow("IPD", info: String(localized: "The distance between your pupils, in millimetres.")) {
                    wheel("IPD", EyePrescription.ipd, $value.ipd, start: 63, alignment: .trailing) { "\($0) mm" }
                }
            }
        }
    }

    private func eye(_ name: String, _ lens: Binding<EyeLens>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: name).font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
            HStack {
                column("SPH") { wheel("\(name) SPH", EyePrescription.sph, lens.sph, start: 0, dioptres) }
                column("CYL") { wheel("\(name) CYL", EyePrescription.cyl, lens.cyl, start: 0, dioptres) }
                column("AXIS") { wheel("\(name) AXIS", EyePrescription.axis, lens.axis, start: 90) { "\($0)°" } }
            }
        }
    }

    private func column<Field: View>(_ name: String, @ViewBuilder field: () -> Field) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: name).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            field()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The first row of the wheel clears the value.
    private func wheel<Step: Equatable>(_ title: String, _ steps: [Step], _ value: Binding<Step?>, start: Step, alignment: Alignment = .leading,
                                        _ format: @escaping (Step) -> String) -> some View {
        WheelField(title: title, value: value.wrappedValue.map(format) ?? "–", options: [notSet] + steps.map(format),
                   selected: (steps.firstIndex(of: value.wrappedValue ?? start) ?? -1) + 1, alignment: alignment) {
            value.wrappedValue = $0 == 0 ? nil : steps[$0 - 1]
        }
    }
}
#endif
