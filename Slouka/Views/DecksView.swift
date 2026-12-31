import SwiftUI

struct DecksView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var opening = OpeningTransition()
    let library: LibraryManager
    let open: (Deck) -> Void
    @State private var name = ""
    @State private var edit: Deck?
    @State private var sharing = false
    @State private var importing = false
    @State private var editing = false
    @State private var deletion: Deck?
    @State private var state = ActionState()

    var body: some View {
        LibraryList {
            Button("Адкрыць калоду па спасылцы", systemImage: "link") { importing = true }
            ForEach(library.decks) { deck in
                Button { open(deck) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: deck.visibility == "by_link" ? "link" : "rectangle.stack.fill").font(.title2).foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(deck.name).font(.headline)
                            let counts = deck.cardCounts ?? CardCounts()
                            Text("Картак: \(counts.total) · На паўтарэнне: \(counts.due)").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }.padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .swipeActions { actions(deck) }
                .contextMenu {
                    actions(deck)
                    if deck.visibility == "by_link" {
                        ShareLink(item: library.sharedLink(for: deck)) {
                            Label("Падзяліцца калодай", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                .opensScreen("deck." + deck.id, in: opening.match)
            }
            ActionFeedback(state: state)
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: library.decks.map(\.id))
        .overlay {
            if library.decks.isEmpty && state.error == nil {
                ContentUnavailableView("Пакуль няма калод", systemImage: "rectangle.stack", description: Text("Стварыце калоду, каб збіраць словы."))
                    .allowsHitTesting(false)
            }
        }
        .refreshable { await state.perform { try await library.refreshDecks() } }
        .contentMargins(.bottom, 72, for: .scrollContent)
        .overlay(alignment: .bottomTrailing) {
            CreateButton(title: "Новая калода", opening: opening.match) { editor(nil) }
        }
        .adaptiveSheet(isPresented: $importing) { SharedDeckView(library: library) }
        .adaptiveSheet(isPresented: $editing) {
            NavigationStack {
                Form {
                    TextField("Назва калоды", text: $name)
                    if let edit, edit.visibility != "public" {
                        Section {
                            Toggle("Доступ па спасылцы", isOn: $sharing)
                            if sharing && edit.visibility == "by_link" {
                                ShareLink(item: library.sharedLink(for: edit)) {
                                    Label("Падзяліцца калодай", systemImage: "square.and.arrow.up")
                                }
                            }
                        } footer: {
                            Text("Пасля захавання кожны, хто мае спасылку, зможа праглядаць і капіяваць карткі без вашых нататак.")
                        }
                    }
                    ActionFeedback(state: state)
                }
                .navigationTitle(edit == nil ? "Новая калода" : "Змяніць калоду")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Скасаваць") { editing = false } }
                    ToolbarItem(placement: .confirmationAction) { Button("Захаваць") { Task { await save() } } }
                }
                .disabled(state.busy)
            }.openedFrom(edit.map { "deck." + $0.id } ?? "new", in: opening.match)
                .presentationDetents([.medium, .large]).interactiveDismissDisabled(state.busy)
        }
        .alert("Выдаліць калоду?", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { deck in
            Button("Выдаліць", role: .destructive) { Task { await state.perform { try await library.deleteDeck(deck) } } }
            Button("Скасаваць", role: .cancel) {}
        } message: { deck in Text("Калода «\(deck.name)» і ўсе яе карткі будуць выдалены назаўсёды.") }
    }

    @ViewBuilder private func actions(_ deck: Deck) -> some View {
        Button("Выдаліць", systemImage: "trash", role: .destructive) { deletion = deck }
        Button("Змяніць калоду", systemImage: "pencil") { editor(deck) }
    }

    private func editor(_ deck: Deck?) {
        state.error = nil
        sharing = deck?.visibility == "by_link"
        edit = deck
        name = deck?.name ?? ""
        editing = true
    }

    private func save() async {
        await state.perform {
            guard name.trimmed.nonblank != nil, name.trimmed.unicodeScalars.count <= 100, !name.contains("\0") else {
                throw Message("Назва калоды мусіць змяшчаць ад 1 да 100 знакаў.")
            }
            try await library.saveDeck(name, existing: edit, shared: sharing)
            editing = false
        }
    }
}
