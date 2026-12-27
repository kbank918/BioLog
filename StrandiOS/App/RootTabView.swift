#if os(iOS)
import SwiftUI
import StrandDesign

/// The iPhone shell: Today, Sleep, +, Vitals, Trends. The + opens the quick actions, and everything else
/// is a page pushed onto the current tab, so there is always one way back.
struct RootTabView: View {
    private enum Tab: Int, CaseIterable { case today, sleep, add, vitals, trends }

    @EnvironmentObject private var liftSession: LiftSessionController
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var router: NavRouter
    @EnvironmentObject private var updateStore: UpdateStore
    @EnvironmentObject private var homeScreenQuickActions: HomeScreenQuickActionSceneDelegate
    @Environment(\.horizontalSizeClass) private var hSizeClass

    /// Home Screen quick actions stay queued until the first-run and automatic launch sheets are resolved.
    let homeScreenQuickActionsEnabled: Bool

    @State private var selected = Tab.today
    /// One path per tab, so tapping the current tab again can go back to its first page.
    @State private var paths: [Tab: NavigationPath] = [:]
    /// Goes up when the current tab is tapped on its first page: that page scrolls to the top.
    @State private var scrollTop: [Tab: Int] = [:]
    @State private var showQuickActions = false
    @State private var showUpdates = false

    /// `TabView` does not report a tap on the tab that is already open, so the binding does. The + is not
    /// a page: a tap on it opens the sheet and the selection stays.
    private var selection: Binding<Tab> {
        Binding(get: { selected }, set: { tab in
            if tab == .add {
                showQuickActions = true
            } else if tab == selected {
                Task { await repo.refresh() }
                if paths[tab, default: NavigationPath()].isEmpty {
                    scrollTop[tab, default: 0] += 1
                } else {
                    paths[tab] = NavigationPath()
                }
            } else {
                selected = tab
            }
        })
    }

