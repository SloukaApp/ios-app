import SwiftUI

struct DictionaryView: View {
    var opening = OpeningTransition()
    @State private var articleSource = ""
    let library: LibraryManager
    let initialDeck: String
    @State private var search: SearchManager
    @State private var editor: CardEditor?

    init(library: LibraryManager, initialDeck: String = "") {
        self.library = library
        self.initialDeck = initialDeck
        _search = State(initialValue: SearchManager(library: library))
    }

    var body: some View {
        ScrollViewReader { proxy in
            results
                .coordinateSpace(name: "results")
                .onAppear {
                    search.resume()
                    if let article = search.visibleArticle { proxy.scrollTo(article, anchor: .top) }
                }
        }
        .searchable(text: $search.input, placement: .navigationBarDrawer(displayMode: .always), prompt: "Пошук слоў")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .onSubmit(of: .search) { search.submit() }
        .adaptiveSheet(item: $search.selection) { selection in
            WordDetailView(selection: selection, search: search, deck: preferredDeck)
                .openedFrom(selection.sourceID, in: opening.match)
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
                Text(prompt).foregroundStyle(.secondary).font(.subheadline)
            } else if search.mode == .synonyms && !search.words.isEmpty {
                Text("Абярыце слова, каб паглядзець яго сінонімы.").foregroundStyle(.secondary).font(.subheadline)
            }
            if !search.suggestions.isEmpty {
                Section(search.isEmpty ? "Дакладных супадзенняў няма. Магчыма, вы мелі на ўвазе" : "Іншыя варыянты") {
                    ForEach(search.suggestions, id: \.self) { suggestion in
                        Button(suggestion) {
                            search.input = suggestion
                            search.submit()
                        }
                    }
                }
            }
            ForEach(search.words) { word in
                WordRow(word: word, opening: opening.match) { add in
                    search.selection = WordSelection(word: word, synonymsFirst: search.mode == .synonyms, add: add)
                }
                .trackScrollPosition(word.id.uuidString, search: search)
            }
            ForEach(search.translations) { article in
                TranslationRow(article: article, opening: opening.match) {
                    articleSource = article.id
                    editor = CardEditor(deck: preferredDeck, translation: article)
                }
                .trackScrollPosition(article.id, search: search)
            }
            if let message = search.message { Text(message).foregroundStyle(.secondary) }
            if search.busy { ProgressView().accessibilityLabel("Пошук") }
            else if search.next != nil {
                Button(search.failed ? "Паўтарыць" : "Загрузіць яшчэ") { search.load() }
            } else if search.isEmpty && search.suggestions.isEmpty && !search.input.trimmed.isEmpty && search.message == nil {
                Text("Па запыце «\(search.input.trimmed)» нічога не знойдзена. Праверце напісанне або ўвядзіце іншае слова.").foregroundStyle(.secondary)
            }
        }
        .contentMargins(.top, 12, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
    }

    private var prompt: String {
        switch search.mode {
        case .search: "Увядзіце беларускае слова або яго форму, каб знайсці тлумачэнні і дадаць слова ў калоду."
        case .translate: "Увядзіце рускае слова для перакладу на беларускую мову."
        case .synonyms: "Увядзіце беларускае слова і абярыце яго са спіса, каб убачыць сінонімы."
        }
    }

    private var preferredDeck: String {
        if library.decks.contains(where: { $0.id == initialDeck }) { return initialDeck }
        if let last = UserDefaults.standard.string(forKey: "lastAddedDeck.\(library.account.id)"),
           library.decks.contains(where: { $0.id == last }) { return last }
        return library.decks.count == 1 ? library.decks[0].id : ""
    }
}

private extension View {
    @MainActor func trackScrollPosition(_ id: String, search: SearchManager) -> some View {
        self.id(id).onGeometryChange(for: Bool.self) { proxy in
            let frame = proxy.frame(in: .named("results"))
            return frame.minY <= 16 && frame.maxY > 16
        } action: { atTop in
            if atTop { search.visibleArticle = id }
        }
    }
}

private struct WordRow: View {
    let word: WordSummary
    let opening: OpeningMatch
    let select: (Bool) -> Void

    var body: some View {
        HStack(alignment: .top) {
            Button { select(false) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(word.title).font(.system(.title2, design: .serif, weight: .semibold))
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                    if let part = Grammar.part(word.partOfSpeech) { Text(part).font(.subheadline).italic() }
                    ForEach(Array(word.matches.enumerated()), id: \.offset) { _, match in
                        if match.kind != .lemma || match.spelling != word.lemma || match.tag != nil || match.features?.isEmpty == false {
                            ReadingLabel(reading: match)
                        }
                    }
                    if let preview = word.preview?.nonblank { Text(preview).lineLimit(3) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opensScreen(word.id.uuidString, in: opening)
            Button("Дадаць у калоду", systemImage: "plus.circle") { select(true) }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .accessibilityHint(word.title)
                .opensScreen("add/" + word.id.uuidString, in: opening)
        }.padding(.vertical, 6)
    }
}

private struct TranslationRow: View {
    let article: TranslationEntry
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
            if !article.alternativeWords.isEmpty {
                Text(article.alternativeWords.joined(separator: ", ")).font(.subheadline)
            }
            let definitions = article.translations.filter { $0.text.nonblank != nil }
            ForEach(Array(definitions.prefix(expanded ? definitions.count : 2).enumerated()), id: \.offset) { offset, definition in
                Text("\(definition.number ?? (offset + 1)). \(definition.text)")
                ForEach(Array(definition.examples.enumerated()), id: \.offset) { _, example in
                    Text(example).font(.callout).italic().foregroundStyle(.secondary)
                }
            }
            if definitions.count > 2 {
                Button(expanded ? "Згарнуць" : "Паказаць яшчэ \(definitions.count - 2)") {
                    withAnimation(.easeInOut(duration: reduceMotion ? 0.12 : 0.28)) { expanded.toggle() }
                }.buttonStyle(.borderless)
            }
            ForEach(Array(article.phrases.enumerated()), id: \.offset) { _, phrase in
                Text(phrase).font(.callout)
            }
            Text(article.source.dictionaryName).font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 6)
    }
}
