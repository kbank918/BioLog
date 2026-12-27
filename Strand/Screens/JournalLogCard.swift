import SwiftUI
import StrandDesign
import WhoopStore

/// The journal's questions for one day: Yes/No, or a number. It opens with the questions answered Yes most
/// often; the rest are one tap away. Tapping the chosen answer again clears it. Answers are kept apart from
/// imported ones, so another import cannot overwrite them, and a renamed question keeps its history.
struct JournalLogCard: View {
    @EnvironmentObject var repo: Repository
    /// The journal catalog is single-user state owned here (UserDefaults-backed), so hosting the card
    /// needs no app-level injection.
    @StateObject private var catalog = JournalCatalogStore()

    let importedQuestions: [String]
    /// The days each question was answered Yes.
    let yesDays: [String: Set<String>]
    let answers: [String: Bool]
    let numericAnswers: [String: Double]
    /// Yesterday's answers that today does not have yet.
    let fromYesterday: [JournalEntry]
    @Binding var dayOffset: Int
    let onChanged: () -> Void

    @State private var showAll = false
    @FocusState private var focused: String?
    @State private var customDraft = ""
    @State private var customIsNumeric = false
    @State private var customGroup: JournalGroup = .other
    /// Edit mode: swaps the answer controls for rename/group/convert/remove and reveals hidden items.
    @State private var editing = false
    /// Collapsed groups (persisted per group).
    @AppStorage("journal.collapsedGroups") private var collapsedGroupsRaw = ""
    /// The item being renamed (drives the rename sheet).
    @State private var renaming: JournalCatalogItem?
    @State private var renameDraft = ""

    private var dayKey: String {
        Repository.localDayKey(
            Calendar.current.date(byAdding: .day, value: -dayOffset, to: Date()) ?? Date())
    }

    private var collapsedGroups: Set<String> {
        Set(collapsedGroupsRaw.split(separator: ",").map(String.init))
    }

    private func toggleCollapsed(_ group: JournalGroup) {
        var set = collapsedGroups
        if set.contains(group.rawValue) { set.remove(group.rawValue) } else { set.insert(group.rawValue) }
        collapsedGroupsRaw = set.sorted().joined(separator: ",")
    }