    var body: some View {
        TabView(selection: selection) {
            page(.today, "Today", "square.grid.2x2") { TodayPage() }
            page(.sleep, "Sleep", "moon.fill") { SleepView() }
            StrandPalette.surfaceBase.ignoresSafeArea()
                .tabItem {
                    // On a phone the round button covers this tab, so a text would stick out under it.
                    if hSizeClass == .compact { Image(systemName: "plus").accessibilityLabel("Quick actions") }
                    else { Label("Quick actions", systemImage: "plus.circle.fill") }
                }
                .tag(Tab.add)
            page(.vitals, "Vitals", "waveform.path.ecg.rectangle.fill") { VitalsPage() }
            page(.trends, "Trends", "chart.line.uptrend.xyaxis") { TrendsView() }
        }
        .tint(StrandPalette.accent)
        .overlay { if hSizeClass == .compact { addButton } }
        .task {
            await repo.refresh()
            // Folder-backup catch-up runs on launch: a no-op unless daily backups to a folder are on and
            // the last one is more than a day old.
            let backupRepo = repo
            Task.detached(priority: .utility) {
                await FolderBackup.catchUpIfDue(checkpoint: { await backupRepo.checkpointForBackup() })
            }
        }
        .sheet(isPresented: $showQuickActions) { quickActions }
        .sheet(isPresented: $showUpdates) { UpdatesInboxView(onClose: { showUpdates = false }) }
        .onChange(of: router.requestedDestination) { _, destination in
            guard let destination else { return }
            router.requestedDestination = nil
            follow(destination)
        }
        .onChange(of: router.quickActionsRequested) { _, requested in
            guard requested else { return }
            router.quickActionsRequested = false
            showQuickActions = true
        }
        .onAppear { runHomeScreenQuickAction() }
        .onChange(of: homeScreenQuickActions.pendingAction) { _, _ in runHomeScreenQuickAction() }
        .onChange(of: homeScreenQuickActionsEnabled) { _, _ in runHomeScreenQuickAction() }
        // The running lift session stays in sight on every tab.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if liftSession.isActive {
                LiftSessionBar()
                    .padding(.horizontal, 14)
                    .padding(.bottom, NoopMetrics.tabBarClearance)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: liftSession.isActive)
        .sheet(isPresented: $liftSession.isPresented) { LiftSessionView {} }
    }

    private func page<V: View>(_ tab: Tab, _ title: LocalizedStringKey, _ icon: String,
                               @ViewBuilder _ root: () -> V) -> some View {
        NavigationStack(path: Binding(get: { paths[tab, default: NavigationPath()] }, set: { paths[tab] = $0 })) {
            root()
                .background(StrandPalette.surfaceBase.ignoresSafeArea())
                .toolbar(.hidden, for: .navigationBar)
                .tabRouteDestinations()
        }
        .environment(\.scrollToTopSignal, scrollTop[tab, default: 0])
        .tabItem { Label(title, systemImage: icon) }
        .tag(tab)
    }

    /// Drawn over the empty middle item of the bar, a little higher than the bar itself.
    private var addButton: some View {
        VStack {
            Spacer()
            Button { showQuickActions = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(StrandPalette.goldDeepText)
                    .frame(width: 58, height: 58)
                    .background(Circle().fill(StrandPalette.accent))
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 6)
            // The bar's own item already says "Quick actions".
            .accessibilityHidden(true)
        }
        .ignoresSafeArea(.keyboard)
    }

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Quick actions").strandOverline().padding(.bottom, 8).padding(.leading, 12)
            quickAction("Live HR", "heart") { open(.live) }
            quickAction("Start workout", "dumbbell.fill") { open(.workouts) }
            quickAction("Log journal", "pencil") { open(.journal) }
            quickAction("Add a health reading", "waveform.path.ecg.rectangle.fill") { open(.labBook) }
            quickAction("More", "ellipsis") { open(.more) }
            if updateStore.unreadCount > 0 {
                quickAction("Updates", "bell.fill", badge: updateStore.unreadCount) { showUpdates = true }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
        .presentationDetents([.height(updateStore.unreadCount > 0 ? 400 : 348)])
        .presentationDragIndicator(.visible)
    }

    private func quickAction(_ title: LocalizedStringKey, _ icon: String, badge: Int = 0,
                             action: @escaping () -> Void) -> some View {
        Button {
            showQuickActions = false
            // The next page or sheet has to wait until this sheet is gone.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: action)
        } label: {
            HStack(spacing: 16) {
                Image(systemName: icon).font(.system(size: 20)).foregroundStyle(StrandPalette.accent).frame(width: 28)
                Text(title).font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: 8)
                if badge > 0 {
                    Text(verbatim: badge > 99 ? "99+" : "\(badge)").font(StrandFont.captionNumber)
                        .foregroundStyle(StrandPalette.statusCritical)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func open(_ route: TabRoute) {
        paths[selected, default: NavigationPath()].append(route)
    }

    private func show(_ tab: Tab) {
        paths[tab] = NavigationPath()
        selected = tab
    }

    private func follow(_ destination: NavRouter.Destination) {
        switch destination {
        case .liveSession: show(.today)
        case .sleep: show(.sleep)
        case .vitals: show(.vitals)
        case .trends: show(.trends)
        case .activeWorkout: open(.live)
        case .journal: open(.journal)
        case .coach: open(.coach)
        case .labBook: open(.labBook)
        case .alarms: open(.alarms)
        case .devices: open(.devices)
        case .more: open(.more)
        case .insightsHub: open(.insightsHub)
        case .fusedRecord: open(.fusedRecord)
        case .rhythm: open(.rhythm)
        }
    }

    private func runHomeScreenQuickAction() {
        guard homeScreenQuickActionsEnabled, let action = homeScreenQuickActions.pendingAction else { return }
        homeScreenQuickActions.consume(action)
        showQuickActions = false
        switch action {
        case .liveHeartRate: open(.live)
        case .startWorkout: open(.workouts)
        case .logJournal: open(.journal)
        case .addReading: open(.labBook)
        }
    }
}
#endif
