import SwiftUI

/// The app after sign-in: the four tabs, and the pages that open on top of them.
public struct RootView: View {
    @Bindable var store: AppStore
    @State private var keyboardShown = false
    /// Grows when an open tab is tapped again; the screen scrolls to its top.
    @State private var topRequests: [AppStore.Tab: Int] = [:]
    /// Tabs opened so far: each keeps its scroll position while another one shows.
    @State private var visited: Set<AppStore.Tab> = []

    public init(store: AppStore) { self.store = store }

    public var body: some View {
        NavigationStack(path: $store.path) {
            ZStack(alignment: .bottom) {
                Tone.background.ignoresSafeArea()
                ForEach(AppStore.Tab.allCases, id: \.self) { tab in
                    if tab == store.tab || visited.contains(tab) {
                        screen(tab)
                            .opacity(tab == store.tab ? 1 : 0)
                            .allowsHitTesting(tab == store.tab)
                            .accessibilityHidden(tab != store.tab)
                    }
                }
                if !keyboardShown {
                    ZStack(alignment: .bottom) {
                        BottomFade(height: Metric.tabBarHeight + Metric.tabBarBottom)
                        FloatingTabBar(selection: $store.tab, badge: store.badge) {
                            topRequests[$0, default: 0] += 1
                            // A second tap on Settings searches it (S213).
                            if $0 == .settings { store.path.append(.preferences(.search)) }
                        }
                    }
                    .ignoresSafeArea(edges: .bottom)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: AppStore.Route.self) { route in
                switch route {
                // A notification can put another chat in the same place: the page must not keep the one before.
                case .chat(let ref): ChatScreen(store: store, ref: ref).id(ref)
                case .account(let page): SignInDestination(store: store, route: page)
                case .pairing(let page): PairingDestination(store: store, route: page)
                case .computers(let page): ComputersDestination(store: store, route: page)
                case .transcript(let page): TranscriptDestination(store: store, route: page)
                case .monos(let page): MonosDestination(store: store, route: page)
                case .chief(let page): ChiefDestination(store: store, route: page)
                case .approvals(let page): ApprovalsDestination(store: store, route: page).id(page)
                case .sessions(let page): SessionsDestination(store: store, route: page)
                case .vault(let page): VaultDestination(store: store, route: page)
                case .files(let page): FilesDestination(store: store, route: page)
                case .changes(let page): ChangesDestination(store: store, route: page)
                case .terminal(let page): TerminalDestination(store: store, route: page)
                case .cloud(let page): CloudDestination(store: store, route: page)
                case .computerSettings(let page): ComputerSettingsDestination(store: store, route: page)
                case .preferences(let page): PreferencesDestination(store: store, route: page)
                case .upcoming(let title): UpcomingScreen(title: title)
                case .unavailable(let title, let reason):
                    Page(title: title) { EmptyState(icon: .info, title: "Not available here", message: reason).frame(maxWidth: .infinity).padding(.top, 83) }
                }
            }
        }
        .bottomSheet(item: $store.sessionSheet, height: \.height) { sheet in SessionSheetView(store: store, sheet: sheet) }
        .bottomSheet(item: $store.monoSheet, height: \.height) { sheet in MonoSheetView(store: store, sheet: sheet) }
        .cloudSheets(store)
        .bottomSheet(isPresented: $store.showsControlRequest, height: 560) { ControlRequestSheet(store: store) }
        .bottomSheet(item: Binding(get: { store.vault.sheet }, set: { store.vault.sheet = $0 }), height: { store.vaultSheetHeight($0) }) { sheet in VaultSheetView(store: store, sheet: sheet) }
        .bottomSheet(item: Binding(get: { store.account.sheet }, set: { store.account.sheet = $0 }), height: AccountSheetView.height) { sheet in AccountSheetView(store: store, sheet: sheet) }
        .toast($store.toast, bottom: store.toastInset, succeeded: store.succeeded, mark: store.toastMark)
        .overlay(alignment: .bottom) { ChangeNotice(changes: store.changes).padding(.bottom, store.toastInset + (store.toast == nil ? 0 : 56)) }
        // After the sheets, which take it from here.
        .environment(store.changes)
        .coversWhenInactive { store.showsVault }
        .environment(\.linkCopied) { store.toast = "Link copied" }
        .preferredColorScheme(.dark)
        .tint(Tone.accent)
        .task { await store.backend?.refresh() }
        .task(id: [store.canAskForControl, store.controlAsk == .waiting]) { await store.followControlAsk() }
        .onChange(of: store.tab, initial: true) { visited.insert(store.tab) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardShown = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardShown = false }
    }

    @ViewBuilder private func screen(_ tab: AppStore.Tab) -> some View {
        let top = topRequests[tab, default: 0]
        switch tab {
        case .home: HomeScreen(store: store, topRequest: top)
        case .sessions: SessionsScreen(store: store, topRequest: top)
        case .inbox: InboxScreen(store: store, topRequest: top)
        case .settings: SettingsScreen(store: store, topRequest: top)
        }
    }
}

/// The frame of a tab screen: large title, content that runs behind the header and the tab bar, pull to refresh.
struct TabScreen<Content: View>: View {
    let store: AppStore
    let title: String
    var showsHeader = true
    /// Above the title, without a header.
    var topInset: CGFloat = 15
    /// Home lists the Monos first, so its button makes one; the other tabs start a session.
    var createsMono = false
    /// The filters in `content`, shown again over the list when the header comes back further down.
    var filters: AnyView? = nil
    let topRequest: Int
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var headerScroll = HeaderScroll()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).type(.display).accessibilityAddTraits(.isHeader).id("top")
                    content
                }
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Metric.margin)
                .padding(.top, showsHeader ? Metric.headerHeight + 6 : topInset)
                .padding(.bottom, Metric.tabBarInset)
                .background { if showsHeader { ScrollReporter { [headerScroll] in headerScroll.scrolled(to: $0, range: $1, byUser: $2) } } }
            }
            .ignoresSafeArea(edges: .bottom)
            .refreshable { await store.backend?.refresh() }
            .onChange(of: topRequest) { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo("top", anchor: .bottom) } }
        }
        .overlay(alignment: .top) {
            if showsHeader {
                TabHeader(title: title, header: WorkspaceHeader(
                    computer: store.computer,
                    onSwitch: {
                        if store.computersBackend != nil { store.sessionSheet = .switchComputer } else { store.backend?.switchComputer() }
                    },
                    onSearch: { store.path.append(.computers(.search)) },
                    create: createsMono
                        ? (.add, "New Mono", !store.canAnswerNow || store.monosBackend == nil, { store.path.append(.monos(.create)) })
                        : (.compose, "New session", false, { store.path.append(.sessions(.new)) })
                ), filters: filters, scroll: headerScroll)
            } else {
                HeaderFade(tail: 0).frame(height: 8)
            }
        }
    }
}

