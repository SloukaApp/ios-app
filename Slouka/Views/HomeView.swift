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
    @State private var searching = false
    @State private var accountMenu = false
    @State private var accountDestination: AccountDestination?
    @State private var returningToDecks = false
    @State private var selectedDeck = ""
    @State private var state = ActionState()

    init(api: APIClient, account: Account, cache: LibraryCache) {
        _library = State(initialValue: LibraryManager(api: api, account: account, cache: cache))
        _onboarding = State(initialValue: OnboardingManager(api: api, account: account))
    }

    private var deckKey: String { "cardsDeck.\(library.account.id)" }
    private var manager: AccountManager { AccountManager(api: library.api) }

    var body: some View {
        VStack(spacing: 0) {
            header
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
            .accessibilityHidden(accountMenu)
            .overlay(alignment: .topTrailing) { profileMenu }
        }
        .ignoresSafeArea(.keyboard)
        .accessibilityHidden(searching || accountDestination != nil)
        .allowsHitTesting(!searching && accountDestination == nil)
        .overlay {
            if searching {
                searchScreen.transition(.opacity)
            } else if let destination = accountDestination {
                accountScreen(destination).transition(.opacity)
            }
        }
        .background {
            ArcTheme.paper.ignoresSafeArea()
            ArcTheme.gradient.opacity(0.045).ignoresSafeArea()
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

    // Search and account navigation can be reopened without waiting on UIKit dismissal callbacks.
    private var searchScreen: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if onboarding.step == .dictionary { prompt(.dictionary) }
                DictionaryView(library: library, initialDeck: tab == .cards ? selectedDeck : "")
            }
            .navigationTitle("Слоўнік").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Гатова") {
                        searching = false
                        if onboarding.step == .dictionary {
                            onboarding.visit(.practice)
                            select(.home)
                        }
                    }.keyboardShortcut(.cancelAction)
                }
            }
        }
    }

    private func accountScreen(_ destination: AccountDestination) -> some View {
        NavigationStack {
            destination.screen(account: library.account, manager: manager)
                .environment(\.replayOnboarding, {
                    accountDestination = nil
                    select(.home)
                    onboarding.replay()
                })
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Гатова") { accountDestination = nil }.keyboardShortcut(.cancelAction)
                    }
                }
        }
    }

    @ViewBuilder private var profileMenu: some View {
        if accountMenu {
            ZStack(alignment: .topTrailing) {
                Button { toggleMenu() } label: {
                    Color.black.opacity(0.10).ignoresSafeArea(edges: .bottom).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Закрыць меню профілю")
                .keyboardShortcut(.cancelAction)
                ViewThatFits(in: .vertical) {
                    menuContent
                    ScrollView { menuContent }
                }
                .frame(maxWidth: 288)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
                .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
                .padding(.trailing, 16)
                .padding(.top, 4)
            }
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { toggleMenu() }
            .transition(.opacity)
        }
    }

    private var menuContent: some View {
        AccountMenu(account: library.account, manager: manager) { destination in
            accountMenu = false
            accountDestination = destination
        }
    }

    private func toggleMenu() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.13)) { accountMenu.toggle() }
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
            Button { toggleMenu() } label: {
                Image(systemName: "person.fill").font(.body.weight(.medium))
                    .foregroundStyle(ArcTheme.ink).frame(width: 34, height: 34)
                    .background(ArcTheme.gradient, in: Circle())
                    .frame(width: 44, height: 44).contentShape(Circle())
            }
            .accessibilityLabel("Уліковы запіс")
        }
        .buttonStyle(.plain)
        .overlay {
            Text(tab.title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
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
