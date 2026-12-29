import SwiftUI
import StrandDesign

/// Backup & Sync (folder destination). The Apple mirror of the Android `BackupSyncScreen`: pick a
/// folder, turn on daily auto-backup (an on-launch catch-up), back up now, or restore from a snapshot
/// already in that folder. Snapshots are the existing `.noopbak` whole-DB format. Point the folder at
/// Google Drive / iCloud / Dropbox for off-device sync with no in-app cloud account.
struct BackupSyncView: View {
    @EnvironmentObject var model: AppModel

    @State private var auto = FolderBackup.autoEnabled
    @State private var folderLabel = FolderBackup.folderLabel()
    @State private var lastMs = FolderBackup.lastBackupMs
    @State private var keep = FolderBackup.keepCount
    @State private var busy = false
    @State private var storedBytes: Int64?

    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false

    // Restore flow: pick a snapshot from the folder (or any file), then confirm before it replaces all data.
    @State private var showRestoreSheet = false
    @State private var snapshots: [FolderBackup.Snapshot] = []
    @State private var pendingRestore: FolderBackup.Snapshot?
    @State private var confirmRestore = false
    @State private var confirmFileRestore = false
    @State private var confirmOversizeRestore = false
    @State private var oversizeMessage = ""

    var body: some View {
        ScreenScaffold(title: "Backup & Sync") {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                folderCard
                autoCard
                restoreCard
                TrendsReportCard(days: model.repo.days)
                NoopButton("Export CSV…", systemImage: "tablecells", kind: .secondary, fullWidth: true) { exportCsv() }
                    .disabled(busy)
            }
        }
        .task { await measureStoredData() }
        .alert(alertTitle, isPresented: $showAlert) {
            Button("OK", role: .cancel) {}
        } message: { Text(alertMessage) }
        .sheet(isPresented: $showRestoreSheet) {
            RestorePickerSheet(snapshots: snapshots, onChoose: { chosen in
                showRestoreSheet = false
                pendingRestore = chosen
                if chosen != nil { confirmRestore = true }
            }, onOtherFile: {
                showRestoreSheet = false
                confirmFileRestore = true
            })
        }
        .alert("Restore this backup?", isPresented: $confirmRestore, presenting: pendingRestore) { snap in
            Button("Replace all data", role: .destructive) { runRestore(snap) }
            Button("Cancel", role: .cancel) { pendingRestore = nil }
        } message: { snap in
            // A name-only snapshot (timeMs 0) has no real date, so name the file instead of "1 Jan 1970".
            Text(snap.timeMs > 0
                 ? "Replace all current data with the backup from \(absoluteTime(snap.timeMs))? This cannot be undone."
                 : "Replace all current data with the backup \(snap.name)? This cannot be undone.")
        }
        .alert("Restore from a file?", isPresented: $confirmFileRestore) {
            Button("Choose a file", role: .destructive) { restoreFile() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The backup you choose replaces all current data on \(Platform.deviceNounPhrase). This cannot be undone.")
        }
        .alert("Backup problem", isPresented: $confirmOversizeRestore) {
            Button("Restore", role: .destructive) { restoreFile(allowOversize: true) }
            Button("Cancel", role: .cancel) {}
        } message: { Text(oversizeMessage) }
    }

    // MARK: - Cards