/// What the link says when the computer cannot be reached. The rows below it are the last ones that arrived.
struct ConnectionBanner: View {
    let store: AppStore

    var body: some View {
        let name = store.computer.name
        switch store.computer.status {
        case .online, .connecting: EmptyView()
        case .reconnecting:
            Banner(icon: .refresh, title: "Reconnecting…", subtitle: store.loaded ? "Showing saved data for now." : "Waiting for \(name).", style: .warning).padding(.top, 20)
        case .offline:
            retry(.computerOff, "\(name) is offline", saved ?? "It has to be on and connected.")
        case .noRelay:
            retry(.wifiOff, "Can't reach the relay", "Check your connection, then try again.")
        }
    }

    private var saved: String? {
        guard store.loaded else { return nil }
        guard let at = store.savedAt else { return "Showing the last data it sent." }
        return "Showing data saved \(Format.ago(at, now: store.clock()))."
    }

    private func retry(_ icon: IconName, _ title: String, _ subtitle: String) -> some View {
        Button { store.wait("read/workspace") { await store.backend?.refresh() } } label: {
            Banner(icon: icon, title: title, subtitle: subtitle, style: .danger, action: "Retry")
        }
        .buttonStyle(PressableStyle())
        .padding(.top, 20)
    }
}

/// This phone can only read, what for it needs Control, and asking the computer for it.
struct ReadOnlyBanner: View {
    let store: AppStore
    /// Ends "Ask Studio Mac for Control …".
    let purpose: String
    /// Not over a sheet, which the request could not open above.
    var asks = true

    var body: some View {
        let ask = asks && store.canAskForControl
        let name = store.computer.name
        let banner = Banner(icon: .keyhole, title: "This phone can only read",
                            subtitle: ask ? store.controlWords ?? "Ask \(name) for Control \(purpose)." : "Choose Control for it on \(name) \(purpose).",
                            style: .info, action: ask ? store.controlAsk == .waiting ? "Show" : "Ask" : nil)
        if ask {
            Button { store.requestControl() } label: { banner }.buttonStyle(PressableStyle())
        } else {
            banner
        }
    }
}

/// S149: the computer is connected and sent nothing yet that Home, Sessions and the Inbox could show.
struct WorkspaceFailed: View {
    let store: AppStore
    var title = "Could not load your workspace"

    var body: some View {
        VStack(spacing: 10) {
            ReadFailure(store: store, key: "read/workspace", title: title, problem: ReadProblem("\(store.computer.name) is connected but did not answer. Try again."), top: 43, variant: .primary) {
                await store.backend?.refresh()
            }
            Button("Switch computer") {
                if store.computersBackend != nil { store.sessionSheet = .switchComputer } else { store.backend?.switchComputer() }
            }
            .buttonStyle(PillButtonStyle(variant: .ghost))
        }
    }
}

/// A page the design has and the app does not have yet.
struct UpcomingScreen: View {
    let title: String

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: title)
            Spacer()
            EmptyState(icon: .wrench, title: "Not here yet", message: "\(title) is coming in a later version. Use the web app for now.")
            Spacer()
            Spacer()
        }
        .background(Tone.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .swipeToGoBack()
    }
}
