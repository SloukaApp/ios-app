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
                            Text("\(counts.total) cards · \(counts.due) due").font(.subheadline).foregroundStyle(.secondary)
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
                ContentUnavailableView("No decks yet", systemImage: "rectangle.stack", description: Text("Create a deck to start collecting words."))
                    .allowsHitTesting(false)
            }
        }
        .refreshable { await state.perform { try await library.refreshDecks() } }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("New deck", systemImage: "plus") { editor(nil) }
                    .opensScreen("new", in: opening.match)
            }
        }
        .adaptiveSheet(isPresented: $editing) {
            NavigationStack {
                Form {
                    TextField("Deck name", text: $name)
                    ActionFeedback(state: state)
                }
                .navigationTitle(edit == nil ? "New deck" : "Edit deck")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = false } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { await save() } } }
                }
                .disabled(state.busy)
            }.openedFrom(edit.map { "deck." + $0.id } ?? "new", in: opening.match)
                .presentationDetents([.medium, .large]).interactiveDismissDisabled(state.busy)
        }
        .alert("Delete deck?", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { deck in
            Button("Delete", role: .destructive) { Task { await state.perform { try await library.deleteDeck(deck) } } }
            Button("Cancel", role: .cancel) {}
        } message: { deck in Text("“\(deck.name)” and all its cards will be permanently deleted.") }
    }

    @ViewBuilder private func actions(_ deck: Deck) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) { deletion = deck }
        Button("Rename", systemImage: "pencil") { editor(deck) }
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
                throw Message("Enter a deck name with 1 to 100 characters.")
            }
            try await library.saveDeck(name, existing: edit)
            editing = false
        }
    }
}
