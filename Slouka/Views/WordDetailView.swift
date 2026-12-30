import SwiftUI

struct WordSelection: Identifiable {
    let word: WordSummary
    let synonymsFirst: Bool
    let add: Bool

    var id: String { (add ? "add/" : "") + word.id.uuidString }
}

private struct WordLink: Hashable {
    let id: UUID
    let title: String
}

struct WordDetailView: View {
    let selection: WordSelection
    let library: LibraryManager
    let deck: String
    @State private var quickEditor: CardEditor?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let quickEditor {
            CardEditorView(editor: quickEditor, library: library)
        } else {
            NavigationStack {
                WordScreen(library: library, deck: deck, id: selection.word.id, title: selection.word.title,
                           matches: selection.word.matches, synonymsFirst: selection.synonymsFirst,
                           addImmediately: selection.add ? { quickEditor = $0 } : nil)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Гатова") { dismiss() } }
                    }
                    .navigationDestination(for: WordLink.self) { link in
                        WordScreen(library: library, deck: deck, id: link.id, title: link.title,
                                   matches: [], synonymsFirst: selection.synonymsFirst)
                    }
            }
        }
    }
}

private struct WordScreen: View {
    let library: LibraryManager
    let deck: String
    let id: UUID
    let title: String
    let matches: [Reading]
    let synonymsFirst: Bool
    var addImmediately: ((CardEditor) -> Void)?
    @State private var detail: WordDetail?
    @State private var failure: String?
    @State private var attempt = 0
    @State private var editor: CardEditor?
    @State private var editorSource = "add"
    var opening = OpeningTransition()

    var body: some View {
        Group {
            if let detail {
                contents(detail)
            } else if let failure {
                ContentUnavailableView {
                    Label(title, systemImage: "book.closed")
                } description: {
                    Text(failure)
                } actions: {
                    Button("Паўтарыць") { attempt += 1 }
                }
            } else {
                ProgressView("Загрузка слова…")
            }
        }
        .navigationTitle(detail?.title ?? title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) {
            guard detail == nil else { return }
            failure = nil
            do {
                let word = try await library.word(id)
                try Task.checkCancellation()
                if let addImmediately {
                    addImmediately(CardEditor(deck: deck, word: word, synonyms: synonymsFirst))
                } else {
                    detail = word
                }
            } catch {
                if !Task.isCancelled { failure = error.userMessage }
            }
        }
        .adaptiveSheet(item: $editor) {
            CardEditorView(editor: $0, library: library).openedFrom(editorSource, in: opening.match)
        }
    }

