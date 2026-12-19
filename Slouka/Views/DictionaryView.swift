import SwiftUI

struct DictionaryView: View {
    var opening = OpeningTransition()
    @State private var articleSource = ""
    let library: LibraryManager
    var initialDeck = ""
    @State private var mode = DictionaryMode.search
    @State private var input = ""
    @FocusState private var focused: Bool
    @State private var search = SearchManager()
    @State private var editor: CardEditor?

    var body: some View {
        LibraryList {
            Picker("Від пошуку", selection: $mode) {
                ForEach(DictionaryMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            if input.trimmed.isEmpty {
                Text(mode == .translate ? "Увядзіце рускае слова для перакладу на беларускую мову." : "Увядзіце беларускае слова, каб знайсці яго ў слоўніку і дадаць у калоду.")
                    .foregroundStyle(.secondary).font(.subheadline)
            }
            if !search.suggestions.isEmpty {
                Section("Магчыма, вы мелі на ўвазе") {
                    ForEach(search.suggestions, id: \.self) { suggestion in
                        Button(suggestion) { input = suggestion }
                    }
                }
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
        .contentMargins(.top, 12, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Пошук слоў", text: $input)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused).submitLabel(.search)
                    .onSubmit { search.search(input, submit: true, mode: mode, library: library) }
                if !input.isEmpty {
                    Button { input = ""; focused = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width: 36, height: 44)
                    }.accessibilityLabel("Ачысціць пошук")
                }
            }
            .padding(.horizontal, 18).frame(minHeight: 48)
            .arcGlass(radius: 24).padding(.horizontal, 16).padding(.vertical, 6)
        }
        .onAppear { focused = true }
        .onChange(of: input) { _, value in search.search(value, submit: false, mode: mode, library: library) }
        .onChange(of: mode) { _, value in search.search(input, submit: true, mode: value, library: library) }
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
