import SwiftUI

struct SharedDeckView: View {
    let library: LibraryManager
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var name = ""
    @State private var preview: SharedDeck?
    @State private var state = ActionState()

    var body: some View {
        NavigationStack {
            Form {
                if let preview {
                    Section("Захаваць прыватную копію") {
                        TextField("Назва калоды", text: $name)
                        Button("Скапіяваць у мае калоды") {
                            Task {
                                await state.perform {
                                    try await library.clone(preview, name: name)
                                    dismiss()
                                }
                            }
                        }
                        .disabled(name.trimmed.isEmpty || name.trimmed.unicodeScalars.count > 100)
                    }
                    ActionFeedback(state: state)
                    Section("Картак: \(preview.cards?.count ?? 0)") {
                        ForEach(preview.cards ?? []) { card in
                            SharedCardRow(library: library, deck: preview, card: card)
                        }
                    }
                } else {
                    TextField("Спасылка на калоду", text: $input)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Адкрыць калоду") {
                        Task {
                            await state.perform {
                                let deck = try await library.previewDeck(input)
                                name = deck.name
                                preview = deck
                            }
                        }
                    }.disabled(input.trimmed.isEmpty)
                    ActionFeedback(state: state)
                }
            }
            .navigationTitle(preview?.name ?? "Калода па спасылцы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыць") { dismiss() } }
            }
            .disabled(state.busy)
        }
        .interactiveDismissDisabled(state.busy)
    }
}

private struct SharedCardRow: View {
    let library: LibraryManager
    let deck: SharedDeck
    let card: SharedCard
    @State private var expanded = false
    @State private var detail: SharedCard?
    @State private var state = ActionState()

    var body: some View {
        DisclosureGroup(card.word, isExpanded: $expanded) {
            ActionFeedback(state: state)
            ForEach(detail?.meanings ?? []) { meaning in
                VStack(alignment: .leading, spacing: 6) {
                    Text(meaning.definition)
                    ForEach(meaning.examples) { Text($0.text).italic() }
                    if let source = meaning.dictionaryName { Text(source).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        .task(id: expanded) {
            if expanded && detail == nil {
                await state.perform { detail = try await library.sharedCard(card, in: deck) }
            }
        }
    }
}
