import SwiftUI

struct CardEditorView: View {
    @Bindable var editor: CardEditor
    let library: LibraryManager
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var rowAnimation: Animation? { reduced ? nil : .smooth(duration: 0.32) }
    @Environment(\.dismiss) private var dismiss
    @State private var state = ActionState()
    private var editing: Bool { editor.original != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Deck") {
                        Menu {
                            Section("Choose a deck") {
                                ForEach(library.decks) { deck in
                                    Button { editor.deck = deck.id } label: {
                                        if editor.deck == deck.id { Label(deck.name, systemImage: "checkmark") }
                                        else { Text(deck.name) }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(library.decks.first { $0.id == editor.deck }?.name ?? "Choose a deck")
                                Image(systemName: "chevron.up.chevron.down").font(.caption)
                            }
                        }
                        .disabled(editing || library.decks.isEmpty)
                    }
                    if library.decks.isEmpty { Text("Create a deck before adding a card.").foregroundStyle(.secondary) }
                    TextField("Word", text: $editor.word).disabled(editing)
                }
                ForEach($editor.meanings) { $meaning in
                    Section {
                        TextField("Definition", text: $meaning.definition, axis: .vertical)
                        TextField("Dictionary (optional)", text: Binding(get: { meaning.dictionaryName ?? "" }, set: { meaning.dictionaryName = $0 }))
                            .disabled(editing)
                        ForEach($meaning.examples) { $example in
                            HStack {
                                TextField("Example", text: $example.text, axis: .vertical)
                                Button("Remove example", systemImage: "minus.circle", role: .destructive) {
                                    withAnimation(rowAnimation) { meaning.examples.removeAll { $0.id == example.id } }
                                }.labelStyle(.iconOnly).buttonStyle(.borderless)
                            }
                        }
                        if !editing {
                            Button("Add example", systemImage: "plus") { withAnimation(rowAnimation) { meaning.examples.append(Example(id: UUID().uuidString, text: "")) } }
                            if editor.meanings.count > 1 {
                                Button("Remove meaning", role: .destructive) { withAnimation(rowAnimation) { editor.meanings.removeAll { $0.id == meaning.id } } }
                            }
                        }
                    } header: { Text("Meaning \((editor.meanings.firstIndex { $0.id == meaning.id } ?? 0) + 1)") }
                }
                if !editing { Button("Add meaning", systemImage: "plus") { withAnimation(rowAnimation) { editor.meanings.append(CardEditor.blankMeaning()) } } }
                Section("Private note") { TextField("Optional", text: $editor.note, axis: .vertical) }
                ActionFeedback(state: state)
            }
            .navigationTitle(editing ? "Edit card" : "Add card")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            await state.perform {
                                let before = editor.original
                                do {
                                    try await editor.save(using: library)
                                } catch {
                                    if before == nil, editor.original != nil {
                                        throw Message("The card was added. Retry to finish saving its changes.")
                                    }
                                    if editor.original != before {
                                        throw Message("Some changes were saved. Retry to save the remaining changes.")
                                    }
                                    throw error
                                }
                                UserDefaults.standard.set(editor.deck, forKey: "lastAddedDeck.\(library.account.id)")
                                dismiss()
                            }
                        }
                    }.disabled(editor.deck.isEmpty)
                }
            }
            .disabled(state.busy)
            .interactiveDismissDisabled(state.busy)
        }
    }
}
