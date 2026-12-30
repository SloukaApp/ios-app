import Foundation
import Observation

@MainActor @Observable
final class CardEditor: Identifiable {
    var deck: String
    var word: String
    var meanings: [Meaning]
    var note: String
    private(set) var original: Card?
    private var createdNeedsCaching = false

    init(deck: String, card: Card? = nil, article: Article? = nil) {
        self.deck = deck
        original = card
        word = card?.word ?? article?.word ?? ""
        note = card?.note ?? ""
        if let existing = card?.meanings { meanings = existing }
        else {
            meanings = article?.definitions.filter { $0.text.nonblank != nil }.map { definition in
                Meaning(id: UUID().uuidString, definition: definition.text, dictionaryName: article?.source.dictionaryName,
                        examples: definition.examples.filter { $0.text.nonblank != nil }.map { Example(id: UUID().uuidString, text: $0.text) })
            } ?? []
            if meanings.isEmpty { meanings.append(Self.blankMeaning()) }
        }
    }

    static func blankMeaning() -> Meaning {
        Meaning(id: UUID().uuidString, definition: "", dictionaryName: nil, examples: [])
    }

    func save(using library: LibraryManager) async throws {
        guard !deck.isEmpty else { throw Message("Спачатку абярыце калоду.") }
        guard !word.trimmed.isEmpty, word.trimmed.unicodeScalars.count <= 512, !word.contains("\0") else {
            throw Message("Слова мусіць змяшчаць ад 1 да 512 знакаў.")
        }
        guard !meanings.isEmpty, meanings.allSatisfy({ $0.definition.nonblank != nil && !$0.definition.contains("\0") }) else {
            throw Message("Дадайце тлумачэнне для кожнага значэння.")
        }
        guard meanings.allSatisfy({ $0.examples.allSatisfy { $0.text.nonblank != nil && !$0.text.contains("\0") } }) else {
            throw Message("Запоўніце або выдаліце пустыя прыклады.")
        }
        guard !note.contains("\0"), !meanings.contains(where: { $0.dictionaryName?.contains("\0") == true }) else {
            throw Message("Выдаліце недапушчальны знак з нататкі або назвы слоўніка.")
        }
        if original == nil {
            let body = NewCard(word: word.trimmed, meanings: meanings.map {
                NewMeaning(definition: $0.definition, dictionaryName: $0.dictionaryName?.nonblank, examples: $0.examples.map(\.text))
            })
            let created = try await library.createCard(body, deck: deck)
            original = created
            createdNeedsCaching = true
            meanings = created.meanings ?? []
            word = created.word
        }
        guard var saved = original, var stored = saved.meanings else { throw URLError(.cannotParseResponse) }
        if createdNeedsCaching {
            try library.record(saved, deck: deck, created: true)
            createdNeedsCaching = false
        }
        let path = "decks/\(deck)/cards/\(saved.id)"
        func commit() throws {
            saved.meanings = stored
            original = saved
            try library.record(saved, deck: deck)
        }
        for desired in meanings {
            guard let i = stored.firstIndex(where: { $0.id == desired.id }) else { continue }
            let meaningPath = "\(path)/meanings/\(desired.id)"
            if stored[i].definition != desired.definition {
                let response: Meaning = try await library.api.request("PATCH", meaningPath, owner: library.account.sessionId,
                    body: APIClient.body(["definition": desired.definition]))
                stored[i] = response
                try commit()
            }
            for old in stored[i].examples {
                let examplePath = "\(meaningPath)/examples/\(old.id)"
                if let edit = desired.examples.first(where: { $0.id == old.id }) {
                    if edit.text == old.text { continue }
                    let response: Example = try await library.api.request("PATCH", examplePath, owner: library.account.sessionId,
                        body: APIClient.body(["text": edit.text]))
                    if let j = stored[i].examples.firstIndex(where: { $0.id == old.id }) { stored[i].examples[j] = response }
                } else {
                    try await library.delete(examplePath)
                    stored[i].examples.removeAll { $0.id == old.id }
                }
                try commit()
            }
        }
        if note.nonblank != saved.note?.nonblank {
            // A cleared note must be an explicit JSON null.
            struct NoteResponse: Decodable { let note: String? }
            let body = try APIClient.body(["note": note.nonblank])
            let response: NoteResponse = try await library.api.request("PATCH", path + "/note", owner: library.account.sessionId, body: body)
            saved.note = response.note
            try commit()
        }
        try library.record(saved, deck: deck)
    }
}
