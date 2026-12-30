import SwiftUI

struct DictionaryView: View {
    var opening = OpeningTransition()
    @State private var articleSource = ""
    @Bindable var search: SearchManager
    private var library: LibraryManager { search.library }
    var initialDeck = ""
    @State private var editor: CardEditor?

    var body: some View {
        ScrollViewReader { proxy in
            results
                .coordinateSpace(name: "results")
                .onAppear {
                    search.resume()
                    if let article = search.visibleArticle { proxy.scrollTo(article, anchor: .top) }
                }
        }
        .adaptiveSheet(item: $editor) { CardEditorView(editor: $0, library: library).openedFrom(articleSource, in: opening.match) }
    }

    private var results: some View {
        LibraryList {
            Picker("Від пошуку", selection: $search.mode) {
                ForEach(DictionaryMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.frame(in: .named("results")).maxY > 0
            } action: { visible in
                if visible { search.visibleArticle = nil }
            }
            if search.input.trimmed.isEmpty {
                Text(search.mode == .translate ? "Увядзіце рускае слова для перакладу на беларускую мову." : "Увядзіце беларускае слова, каб знайсці яго ў слоўніку і дадаць у калоду.")
                    .foregroundStyle(.secondary).font(.subheadline)
            }
            if !search.suggestions.isEmpty {
                Section("Магчыма, вы мелі на ўвазе") {
                    ForEach(search.suggestions, id: \.self) { suggestion in
                        Button(suggestion) { search.input = suggestion }
                    }
                }
            }
            ForEach(search.items) { article in
                ArticleRow(article: article, opening: opening.match) {
                    articleSource = article.id
                    editor = CardEditor(deck: preferredDeck, article: article)
                }
                .onGeometryChange(for: Bool.self) { proxy in
                    let frame = proxy.frame(in: .named("results"))
                    return frame.minY <= 16 && frame.maxY > 16
                } action: { atTop in
                    if atTop { search.visibleArticle = article.id }
                }
            }
            if let message = search.message { Text(message).foregroundStyle(.secondary) }
            if search.busy { ProgressView().accessibilityLabel("Пошук") }
            else if search.nextPage != nil {
                Button(search.failed ? "Паўтарыць" : "Загрузіць яшчэ") { search.load() }
            } else if search.items.isEmpty && !search.input.trimmed.isEmpty && search.message == nil {
                Text("Па запыце «\(search.input.trimmed)» нічога не знойдзена. Праверце напісанне або ўвядзіце іншае слова.").foregroundStyle(.secondary)
            }
        }
        .contentMargins(.top, 12, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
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