    private var folderCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 10) {
                TitleWithInfo("Backup folder", info: [
                    String(localized: "Tip: choose a folder in iCloud Drive and your backups sync to all your Apple devices automatically, no account setup needed."),
                    String(localized: "These backups are unencrypted too. If this folder syncs to Drive, Dropbox or iCloud, the readable file goes there as well — only point it at a service you trust."),
                ].joined(separator: "\n\n"), font: StrandFont.headline)
                Text(folderLabel.map { String(localized: "Saving to: \($0)") }
                     ?? String(localized: "No folder chosen yet. Pick one your cloud app already syncs, or any local folder."))
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                NoopButton(folderLabel == nil ? "Choose folder" : "Change folder",
                           systemImage: "folder", kind: .secondary) { chooseFolder() }
                    .disabled(busy)
                #if os(iOS)
                // #52: the system picker can refuse to turn on its Select button. This needs no picker.
                if !FolderBackup.useInternalFolder {
                    NoopButton("Use BioLog's own folder", systemImage: "iphone", kind: .tertiary) { useNoopFolder() }
                        .disabled(busy)
                }
                #endif
            }
        }
    }

    private var autoCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 14) {
                SettingsToggleRow("Daily auto-backup",
                                  info: String(localized: "Backs up to your folder about once a day and keeps the latest \(keep). On this platform it runs when you next open BioLog."),
                                  isOn: $auto)
                    .disabled(folderLabel == nil || busy)
                    .onChangeCompat(of: auto) { FolderBackup.autoEnabled = $0 }
                SettingsFormRow("Keep last snapshots",
                                info: String(localized: "Older backups beyond this many are pruned, oldest first (≈ that many days). If data ever corrupts, restore the newest.")) {
                    Picker("Keep last snapshots", selection: $keep) {
                        ForEach(FolderBackup.keepOptions, id: \.self) { n in Text(verbatim: "\(n)").tag(n) }
                    }
                    .labelsHidden().pickerStyle(.menu).tint(StrandPalette.accent)
                    .onChangeCompat(of: keep) { FolderBackup.keepCount = $0 }
                }
                Text(lastMs > 0 ? "Last backup: \(relativeTime(lastMs))" : "No backup yet.")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                if let storedBytes {
                    Text(Self.storedDataLine(bytes: storedBytes))
                        .font(StrandFont.caption)
                        .foregroundStyle(storedBytes > DataBackup.maxBackupSQLiteBytes
                                         ? StrandPalette.statusWarning : StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // #1097: auto-backup can stop without a word (folder moved, cloud disconnected).
                if auto, folderLabel != nil, lastMs > 0,
                   BackupSync.isBackupStale(lastBackupMs: lastMs,
                                            nowMs: Int(Date().timeIntervalSince1970 * 1000.0)) {
                    Label("Auto-backup hasn't run in a few days. Check the backup folder is still available — a moved or disconnected cloud folder stops backups silently.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.statusWarning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                NoopButton(busy ? "Working…" : "Back up now",
                           systemImage: "icloud.and.arrow.up", kind: .primary, fullWidth: true) { backupNow() }
                    .disabled(folderLabel == nil || busy)
            }
        }
    }

    private var restoreCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 10) {
                TitleWithInfo("Restore",
                              info: String(localized: "Replace this device's data with one of your backups. This overwrites current data, so back up first if unsure."),
                              font: StrandFont.headline)
                NoopButton("Restore from a backup…", systemImage: "arrow.uturn.backward", kind: .secondary) {
                    openRestorePicker()
                }
                .disabled(busy)
            }
        }
    }

    /// The size of the stored data. Past the size a restore accepts without asking, it says so here, because the
    /// folder backup itself reports nothing and a restore is too late to find out.
    static func storedDataLine(bytes: Int64) -> String {
        let size = StorageView.format(bytes)
        return bytes > DataBackup.maxBackupSQLiteBytes
            ? String(localized: "Stored data: \(size). Restoring a backup this large needs one extra confirmation.")
            : String(localized: "Stored data: \(size)")
    }

    // MARK: - Actions

    private func measureStoredData() async {
        storedBytes = await model.repo.storeHandle()?.databaseFileSizeBytes()
    }

    private func chooseFolder() {
        #if os(macOS)
        if FolderBackup.pickFolder() != nil { folderLabel = FolderBackup.folderLabel() }
        #else
        // #1000a assumed the iOS picker was refusing to ENABLE its Select button, leaving the user with
        // only Cancel. #2356 disproved that for at least one case: a reporter's log shows the delegate
        // firing after they picked an iCloud folder and pressed Open, so the button worked and iOS
        // declined the grant instead. Both still arrive here as nil, and UIKit gives us nothing to tell
        // them apart, which is exactly why the alert below describes the outcome rather than a cause.
        // Keep it that way: the previous guess is what sent the last investigation at the wrong failure.
        // Mildly chatty on a genuine Cancel; honest and actionable whenever no folder comes back.
        // `busy` guards against a double-tap stacking a second picker presentation on top of the first.
        busy = true
        Task {
            // Clear in a `defer` so it clears on ANY exit. It matters more here than elsewhere: every
            // control on this screen is `.disabled(busy)`, so a pick that never returned wedged the whole
            // screen — including the "Use NOOP's own folder" escape hatch. DocumentPicker now guarantees
            // the continuation resumes, but the flag must not depend on that promise holding.
            defer { busy = false }
            let picked = await FolderBackup.pickFolder()
            if picked != nil {
                folderLabel = FolderBackup.folderLabel()
            } else if !FolderBackup.useInternalFolder {
                // Only nag when there's no working destination. If the internal fallback is already
                // active, a cancelled picker changed nothing — and the button the message points at is
                // hidden, so alerting here would send the user chasing a control that isn't shown.
                alertTitle = String(localized: "No folder selected")
                alertMessage = String(localized: "BioLog didn't get a folder back from the picker. If the Open button won't do anything, tap \"Use BioLog's own folder\" below to back up inside BioLog instead — you can read those backups from the Files app.")
                showAlert = true
            }
        }
        #endif
    }

    #if os(iOS)
    // #52: picker-free fallback. Back up inside NOOP's own Files-visible folder (On My iPhone → NOOP →
    // Backups). No folder picker, no security-scoped bookmark — works even where the picker won't select.
    private func useNoopFolder() {
        FolderBackup.useNoopFolder()
        folderLabel = FolderBackup.folderLabel()
        alertTitle = String(localized: "Using BioLog's folder")
        alertMessage = String(localized: "Backups will be saved inside BioLog. Open the Files app → On My iPhone → BioLog → Backups to see them, or drag that folder into iCloud Drive to read it on your Mac. To use a different folder later, tap Change folder.")
        showAlert = true
    }
    #endif

    private func backupNow() {
        busy = true
        Task {
            defer { busy = false }   // any exit, incl. cancellation — see chooseFolder
            let ok = await FolderBackup.backupNow(checkpoint: { await model.repo.checkpointForBackup() })
            await MainActor.run {
                lastMs = FolderBackup.lastBackupMs
                alertTitle = ok ? String(localized: "Backed up") : String(localized: "Backup problem")
                alertMessage = ok
                    ? String(localized: "Saved a backup to your folder.")
                    : String(localized: "Backup failed - re-pick the folder and try again.")
                showAlert = true
            }
            await measureStoredData()
        }
    }

    /// Offers the folder's snapshots. With no folder, or none in it yet, goes straight to picking a file.
    private func openRestorePicker() {
        snapshots = folderLabel == nil ? [] : FolderBackup.listSnapshots()
        if snapshots.isEmpty { confirmFileRestore = true } else { showRestoreSheet = true }
    }

    private func restoreFile(allowOversize: Bool = false) {
        busy = true
        Task {
            defer { busy = false }
            switch await DataBackup.runImport(allowOversize: allowOversize) {
            case .imported:
                model.backupRestored = true
            case .failure(let message):
                report(String(localized: "Restore problem"), message)
            case .restoreTooLarge(let name, let limit):
                let cap = ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
                oversizeMessage = String(localized: "\(name) is larger than the \(cap) BioLog restores without asking. That limit guards against a malicious archive expanding to fill this \(Platform.deviceNoun) — a backup you exported yourself is not that. Restoring it needs the space the database will take. You'll be asked to choose the file again.")
                confirmOversizeRestore = true
            case .cancelled, .exported, .exportedOversize:
                break
            }
        }
    }

    private func exportCsv() {
        busy = true
        Task {
            defer { busy = false }
            switch await CsvExport.run(repo: model.repo) {
            case .cancelled:
                break
            case .exported(let url):
                report(String(localized: "CSV exported"),
                       String(localized: "Saved to \(url.lastPathComponent). The zip re-imports into BioLog (Data Sources → WHOOP History) on any Mac, iPhone, or Android device."))
            case .failure(let message):
                report(String(localized: "Export problem"), message)
            }
        }
    }

    private func report(_ title: String, _ message: String) {
        alertTitle = title
        alertMessage = message
        showAlert = true
    }

    private func runRestore(_ snap: FolderBackup.Snapshot) {
        pendingRestore = nil
        busy = true
        Task {
            defer { busy = false }   // any exit, incl. cancellation — see chooseFolder
            // The restore is synchronous file I/O; run it off the main actor so the UI stays responsive
            // for a large store, then report on the main actor.
            let result = await Task.detached(priority: .userInitiated) {
                FolderBackup.restore(snapshotNamed: snap.name)
            }.value
            await MainActor.run {
                switch result {
                case .imported:
                    model.backupRestored = true
                    return
                case .failure(let m):
                    alertTitle = String(localized: "Restore problem"); alertMessage = m
                case .restoreTooLarge(let name, let limit):
                    // #1807: recoverable, but not from here — this view restores a snapshot directly and
                    // has no confirm step to hang the override on. Point at the path that does, rather
                    // than leaving the user with a refusal and nowhere to go.
                    let cap = ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
                    alertTitle = String(localized: "Backup problem")
                    alertMessage = String(localized: "\(name) is larger than the \(cap) BioLog restores without asking. You can still restore it with Restore from a backup → Another file, which will ask you to confirm.")
                case .cancelled, .exported, .exportedOversize:
                    alertTitle = String(localized: "Restore problem"); alertMessage = String(localized: "Couldn't restore that backup.")
                }
                showAlert = true
            }
        }
    }

    // MARK: - Formatting

    private func relativeTime(_ ms: Int) -> String {
        let f = RelativeDateTimeFormatter()
        return f.localizedString(for: Date(timeIntervalSince1970: Double(ms) / 1000.0), relativeTo: Date())
    }

    private func absoluteTime(_ ms: Int) -> String {
        let f = DateFormatter()
        // #1821: localized DATE style untouched; only the hour cycle is the reader's.
        f.locale = AppClock.formattingLocale
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000.0))
    }
}

