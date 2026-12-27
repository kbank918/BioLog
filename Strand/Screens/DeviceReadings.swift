//  DeviceReadings.swift
//  Typing in what a home device showed: a cuff, a scale, a tape measure, a small ECG or a nerve checker.

import StrandAnalytics
import StrandDesign
import StrandImport
import SwiftUI
import WhoopStore

enum DeviceForm: String, CaseIterable, Identifiable {
    case bloodPressure, scale, tape, ecg, nerve
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .bloodPressure: return "Blood pressure"
        case .scale: return "Body scale"
        case .tape: return "Tape measure"
        case .ecg: return "ECG"
        case .nerve: return "Nerve check"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .bloodPressure: return "Systolic, diastolic, pulse"
        case .scale: return "Weight, fat, muscle, water, bone"
        case .tape: return "Bicep, chest, waist"
        case .ecg: return "Heart rate and the result shown"
        case .nerve: return "Your nerve score"
        }
    }

    var icon: String {
        switch self {
        case .bloodPressure: return "heart.fill"
        case .scale: return "scalemass.fill"
        case .tape: return "ruler.fill"
        case .ecg: return "waveform.path.ecg"
        case .nerve: return "dot.radiowaves.left.and.right"
        }
    }

    /// The boxes, top to bottom.
    var keys: [String] {
        switch self {
        case .bloodPressure: return [LabBookProjection.bpSystolicKey, LabBookProjection.bpDiastolicKey, "resting_pulse"]
        case .scale: return ["weight", "body_fat", "muscle_mass", "body_water", "visceral_fat", "bone_mass"]
        case .tape: return ["bicep", "chest", "waist"]
        case .ecg: return ["ecg_heart_rate", MarkerCatalog.ecgResultKey]
        case .nerve: return ["nerve_score"]
        }
    }
}

/// The rows to save for what was typed, or none while something is wrong: a box that is not a number, or half a
/// blood pressure. Empty boxes are skipped.
func deviceReadingRows(_ form: DeviceForm, entries: [String: String], takenAt: Date, note: String,
                       deviceId: String) -> [LabMarkerRow] {
    let epoch = Int(takenAt.timeIntervalSince1970)
    let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
    var rows: [LabMarkerRow] = []
    for key in form.keys {
        let raw = (entries[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, let marker = MarkerCatalog.definition(for: key) else { continue }
        let isText = key == MarkerCatalog.ecgResultKey
        var number: Double?
        if !isText {
            guard let v = Double(raw.replacingOccurrences(of: ",", with: ".")), v.isFinite, v >= 0 else { return [] }
            number = v
        }
        rows.append(LabMarkerRow(
            id: "\(key)-\(epoch)-\(UUID().uuidString.prefix(8))", deviceId: deviceId, markerKey: key,
            category: marker.category.rawValue, day: LabBookFormat.dayKey(takenAt), takenAt: epoch, value: number,
            valueText: isText ? raw : nil, unit: marker.canonicalUnit, source: "manual",
            note: note.isEmpty ? nil : note, referenceText: nil))
    }
    let keys = Set(rows.map(\.markerKey))
    let halfPressure = keys.contains(LabBookProjection.bpSystolicKey) != keys.contains(LabBookProjection.bpDiastolicKey)
    return halfPressure ? [] : rows
}

/// The pair for one cuff reading from Apple Health. The id is fixed by its time, so a second sync adds nothing.
func bloodPressureRows(takenAt: Date, systolic: Double, diastolic: Double, deviceId: String) -> [LabMarkerRow] {
    let epoch = Int(takenAt.timeIntervalSince1970)
    return [(LabBookProjection.bpSystolicKey, systolic), (LabBookProjection.bpDiastolicKey, diastolic)].map { key, value in
        LabMarkerRow(id: "\(WorkoutSource.appleHealthSource)-\(key)-\(epoch)", deviceId: deviceId, markerKey: key,
                     category: LabMarkerCategory.bloodPressure.rawValue, day: LabBookFormat.dayKey(takenAt),
                     takenAt: epoch, value: value, valueText: nil, unit: "mmHg", source: WorkoutSource.appleHealthSource,
                     note: nil, referenceText: nil)
    }
}

/// What to add: a device, any other marker, or a file.
struct AddReadingSheet: View {
    let onSave: ([LabMarkerRow]) async -> Void
    let onImport: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(DeviceForm.allCases) { form in
                        NavigationLink { DeviceReadingForm(form: form, onSave: onSave) } label: {
                            row(form.icon, form.title, form.detail)
                        }
                        Divider().overlay(StrandPalette.hairline)
                    }
                    NavigationLink { MarkerEditorView(onSave: onSave) } label: {
                        row("plus", "Something else", "Blood tests or your own marker")
                    }
                    Divider().overlay(StrandPalette.hairline)
                    Button(action: onImport) {
                        row("tray.and.arrow.down", "Import readings", "CSV: date, marker, value, unit")
                    }
                }
                .buttonStyle(.plain)
            }
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
            .navigationTitle("Add a reading")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .tint(StrandPalette.accent)
        #if os(macOS)
        .frame(width: 520, height: 720)
        #endif
    }

    private func row(_ icon: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        SettingsLinkLabel(title, icon: icon, detail: detail).frame(minHeight: 60)
    }
}

struct DeviceReadingForm: View {
    let form: DeviceForm
    let onSave: ([LabMarkerRow]) async -> Void
    @EnvironmentObject private var repo: Repository
    @State private var entries: [String: String] = [:]
    @State private var takenAt = Date()
    @State private var note = ""
    @State private var saving = false
    @FocusState private var focused: String?

    var body: some View {
        let rows = deviceReadingRows(form, entries: entries, takenAt: takenAt, note: note, deviceId: repo.deviceId)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Leave a box empty to skip it.").font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                ForEach(form.keys.compactMap(MarkerCatalog.definition(for:)), id: \.key) { marker in
                    let isText = marker.key == MarkerCatalog.ecgResultKey
                    field(marker.displayName, key: marker.key, unit: marker.canonicalUnit,
                          hint: isText ? "e.g. Normal sinus rhythm" : "", isNumber: !isText,
                          text: Binding(get: { entries[marker.key] ?? "" }, set: { entries[marker.key] = $0 }))
                }
                HStack {
                    Text("Date").font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                    Spacer()
                    DatePicker("Date", selection: $takenAt, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                }
                field(String(localized: "Note (optional)"), key: "note", unit: "", hint: "", isNumber: false, text: $note)
                NoopButton("Save", systemImage: "checkmark", kind: .primary, fullWidth: true) {
                    saving = true
                    Task { await onSave(rows) }
                }
                .disabled(rows.isEmpty || saving)
            }
            .padding(16)
        }
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
        .navigationTitle(form.title)
        .keyboardDoneToolbar($focused)
    }

    private func field(_ title: String, key: String, unit: String, hint: LocalizedStringKey, isNumber: Bool,
                       text: Binding<String>) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
            HStack(spacing: 8) {
                Group {
                    if isNumber { TextField(hint, text: text).numericKeyboard() } else { TextField(hint, text: text) }
                }
                .textFieldStyle(.plain).font(StrandFont.bodyNumber).foregroundStyle(StrandPalette.textPrimary)
                .focused($focused, equals: key)
                .accessibilityLabel(Text(verbatim: unit.isEmpty ? title : "\(title), \(unit)"))
                Text(verbatim: unit).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            }
            .padding(.horizontal, 12).frame(minHeight: 48)
            .background(StrandPalette.surfaceInset, in: shape)
            .overlay(shape.strokeBorder(StrandPalette.hairline, lineWidth: 1))
        }
    }
}
