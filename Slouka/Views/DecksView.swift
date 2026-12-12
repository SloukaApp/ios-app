import SwiftUI

struct DecksView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var opening = OpeningTransition()
    let library: LibraryManager
    let open: (Deck, DeckOrigin) -> Void
    @State private var name = ""
    @State private var edit: Deck?
    @State private var editing = false
    @State private var deletion: Deck?
    @State private var state = ActionState()

    var body: some View {
        LibraryList {
            ForEach(library.decks) { deck in
                DeckButton(action: { open(deck, $0) }) {
                    HStack(spacing: 14) {
                        Image(systemName: "rectangle.stack.fill").font(.title2).foregroundStyle(Color.accentColor)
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
                .contextMenu { actions(deck) }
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
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Новая калода", systemImage: "plus") { editor(nil) }
                    .opensScreen("new", in: opening.match)
            }
        }
        .adaptiveSheet(isPresented: $editing) {
            NavigationStack {
                Form {
                    TextField("Назва калоды", text: $name)
                    ActionFeedback(state: state)
                }
                .navigationTitle(edit == nil ? "Новая калода" : "Змяніць назву калоды")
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
        Button("Змяніць назву", systemImage: "pencil") { editor(deck) }
    }

    private func editor(_ deck: Deck?) {
        state.error = nil
        edit = deck
        name = deck?.name ?? ""
        editing = true
    }

    private func save() async {
        await state.perform {
            guard name.trimmed.nonblank != nil, name.trimmed.unicodeScalars.count <= 100, !name.contains("\0") else {
                throw Message("Назва калоды мусіць змяшчаць ад 1 да 100 знакаў.")
            }
            try await library.saveDeck(name, existing: edit)
            editing = false
        }
    }
}
