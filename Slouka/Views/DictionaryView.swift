import SwiftUI

struct DictionaryView: View {
    private var opening = OpeningTransition()
    @State private var articleSource = ""
    let library: LibraryManager
    var initialDeck = ""
    @State private var input = ""
    @State private var search = SearchManager()
    @State private var editor: CardEditor?

    var body: some View {
        LibraryList {
            if input.trimmed.isEmpty {
                ContentUnavailableView("Пошук слоў", systemImage: "book", description: Text("Увядзіце беларускае слова, каб знайсці яго тлумачэнне і дадаць у калоду."))
            }
            ForEach(search.items) { article in
                ArticleRow(article: article, opening: opening.match) {
                    articleSource = article.id
                    editor = CardEditor(deck: preferredDeck, article: article)
                }
            }
            if let message = search.message { Text(message).foregroundStyle(.secondary) }
            if search.busy { ProgressView().accessibilityLabel("Пошук") }
            else if search.nextPage != nil {
                Button(search.failed ? "Паўтарыць" : "Загрузіць яшчэ") { search.load(library) }
            } else if search.items.isEmpty && !input.trimmed.isEmpty && search.message == nil {
                Text("Па запыце «\(input.trimmed)» нічога не знойдзена. Праверце напісанне або ўвядзіце іншае слова.").foregroundStyle(.secondary)
            }
        }
        .searchable(text: $input, placement: .navigationBarDrawer(displayMode: .always), prompt: "Пошук слоў")
        .onChange(of: input) { _, value in search.search(value, submit: false, library: library) }
        .onSubmit(of: .search) { search.search(input, submit: true, library: library) }
        .adaptiveSheet(item: $editor) { CardEditorView(editor: $0, library: library).openedFrom(articleSource, in: opening.match) }
    }

    private var preferredDeck: String {
        if library.decks.contains(where: { $0.id == initialDeck }) { return initialDeck }
        if let last = UserDefaults.standard.string(forKey: "lastAddedDeck.\(library.account.id)"),
           library.decks.contains(where: { $0.id == last }) { return last }
        return library.decks.count == 1 ? library.decks[0].id : ""
    }
}

private struct ArticleRow: View {
    let article: Article
    let opening: OpeningMatch
    let add: () -> Void
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(article.title).font(.system(.title2, design: .serif, weight: .semibold))
                Spacer()
                Button("Дадаць у калоду", systemImage: "plus.circle", action: add).labelStyle(.iconOnly).buttonStyle(.borderless)
                    .opensScreen(article.id, in: opening)
            }
            if let grammar = article.displayGrammar { Text(grammar).font(.subheadline).italic() }
            let definitions = article.definitions.filter { $0.text.nonblank != nil }
            ForEach(Array(definitions.prefix(expanded ? definitions.count : 2).enumerated()), id: \.offset) { offset, definition in
                Text("\(offset + 1). \(definition.text)")
                ForEach(Array(definition.examples.enumerated()), id: \.offset) { _, example in
                    Text(example.text).font(.callout).italic().foregroundStyle(.secondary)
                }
            }
            if definitions.count > 2 {
                Button(expanded ? "Згарнуць" : "Паказаць яшчэ \(definitions.count - 2)") {
                    withAnimation(.easeInOut(duration: reduceMotion ? 0.12 : 0.28)) { expanded.toggle() }
                }.buttonStyle(.borderless)
            }
            Text(article.source.dictionaryName).font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 6)
    }
}