    var body: some View {
        let items = catalog.resolvedItems(imported: importedQuestions, includeHidden: editing)
        let since = Repository.localDayKey(Calendar.current.date(byAdding: .day, value: -90, to: Date()) ?? Date())
        let short = JournalCatalogStore.shortList(items, yesDays: yesDays, answered: Set(answers.keys), since: since)
        let known = Set(items.map(\.canonical))
        let copyable = fromYesterday.filter { known.contains($0.question) }
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            HStack {
                TitleWithInfo(editing ? "Edit questions" : "Questions", info: info, font: StrandFont.title2)
                Spacer()
                chip(editing ? "Done" : "Edit", selected: editing) { editing.toggle() }
            }
            if !editing { dayChips }
            NoopCard {
                VStack(alignment: .leading, spacing: 10) {
                    if !editing, !copyable.isEmpty {
                        chip("Use yesterday's answers", selected: false) {
                            Task { await repo.saveJournal(copyable); onChanged() }
                        }
                    }
                    ForEach(JournalGroup.displayOrder, id: \.self) { group in
                        groupBlock(group, (editing || showAll ? items : short).filter { $0.group == group }
                            .sorted { ($0.sortIndex, $0.display) < ($1.sortIndex, $1.display) })
                    }
                    if !editing, short.count < items.count {
                        chip(showAll ? "Show fewer" : "Show all \(items.count) questions", selected: false) {
                            showAll.toggle()
                        }
                    }
                    Divider().overlay(StrandPalette.hairline)
                    addRow
                }
            }
        }
        .keyboardDoneToolbar($focused)
        .sheet(item: $renaming) { item in renameSheet(item) }
    }

    private var info: String {
        if editing {
            return String(localized: "Rename, regroup, or remove an item to tidy your list. Renaming keeps the original question behind the scenes, so a WHOOP import still lines up. Custom items are deleted; built-in ones are hidden and can be restored below.")
        }
        return dayOffset == -1
            ? String(localized: "Logging ahead for tomorrow: today's activities inform tomorrow's recovery, just as yesterday's are reflected in today's. Tomorrow's answers line up with tomorrow's morning.")
            : String(localized: "Answers are about the night and day leading into this morning, the same attribution a WHOOP export uses, so logged and imported days line up.")
    }

    private var dayChips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Self.journalDayOffsets, id: \.self) { offset in
                        chip(journalDayLabel(offset), selected: dayOffset == offset) {
                            dayOffset = offset
                            onChanged()
                        }
                        .id(offset)
                    }
                }
                .padding(.horizontal, 1)
            }
            // The row is laid out one turn after it appears.
            .onAppear { DispatchQueue.main.async { proxy.scrollTo(dayOffset, anchor: .center) } }
            .onChangeCompat(of: dayOffset) { _ in proxy.scrollTo(dayOffset, anchor: .center) }
        }
    }

    @ViewBuilder private func groupBlock(_ group: JournalGroup, _ items: [JournalCatalogItem]) -> some View {
        if !items.isEmpty || editing {
            let collapsed = collapsedGroups.contains(group.rawValue)
            VStack(alignment: .leading, spacing: 0) {
                Button { toggleCollapsed(group) } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: group.title.uppercased()).font(StrandFont.overline).tracking(StrandFont.overlineTracking)
                        Text(verbatim: "\(items.count)").font(StrandFont.caption)
                        Spacer()
                        Image(systemName: collapsed ? "chevron.right" : "chevron.down").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(StrandPalette.textTertiary)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(group.title), \(items.count) items, \(collapsed ? "collapsed" : "expanded")")
                if !collapsed { ForEach(items) { item in itemRow(item) } }
            }
        }
    }

    // MARK: - Item row

    @ViewBuilder private func itemRow(_ item: JournalCatalogItem) -> some View {
        HStack {
            Text(verbatim: item.display)   // display = rename ?? translated starter ?? canonical; already resolved
                .font(StrandFont.body)
                .foregroundStyle(item.hidden ? StrandPalette.textTertiary : StrandPalette.textPrimary)
            Spacer()
            if editing {
                editControls(item)
            } else if item.kind.isNumeric {
                numericField(item)
            } else {
                answerPill("Yes", q: item.canonical, value: true)
                answerPill("No", q: item.canonical, value: false)
            }
        }
    }

    private func numericField(_ item: JournalCatalogItem) -> some View {
        let current = numericAnswers[item.canonical]
        return HStack(spacing: 2) {
            stepperButton("minus", q: item.canonical, current: current)
            NumericLogField(value: current, key: item.canonical, focused: $focused) { commitNumeric(item.canonical, value: $0) }
                .id("\(dayKey) \(item.canonical)")
                .frame(width: 64)
            if let unit = item.kind.unitLabel, !unit.isEmpty {
                Text(verbatim: unit).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            }
            stepperButton("plus", q: item.canonical, current: current)
            if current != nil {
                Button {
                    let day = dayKey
                    Task { await repo.clearJournalAnswer(day: day, question: item.canonical); onChanged() }
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(StrandPalette.textTertiary)
                        .frame(width: 32, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear \(item.display)")
            }
        }
    }

    private func stepperButton(_ symbol: String, q: String, current: Double?) -> some View {
        Button {
            let base = current ?? 0
            let next = max(0, symbol == "plus" ? base + 1 : base - 1)
            commitNumeric(q, value: next)
        } label: {
            Image(systemName: "\(symbol).circle")
                .font(StrandFont.title2)
                .foregroundStyle(StrandPalette.textSecondary)
                .frame(width: 36, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(symbol == "plus" ? "Increase" : "Decrease")
    }

    private func commitNumeric(_ q: String, value: Double) {
        let day = dayKey
        Task {
            await repo.saveJournalNumeric(day: day, question: q, value: value)
            onChanged()
        }
    }

    // MARK: - Edit-mode controls

    private func editControls(_ item: JournalCatalogItem) -> some View {
        HStack(spacing: 10) {
            if item.hidden {
                chip("Restore", selected: false) { catalog.restore(item.canonical) }
            } else {
                Menu {
                    Button("Rename…") { startRename(item) }
                    Menu("Group") {
                        ForEach(JournalGroup.displayOrder, id: \.self) { g in
                            Button(g.title) { catalog.setGroup(item.canonical, to: g) }
                        }
                    }
                    if item.kind.isNumeric {
                        Button("Change to Yes/No") { catalog.setKind(item.canonical, to: .bool) }
                    } else {
                        Button("Change to Number") { catalog.setKind(item.canonical, to: .numeric(unitLabel: nil)) }
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Edit \(item.display)")

                removeButton(item)
            }
        }
    }

    /// Edit-mode control: delete a custom question / hide a built-in one. Tinted red to read as removal.
    private func removeButton(_ item: JournalCatalogItem) -> some View {
        Button { catalog.remove(item.canonical) } label: {
            Image(systemName: "minus.circle.fill")
                .font(StrandFont.body)
                .foregroundStyle(StrandPalette.statusCritical)
        }
        .buttonStyle(.plain)
        .help(item.custom ? "Delete this custom item" : "Hide this item")
        .accessibilityLabel(item.custom ? "Delete \(item.display)" : "Hide \(item.display)")
    }

    // MARK: - Rename sheet

    private func startRename(_ item: JournalCatalogItem) {
        renameDraft = item.displayName ?? item.canonical
        renaming = item
    }

    private func renameSheet(_ item: JournalCatalogItem) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            Text("Rename item").font(StrandFont.headline)
            TextField("Display name", text: $renameDraft)
                .textFieldStyle(.roundedBorder)
            Text("History stays under the original question so WHOOP imports still line up.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Cancel") { renaming = nil }
                    .buttonStyle(.bordered)
                Spacer()
                Button("Save") {
                    catalog.rename(item.canonical, to: renameDraft)
                    renaming = nil
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(NoopMetrics.space4)
        .frame(minWidth: 320)
    }

    private var addRow: some View {
        let draft = customDraft.trimmingCharacters(in: .whitespaces)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Add a custom item…", text: $customDraft)
                    .textFieldStyle(.plain)
                    .font(StrandFont.body)
                    .focused($focused, equals: Self.addField)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(StrandPalette.hairline, lineWidth: 1))
                chip(customIsNumeric ? "Number" : "Yes/No", selected: customIsNumeric) { customIsNumeric.toggle() }
                chip("Add", selected: !draft.isEmpty) {
                    catalog.addCustom(draft, kind: customIsNumeric ? .numeric(unitLabel: nil) : .bool, group: customGroup)
                    customDraft = ""
                    focused = nil
                }
                .disabled(draft.isEmpty)
            }
            Picker("Group", selection: $customGroup) {
                ForEach(JournalGroup.displayOrder, id: \.self) { g in
                    Text(g.title).tag(g)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .accessibilityLabel("New item group")
        }
    }

    /// The focus name of the field for a new question; the number fields use their question.
    private static let addField = " add"

    /// The bounded day-picker range (#656): Tomorrow (-1) plus today and the 6 prior days, chronological
    /// oldest → newest left-to-right. Bounded on purpose — journal answers feed the correlation engine, so
    /// unbounded backfill of stale days would distort it (matches WHOOP's limited retroactive window).
    private static let journalDayOffsets: [Int] = Array((-1...6).reversed())

    /// Short pill label for a day-picker offset (daysBack; -1 = Tomorrow). "%lld days ago" is a String
    /// Catalog key, so 2–6 stay localized just like the twin "%lld nights ago" (#527/#656).
    private func journalDayLabel(_ offset: Int) -> LocalizedStringKey {
        switch offset {
        case -1: return "Tomorrow"
        case 0: return "Today"
        case 1: return "Yesterday"
        default: return "\(offset) days ago"
        }
    }

    private func answerPill(_ label: LocalizedStringKey, q: String, value: Bool) -> some View {
        let selected = answers[q] == value
        return chip(label, selected: selected) {
            Task {
                // Tri-state: re-tapping the filled chip clears the answer (natural-key delete,
                // scoped to "noop-journal", imported rows can never be removed this way).
                if selected {
                    await repo.clearJournalAnswer(day: dayKey, question: q)
                } else {
                    await repo.saveJournalAnswer(day: dayKey, question: q, answeredYes: value)
                }
                onChanged()
            }
        }
    }

    private func chip(_ label: LocalizedStringKey, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(StrandFont.caption)
                .foregroundStyle(selected ? StrandPalette.goldDeepText : StrandPalette.textSecondary)
                .padding(.horizontal, 16)
                .frame(minHeight: 36)
                .background(selected ? StrandPalette.accent : StrandPalette.surfaceInset, in: Capsule())
                .overlay(Capsule().stroke(selected ? StrandPalette.accent : StrandPalette.hairline, lineWidth: 1))
                .fixedSize()
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A number that is saved while it is typed, since a number pad has no return key. The field keeps what the
/// user types: the saved value only replaces it once they have left it.
private struct NumericLogField: View {
    let value: Double?
    let key: String
    let focused: FocusState<String?>.Binding
    let onCommit: (Double) -> Void

    @State private var text = ""
    private var isFocused: Bool { focused.wrappedValue == key }

    var body: some View {
        TextField("—", text: $text)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.center)
            .font(StrandFont.number(15))
            .focused(focused, equals: key)
            .onAppear { show() }
            .onChangeCompat(of: value) { _ in if !isFocused { show() } }
            .onChangeCompat(of: isFocused) { if !$0 { show() } }
            .onChangeCompat(of: text) { typed in
                guard isFocused, let v = Double(typed.replacingOccurrences(of: ",", with: ".")), v.isFinite,
                      v >= 0, v != value else { return }
                onCommit(v)
            }
        #if os(iOS)
            .keyboardType(.decimalPad)
        #endif
    }

    private func show() {
        text = value.map { $0 == $0.rounded() ? String(format: "%.0f", $0) : String(format: "%.1f", $0) } ?? ""
    }
}