/// The "Restored" notice, on the root of the app and not on the page: a restore goes on when the page is left, and
/// until the app is reopened everything it saves goes into the file that was replaced.
struct RestoredNotice: ViewModifier {
    @EnvironmentObject private var model: AppModel

    func body(content: Content) -> some View {
        content.alert("Restored", isPresented: $model.backupRestored) {
            Button("OK", role: .cancel) {}
        } message: { Text("Fully quit and reopen BioLog to load it.") }
    }
}

/// The snapshot chooser shown before a restore (must-fix #1: pick from the folder, newest first).
/// Reports the chosen snapshot (or nil if dismissed) back to the host, which then arms the destructive
/// confirmation.
private struct RestorePickerSheet: View {
    let snapshots: [FolderBackup.Snapshot]
    let onChoose: (FolderBackup.Snapshot?) -> Void
    let onOtherFile: () -> Void

    var body: some View {
        NavigationStack {
            List(snapshots) { snap in
                Button { onChoose(snap) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            // A hand-named file whose date lookup failed has timeMs 0; show its name as the
                            // primary line rather than "1 Jan 1970". The filename subtitle then only repeats
                            // when we DO have a real date to head the row.
                            Text(primaryLabel(snap))
                                .font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                            if snap.timeMs > 0 {
                                Text(snap.name)
                                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                    }
                }
                .accessibilityLabel(accessibilityLabel(snap))
            }
            .navigationTitle("Choose a backup")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onChoose(nil) }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Another file…", action: onOtherFile)
                }
            }
        }
        // A macOS `.sheet` sizes to its content's ideal height, and a `List` inside a `NavigationStack`
        // reports a near-zero intrinsic height there — so without an explicit frame the sheet collapses
        // to just the title + Cancel and clips every row, leaving the user an empty "Choose a backup"
        // with backups that ARE in the folder (the caller only opens this sheet when the list is
        // non-empty). Give it a real size, the same way `AddDeviceWizard`/`HealthView` frame their macOS
        // sheets with a fixed size. iOS/iPadOS sheets already take a sensible height, so the frame is
        // macOS-only. A longer backup list scrolls within the List; a short one leaves trailing space. (#1093)
        #if os(macOS)
        .frame(width: 460, height: 420)
        #endif
    }

    /// The row's headline: a friendly date when we resolved one, else the filename (never the epoch date).
    private func primaryLabel(_ snap: FolderBackup.Snapshot) -> String {
        snap.timeMs > 0 ? absoluteTime(snap.timeMs) : snap.name
    }

    /// VoiceOver label: reads the resolved date when we have one, else the filename (no epoch date).
    private func accessibilityLabel(_ snap: FolderBackup.Snapshot) -> String {
        snap.timeMs > 0 ? String(localized: "Restore backup from \(absoluteTime(snap.timeMs))")
                        : String(localized: "Restore backup \(snap.name)")
    }

    private func absoluteTime(_ ms: Int) -> String {
        let f = DateFormatter()
        // #1821: localized DATE style untouched; only the hour cycle is the reader's. Second copy of
        // this helper in the file - a single-shot replace fixed only the first, which the sweep caught.
        f.locale = AppClock.formattingLocale
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000.0))
    }
}
