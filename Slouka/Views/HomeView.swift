import SwiftUI

struct HomeView: View {
    private enum Tab: String, CaseIterable { case home = "Галоўная", decks = "Мае калоды", cards = "Карткі", dictionary = "Слоўнік" }
    private var opening = OpeningTransition()
    @State private var library: LibraryManager
    @State private var tab = Tab.home
    @State private var searching = false
    @State private var accountMenu: Tab?
    @State private var toolbarFrames = [Tab: CGRect]()
    @Environment(\.colorScheme) private var scheme
    @State private var accountDestination: AccountDestination?
    @State private var showingAccount = false
    @State private var transition: DeckOrigin?
    @State private var departingPage: UIView?
    @State private var pageStart: Date?
    @State private var direction: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedDeck = ""
    @State private var state = ActionState()

    init(api: APIClient, account: Account, cache: LibraryCache) {
        _library = State(initialValue: LibraryManager(api: api, account: account, cache: cache))
    }

    var body: some View {
        TabView(selection: Binding(get: { tab }, set: { select($0) })) {
            page(.home, symbol: "house") {
                PracticeHomeView(library: library)
            }
            page(.decks, symbol: "rectangle.stack") {
                DecksView(library: library) { deck, origin in
                    transition = origin
                    selectedDeck = deck.id
                    select(.cards)
                }
            }
            page(.cards, symbol: "rectangle.on.rectangle") {
                CardsTab(library: library, selected: Binding(get: { selectedDeck }, set: { id in
                    transition = nil
                    selectedDeck = id
                }), origin: transition)
            }
            page(.dictionary, symbol: "book") {
                DictionaryView(library: library)
            }
        }
        .task(id: pageStart) {
            guard pageStart != nil else { return }
            do {
                try await Task.sleep(for: .milliseconds(420))
                pageStart = nil
                departingPage = nil
            } catch {}
        }
        .task {
            await state.perform {
                try library.restore()
                selectedDeck = UserDefaults.standard.string(forKey: deckKey) ?? ""
                try await library.refreshDecks()
            }
        }
        .onChange(of: selectedDeck) { _, id in UserDefaults.standard.set(id, forKey: deckKey) }
        .accessibilityHidden(accountMenu != nil)
        .overlay {
            GeometryReader { host in
                let bounds = host.frame(in: .global)
                let source = (toolbarFrames[accountMenu ?? tab] ?? .zero).offsetBy(dx: -bounds.minX, dy: -bounds.minY)
                let width = min(282, max(1, bounds.width - 16))
                let left = min(max(8, source.maxX - width), max(8, bounds.width - width - 8))
                let top = max(4, source.maxY + 6)
                let origin = source.offsetBy(dx: -left, dy: -top)
                ZStack(alignment: .top) {
                    if accountMenu != nil {
                        Button { toggleMenu(nil) } label: {
                            Color.black.opacity(0.13).ignoresSafeArea().contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                        .accessibilityLabel("Закрыць меню профілю")
                        .transition(.opacity)
                        AccountMenu(account: library.account, manager: AccountManager(api: library.api)) { destination in
                            accountDestination = destination
                            showingAccount = true
                        }
                        .frame(width: width)
                        .modifier(ProfileSurface())
                        .transition(reduceMotion || source.isEmpty ? .opacity :
                            .modifier(active: MenuOrigin(source: origin, progress: 0),
                                      identity: MenuOrigin(source: origin, progress: 1)))
                        .offset(x: left + width / 2 - bounds.width / 2, y: top)
                        .accessibilityAddTraits(.isModal)
                        .accessibilityAction(.escape) { toggleMenu(nil) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .allowsHitTesting(accountMenu != nil)
        }
        .adaptiveSheet(isPresented: $searching) {
            NavigationStack {
                DictionaryView(library: library, initialDeck: tab == .cards ? selectedDeck : "")
                    .navigationTitle("Слоўнік")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Гатова") { searching = false } } }
            }
            .openedFrom("search." + tab.rawValue, in: opening.match)
        }
        .adaptiveSheet(isPresented: $showingAccount, onDismiss: {
            accountDestination = nil
        }) {
            NavigationStack {
                accountDestination?.screen(account: library.account, manager: AccountManager(api: library.api))
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Гатова") { showingAccount = false } } }
            }
            .openedFrom("account." + tab.rawValue, in: opening.match)
        }
    }

    private func toggleMenu(_ page: Tab?) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.32)) { accountMenu = page }
    }

    private func select(_ next: Tab) {
        guard tab != next else { return }
        direction = Tab.allCases.prefix(while: { $0 != next }).contains(tab) ? 1 : -1
        if next != .cards { transition = nil }
        departingPage = reduceMotion || (next == .cards && transition != nil) ? nil : opening.match.sources.snapshot(for: "page." + tab.rawValue)
        pageStart = .now
        tab = next
    }

    private var deckKey: String { "cardsDeck.\(library.account.id)" }

    private func page<Content: View>(_ page: Tab, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            VStack(spacing: 0) {
                if state.busy && library.decks.isEmpty { ProgressView().padding() }
                if let error = state.error {
                    HStack {
                        Text(error).font(.footnote)
                        Spacer()
                        Button("Паўтарыць") { Task { await state.perform { try await library.refreshDecks() } } }
                    }.padding().background(.thinMaterial)
                }
                content()
            }
            .openingMarker("page." + page.rawValue, in: opening.match)
            .modifier(PageArrival(start: tab == page && !(page == .cards && transition != nil) ? pageStart : nil, direction: direction, reduceMotion: reduceMotion, departing: tab == page ? departingPage : nil))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scrollContentBackground(.hidden)
            .environment(\.libraryRowColor, scheme == .light ? Color(uiColor: .secondarySystemBackground) : nil)
            .background(Color(uiColor: scheme == .light ? .systemBackground : .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(page.rawValue)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 0) {
                        if page != .dictionary {
                            Button { searching = true } label: {
                                Image(systemName: "magnifyingglass").frame(minWidth: 44, minHeight: 44)
                            }
                            .accessibilityLabel("Пошук слоў")
                            .opensScreen("search." + page.rawValue, in: opening.match)
                        }
                        Button { toggleMenu(page) } label: {
                            Image(systemName: "person.crop.circle").frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("Уліковы запіс")
                    }
                    .buttonStyle(.plain)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rect in
                        if !rect.isEmpty { toolbarFrames[page] = rect }
                    }
                    .opensScreen("account." + page.rawValue, in: opening.match)
                }
            }
        }
        .tabItem { Label(page.rawValue, systemImage: symbol) }
        .tag(page)
    }
}

// Map the menu bounds to the actual toolbar capsule for both insertion and removal.
private struct MenuOrigin: GeometryEffect {
    let source: CGRect
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard size.width > 0, size.height > 0 else { return ProjectionTransform(CGAffineTransform.identity) }
        let remaining = 1 - progress
        return ProjectionTransform(CGAffineTransform(
            a: progress + remaining * source.width / size.width, b: 0,
            c: 0, d: progress + remaining * source.height / size.height,
            tx: remaining * source.minX, ty: remaining * source.minY))
    }
}

private struct ProfileSurface: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
                .shadow(color: .black.opacity(0.15), radius: 14, y: 4)
        }
        #else
        content.background(.regularMaterial, in: shape)
            .shadow(color: .black.opacity(0.15), radius: 14, y: 4)
        #endif
    }
}
