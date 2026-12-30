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
                    LabeledContent("Калода") {
                        Menu {
                            Section("Абярыце калоду") {
                                ForEach(library.decks) { deck in
                                    Button { editor.deck = deck.id } label: {
                                        if editor.deck == deck.id { Label(deck.name, systemImage: "checkmark") }
                                        else { Text(deck.name) }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(library.decks.first { $0.id == editor.deck }?.name ?? "Абярыце калоду")
                                Image(systemName: "chevron.up.chevron.down").font(.caption)
                            }
                        }
                        .disabled(editing || library.decks.isEmpty)
                    }
                    if library.decks.isEmpty { Text("Перш чым дадаць картку, стварыце калоду.").foregroundStyle(.secondary) }
                    TextField("Слова", text: $editor.word).disabled(editing)
                }
                ForEach($editor.meanings) { $meaning in
                    Section {
                        TextField("Тлумачэнне", text: $meaning.definition, axis: .vertical)
                        TextField("Слоўнік (неабавязкова)", text: Binding(get: { meaning.dictionaryName ?? "" }, set: { meaning.dictionaryName = $0 }))
                            .disabled(editing)
                        ForEach($meaning.examples) { $example in
                            HStack {
                                TextField("Прыклад", text: $example.text, axis: .vertical)
                                Button("Выдаліць прыклад", systemImage: "minus.circle", role: .destructive) {
                                    withAnimation(rowAnimation) { meaning.examples.removeAll { $0.id == example.id } }
                                }.labelStyle(.iconOnly).buttonStyle(.borderless)
                            }
                        }
                        if !editing {
                            Button("Дадаць прыклад", systemImage: "plus") { withAnimation(rowAnimation) { meaning.examples.append(Example(id: UUID().uuidString, text: "")) } }
                            if editor.meanings.count > 1 {
                                Button("Выдаліць значэнне", role: .destructive) { withAnimation(rowAnimation) { editor.meanings.removeAll { $0.id == meaning.id } } }
                            }
                        }
                    } header: { Text("Значэнне \((editor.meanings.firstIndex { $0.id == meaning.id } ?? 0) + 1)") }
                }
                if !editing { Button("Дадаць значэнне", systemImage: "plus") { withAnimation(rowAnimation) { editor.meanings.append(CardEditor.blankMeaning()) } } }
                Section("Асабістая нататка") { TextField("Неабавязкова", text: $editor.note, axis: .vertical) }
                ActionFeedback(state: state)
            }
            .navigationTitle(editing ? "Змяніць картку" : "Дадаць картку")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Скасаваць") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Захаваць") {
                        Task {
                            await state.perform {
                                let before = editor.original
                                do {
                                    try await editor.save(using: library)
                                } catch {
                                    if before == nil, editor.original != nil {
                                        throw Message("Картка дададзена. Паспрабуйце яшчэ раз, каб захаваць усе змены.")
                                    }
                                    if editor.original != before {
                                        throw Message("Частка змен захавана. Паспрабуйце яшчэ раз, каб захаваць астатнія.")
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