    private func contents(_ word: WordDetail) -> some View {
        LibraryList {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(word.title).font(.system(.title, design: .serif, weight: .semibold))
                    if let part = Grammar.part(word.partOfSpeech) { Text(part).italic() }
                    let variants = word.spellings.filter { $0 != word.lemma }
                    if !variants.isEmpty { Text(variants.joined(separator: ", ")) }
                    ForEach(Array(matches.enumerated()), id: \.offset) { _, reading in
                        ReadingLabel(reading: reading)
                    }
                }
                .textSelection(.enabled)
                Button("Дадаць у калоду", systemImage: "plus.circle") {
                    editorSource = "add"
                    editor = CardEditor(deck: deck, word: word)
                }
                .opensScreen("add", in: opening.match)
            }
            if synonymsFirst { synonyms(word) }
            senses(word)
            if !synonymsFirst { synonyms(word) }
            if !word.forms.isEmpty {
                Section {
                    DisclosureGroup("Словаформы (\(word.forms.count))") {
                        ForEach(Array(word.forms.enumerated()), id: \.offset) { _, form in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(form.spelling).font(.headline)
                                if let grammar = Grammar.describe(form.features, tag: form.tag) {
                                    Text(grammar).font(.subheadline).foregroundStyle(.secondary)
                                }
                                let variant = [form.variant.nonblank, form.kind?.nonblank].compactMap { $0 }
                                if !variant.isEmpty { Text("Варыянт \(variant.joined(separator: " · "))").font(.caption) }
                            }
                        }
                    }
                }
            }
            ForEach(Array(word.sources.enumerated()), id: \.offset) { _, source in
                Section("Крыніца") { SourceRow(source: source) }
            }
        }
    }

    @ViewBuilder private func senses(_ word: WordDetail) -> some View {
        if word.senses.allSatisfy({ $0.definitions.isEmpty }) {
            Section("Значэнні") {
                Text("Для гэтага слова няма тлумачэнняў. Можна дадаць сваё ў картку.")
                    .foregroundStyle(.secondary)
            }
        } else {
            ForEach(word.senses, id: \.number) { sense in
                Section("Значэнне \(sense.number)") {
                    ForEach(Array(sense.definitions.enumerated()), id: \.offset) { _, definition in
                        DefinitionRow(definition: definition,
                                      attribution: word.attribution(source: definition.source, locator: definition.locator))
                    }
                }
            }
        }
    }

    @ViewBuilder private func synonyms(_ word: WordDetail) -> some View {
        if word.synonyms.isEmpty {
            Section("Сінонімы") {
                Text("Для гэтага слова сінонімаў не знойдзена.").foregroundStyle(.secondary)
            }
        } else {
            ForEach(Array(word.synonyms.enumerated()), id: \.offset) { index, group in
                Section {
                    ForEach(Array(group.members.enumerated()), id: \.offset) { _, member in
                        if let target = member.wordId, target != word.id {
                            NavigationLink(member.title, value: WordLink(id: target, title: member.spelling))
                        } else {
                            Text(member.title)
                        }
                    }
                } header: {
                    Text("Сінонімы · \(index + 1)")
                } footer: {
                    Text(word.attribution(source: group.source, locator: group.locator))
                }
            }
            Button("Дадаць сінонімы ў калоду", systemImage: "plus.circle") {
                editorSource = "synonyms"
                editor = CardEditor(deck: deck, word: word, synonyms: true)
            }
            .opensScreen("synonyms", in: opening.match)
        }
    }
}

struct ReadingLabel: View {
    let reading: Reading

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(reading.kind.title) · \(reading.spelling)").font(.subheadline)
            if let grammar = Grammar.describe(reading.features, tag: reading.tag) {
                Text(grammar).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

private struct DefinitionRow: View {
    let definition: WordDetail.Definition
    let attribution: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !definition.labels.isEmpty {
                Text(definition.labels.joined(separator: ", ")).font(.subheadline).italic()
            }
            Text(definition.text)
            ForEach(Array(definition.notes.enumerated()), id: \.offset) { _, note in
                Text(note).font(.callout)
            }
            ForEach(Array(definition.examples.enumerated()), id: \.offset) { _, example in
                Text(example.fullText).font(.callout).italic().foregroundStyle(.secondary)
            }
            Text(attribution).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .textSelection(.enabled)
    }
}

private struct SourceRow: View {
    let source: WordDetail.Source

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text([source.lemma, source.homonym?.nonblank].compactMap { $0 }.joined(separator: " ")).font(.headline)
            if let part = Grammar.part(source.partOfSpeech) { Text(part).font(.subheadline).italic() }
            if let grammar = source.grammar?.nonblank { Text(grammar).italic() }
            if let features = Grammar.describe(source.features, tag: source.tag) {
                Text(features).font(.subheadline)
            }
            if !source.labels.isEmpty { Text(source.labels.joined(separator: ", ")).font(.subheadline) }
            ForEach(Array(source.phrases.enumerated()), id: \.offset) { _, phrase in
                Text(phrase).italic()
            }
            if !source.related.isEmpty { Text("Звязаныя словы · \(source.related.joined(separator: ", "))") }
            Text(source.attribution).font(.caption).foregroundStyle(.secondary)
        }
        .textSelection(.enabled)
    }
}
