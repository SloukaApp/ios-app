import SwiftUI

struct HomeView: View {
    @State private var library: LibraryManager
    @State private var onboarding: OnboardingManager
    @State private var dashboard = ActivityDashboard()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("flameMode") private var flame = "dynamic"
    @AppStorage("flameTransitions") private var flameTransitions = true
    @State private var tab = HomeTab.home
    @State private var search: SearchManager
    @State private var searching = false
    @State private var accountMenu = false
    @State private var accountDestination: AccountDestination?
    @State private var returningToDecks = false
    @State private var selectedDeck = ""
    @State private var state = ActionState()

    init(api: APIClient, account: Account, cache: LibraryCache) {
        let library = LibraryManager(api: api, account: account, cache: cache)
        _library = State(initialValue: library)
        _search = State(initialValue: SearchManager(library: library))
        _onboarding = State(initialValue: OnboardingManager(api: api, account: account))
    }

    private var deckKey: String { "cardsDeck.\(library.account.id)" }
    private var manager: AccountManager { AccountManager(api: library.api) }

    private func presentationAnimation(opening: Bool) -> Animation {
        if reduceMotion { return .easeOut(duration: 0.12) }
        return opening ? .smooth(duration: 0.26) : .easeOut(duration: 0.18)
    }

    var body: some View {
        NavigationStack {
            home
                .navigationTitle(tab.title)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(item: $accountDestination) { destination in
                    destination.screen(account: library.account, manager: manager)
                        .toolbar(.visible, for: .navigationBar)
                        .navigationBarTitleDisplayMode(.inline)
                        .environment(\.replayOnboarding, {
                            accountDestination = nil
                            select(.home)
                            onboarding.replay()
                        })
                }
        }
        .task {
            await state.perform {
                try library.restore()
                selectedDeck = UserDefaults.standard.string(forKey: deckKey) ?? ""
                try await library.refreshDecks()
            }
        }
        .onChange(of: selectedDeck) { _, id in UserDefaults.standard.set(id, forKey: deckKey) }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            let account = library.account
            guard let profile = try? await manager.profile(account), !Task.isCancelled else { return }
            if let cached = library.activity.cachedSummary, cached.timezone != (profile.timezone ?? "UTC") {
                resetActivity()
            }
            await onboarding.resume(profile)
            await manager.syncReminder(profile, account: account)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { dashboard.revision += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: .profileTimezoneChanged)) { event in
            if event.object as? UUID == library.account.sessionId { resetActivity() }
        }
        .task(id: dashboard.revision) { await dashboard.refresh(library) }
        .onChange(of: dashboard.showingCalendar) { _, visible in
            if visible { dashboard.revision += 1 }
        }
        .onChange(of: searching) { _, visible in
            if !visible { finishSearch() }
        }
        .sheet(isPresented: $dashboard.showingCalendar) {
            if let summary = dashboard.summary, let current = ActivityMonth(today: summary.today) {
                ActivityDetails(library: library, summary: summary, current: current)
            }
        }
    }

    private func resetActivity() {
        library.activity.invalidate(timezoneChanged: true)
        dashboard.summary = nil
        dashboard.revision += 1
    }

    private var home: some View {
        VStack(spacing: 0) {
            header
                .offset(y: searching && !reduceMotion ? 16 : 0)
                .animation(.easeInOut(duration: 0.22), value: searching)
            homeContent
                .accessibilityHidden(accountMenu)
                .overlay(alignment: .topTrailing) { profileMenu }
        }
        .ignoresSafeArea(.keyboard)
        .background {
            ArcTheme.paper.ignoresSafeArea()
            ArcTheme.gradient.opacity(0.045).ignoresSafeArea()
        }
        .allowsHitTesting(!searching)
        .accessibilityHidden(searching)
        .overlayPreferenceValue(SearchOrigin.self) { source in
            if let source {
                SearchPanel(search: search, presented: $searching, source: source) {
                    if onboarding.step == .dictionary { prompt(.dictionary) }
                    DictionaryView(search: search, initialDeck: tab == .cards ? selectedDeck : "")
                }
                .opacity(accountMenu ? 0.90 : 1)
            }
        }
    }

    private var homeContent: some View {
        VStack(spacing: 0) {
            if tab != .cards, let step = onboarding.step, step != .dictionary {
                prompt(step)
            }
            if state.busy && library.decks.isEmpty { ProgressView().padding() }
            if let error = state.error {
                HStack {
                    Text(error).font(.footnote)
                    Spacer()
                    Button("Паўтарыць") { Task { await state.perform { try await library.refreshDecks() } } }
                }.padding().background(.thinMaterial)
            }
            pages
            HomeNavigation(tab: tab, search: { searching = true }, select: { select($0) })
        }
    }

    private func finishSearch() {
        guard onboarding.step == .dictionary else { return }
        onboarding.visit(.practice)
        select(.home)
    }

    private var profileMenu: some View {
        ZStack(alignment: .topTrailing) {
            if accountMenu {
                Button { accountMenu = false } label: {
                    Color.black.opacity(0.10).ignoresSafeArea(edges: .bottom).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Закрыць меню профілю")
                .keyboardShortcut(.cancelAction)
                .transition(.opacity)
                ViewThatFits(in: .vertical) {
                    menuContent
                    ScrollView { menuContent }
                }
                .frame(maxWidth: 288)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
                .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .topTrailing)
                    .combined(with: .offset(y: -6)).combined(with: .opacity))
                .padding(.trailing, 16)
                .padding(.top, 4)
                .zIndex(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .animation(presentationAnimation(opening: accountMenu), value: accountMenu)
        .allowsHitTesting(accountMenu)
        .accessibilityHidden(!accountMenu)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { accountMenu = false }
    }

    private var menuContent: some View {
        AccountMenu(account: library.account, manager: manager) { destination in
            accountMenu = false
            accountDestination = destination
        }
    }

    private var header: some View {
        HStack {
            if tab == .cards && returningToDecks {
                Button { accountMenu = false; select(.decks) } label: {
                    Image(systemName: "chevron.backward").frame(width: 44, height: 44)
                }.accessibilityLabel("Назад да калод")
            } else {
                Button {
                    accountMenu = false
                    if dashboard.summary == nil { dashboard.revision += 1 }
                    else { dashboard.showingCalendar = true }
                } label: {
                    HStack(spacing: 4) {
                        FlameView(mode: dashboard.summary?.activeToday == true ? flame : "off",
                                  transitions: flameTransitions, reduceMotion: reduceMotion)
                        Text(dashboard.summary.map { String($0.currentStreak) } ?? "–")
                            .monospacedDigit().fontWeight(.semibold)
                    }.frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(dashboard.summary?.streakTitle ?? "Абнавіць актыўнасць")
                .accessibilityHint("Адкрыць каляндар")
            }
            Spacer()
            Button { accountMenu.toggle() } label: {
                Image(systemName: "person.fill").font(.body.weight(.medium))
                    .foregroundStyle(ArcTheme.ink).frame(width: 34, height: 34)
                    .background(ArcTheme.gradient, in: Circle())
                    .scaleEffect(accountMenu && !reduceMotion ? 0.92 : 1)
                    .animation(presentationAnimation(opening: accountMenu), value: accountMenu)
                    .frame(width: 44, height: 44).contentShape(Circle())
            }
            .accessibilityLabel("Уліковы запіс")
        }
        .buttonStyle(HomeButtonStyle())
        .overlay {
            Text(tab.title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.16), value: tab)
                .padding(.horizontal, 76).accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
    }

    private var pages: some View {
        ZStack {
            page(.home) {
                PracticeHomeView(library: library, dashboard: dashboard) { select(.decks) }
            }
            page(.decks) {
                DecksView(library: library) { deck in
                    selectedDeck = deck.id
                    select(.cards, fromDeck: true)
                }
            }
            page(.cards) {
                CardsTab(library: library, selected: $selectedDeck, visibleTab: tab == .cards)
            }
        }
        .clipped()
        .scrollContentBackground(.hidden)
        .environment(\.libraryRowColor, ArcTheme.surface)
    }

    // Keep each list mounted so reversing a transition preserves its scroll position.
    private func page<Content: View>(_ item: HomeTab, @ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(tab == item ? 1 : 0)
            .offset(x: reduceMotion || tab == item ? 0 : item.rawValue < tab.rawValue ? -34 : 34)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: tab)
            .allowsHitTesting(tab == item)
            .accessibilityHidden(tab != item)
    }

    private func select(_ next: HomeTab, fromDeck: Bool = false) {
        guard tab != next else { return }
        returningToDecks = fromDeck
        if next == .home { onboarding.visit(.practice) }
        if next == .decks { onboarding.visit(.decks) }
        tab = next
    }

    private func prompt(_ step: OnboardingManager.Step) -> some View {
        OnboardingView(step: step, hasDecks: !library.decks.isEmpty) {
            Task {
                await onboarding.advance()
                switch onboarding.step {
                case .decks: select(.decks)
                case .dictionary: searching = true
                case .practice:
                    searching = false
                    select(.home)
                default: break
                }
            }
        } skip: {
            Task { await onboarding.finish() }
        }
    }
}
