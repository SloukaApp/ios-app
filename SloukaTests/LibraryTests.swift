import SwiftData
import XCTest

@MainActor
final class LibraryTests: XCTestCase {
    func testDeckLifecycleAndAccountIsolation() async throws {
        let deck = #"{"id":"d","name":"Words","visibility":"private"}"#
        let renamed = deck.replacingOccurrences(of: "Words", with: "Fruit")
        let f = try Fixture([.init("GET", "decks/", 200, #"{"total":1,"items":[\#(deck)]}"#),
                             .init("POST", "decks/", 201, #"{"id":"new","name":"Second","visibility":"private"}"#),
                             .init("PATCH", "decks/d", 200, renamed), .init("DELETE", "decks/d", 204)])
        try await f.library.refreshDecks()
        try await f.library.saveDeck("Second", existing: nil)
        let first = try XCTUnwrap(f.library.decks.first { $0.id == "d" })
        try await f.library.saveDeck("Fruit", existing: first)
        let otherCache = LibraryCache(context: f.container.mainContext, accountId: "another-account")
        XCTAssertNil(try otherCache.read("decks", as: [Deck].self))
        try await f.library.deleteDeck(first)
        let restored = LibraryManager(api: f.api, account: f.account, cache: f.library.cache)
        try restored.restore()
        XCTAssertEqual(restored.decks.map(\.id), ["new"])
        await f.server.verify()
    }

    func testCreationWithNoteFailureRetriesOnlyNote() async throws {
        let f = try Fixture([.init("POST", "decks/d/cards/", 201, Fixture.card) { request in
            XCTAssertEqual(try jsonBody(request)["word"] as? String, "я́блык")
        }, .init("PATCH", "decks/d/cards/c/note", 503), .init("PATCH", "decks/d/cards/c/note", 200, #"{"note":"Remember"}"#)])
        let editor = CardEditor(deck: "d")
        editor.word = "я́блык"
        editor.meanings[0].definition = "Плод."
        editor.note = "Remember"
        do { try await editor.save(using: f.library); XCTFail("Expected a note failure") }
        catch let error as HTTPFailure { XCTAssertEqual(error.status, 503) }
        XCTAssertEqual(editor.original?.id, "c")
        try await editor.save(using: f.library)
        XCTAssertEqual(try f.library.cachedCard("c", deck: "d")?.note, "Remember")
        XCTAssertEqual(f.library.cards["d"]?.count, 1)
        await f.server.verify()
    }

    func testCardDetailEditsAndDeletion() async throws {
        let updated = #"{"id":"m","definition":"Updated","dictionary_name":"Слоўнік","examples":[{"id":"e","text":"Спелы яблык."}]}"#
        let f = try Fixture([.init("GET", "decks/d/cards/", 200, #"{"total":1,"items":[\#(Fixture.card)]}"#),
                             .init("GET", "decks/d/cards/c", 200, Fixture.card),
                             .init("PATCH", "decks/d/cards/c/meanings/m", 200, updated),
                             .init("PATCH", "decks/d/cards/c/meanings/m/examples/e", 200, #"{"id":"e","text":"New"}"#),
                             .init("DELETE", "decks/d/cards/c/meanings/m/examples/e", 204),
                             .init("PATCH", "decks/d/cards/c/note", 200, #"{"note":null}"#) { request in
                                 XCTAssertTrue(try jsonBody(request)["note"] is NSNull)
                             },
                             .init("DELETE", "decks/d/cards/c", 204),
                             .init("GET", "decks/", 200, #"{"total":0,"items":[]}"#)])
        try await f.library.refreshCards(in: "d")
        var card = try await f.library.fetchCard("c", deck: "d")
        card.note = "Old note"
        let editor = CardEditor(deck: "d", card: card)
        editor.meanings[0].definition = "Updated"
        editor.meanings[0].examples[0].text = "New"
        try await editor.save(using: f.library)
        editor.meanings[0].examples = []
        editor.note = ""
        try await editor.save(using: f.library)
        XCTAssertEqual(try f.library.cachedCard("c", deck: "d")?.meanings?.first?.examples.count, 0)
        try await f.library.deleteCard(card, deck: "d")
        XCTAssertNil(try f.library.cachedCard("c", deck: "d"))
        await f.server.verify()
    }

    func testWordLookupByIDAndCardWithBothDictionarySources() async throws {
        let id = "019b0000-0000-7000-8000-000000000002"
        let card = """
        {"id":"c","word":"каса́","is_new":true,"meanings":[
        {"id":"m1","definition":"Новае тлумачэнне.","dictionary_name":"Навучальны прыклад А",
         "examples":[{"id":"e1","text":"Касу пакінулі ў хляве."}]},
        {"id":"m2","definition":"Прылада з доўгім лязом для скошвання травы.","dictionary_name":"Навучальны прыклад Б","examples":[]}],
        "note":null}
        """
        let f = try Fixture([
            .init("GET", "words", 200, try Fixture.dictionary("lookup")) { request in
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer old")
                XCTAssertEqual(try parameters(request), ["query": "каса", "limit": "20", "offset": "0"])
            },
            .init("GET", "words/\(id)", 200, try Fixture.dictionary("detail")) { request in
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer old")
                XCTAssertNil(request.url?.query)
            },
            .init("POST", "decks/chosen/cards/", 201, card) { request in
                let body = try jsonBody(request)
                XCTAssertEqual(Set(body.keys), ["word", "meanings"])
                XCTAssertEqual(body["word"] as? String, "каса́")
                let meanings = try XCTUnwrap(body["meanings"] as? [[String: Any]])
                XCTAssertEqual(meanings.map { $0["dictionary_name"] as? String }, ["Навучальны прыклад А", "Навучальны прыклад Б"])
                XCTAssertEqual(meanings.first?["definition"] as? String, "Новае тлумачэнне.")
                XCTAssertEqual(meanings.first?["examples"] as? [String], ["Касу пакінулі ў хляве."])
                XCTAssertEqual(meanings.last?["definition"] as? String, "Прылада з доўгім лязом для скошвання травы.")
            },
            .init("GET", "decks/chosen/cards/c", 200, card)
        ])
        let page = try await f.library.words("каса", offset: 0)
        XCTAssertEqual(page.items.map(\.title), ["каса́ I", "каса́ II", "ка́са"])
        XCTAssertEqual(Set(page.items.map(\.id)).count, 3)
        let selected = try XCTUnwrap(page.items.first { $0.homonym == "II" })
        XCTAssertEqual(selected.matches.map(\.kind), [.lemma, .form])
        XCTAssertEqual(selected.matches.last?.features?["noun_type"], "common")
        let word = try await f.library.word(selected.id)
        XCTAssertEqual(word.senses.count, 1)
        XCTAssertEqual(word.sources.first?.phrases, ["Вастрыць касу."])
        XCTAssertEqual(word.sources.first?.related, ["касе́ц"])
        XCTAssertEqual(word.sources.first?.grammar, "ж.")
        XCTAssertEqual(word.forms.first?.features["gender"], "feminine")
        let group = try XCTUnwrap(word.synonyms.first)
        XCTAssertEqual(group.members.first?.title, "літо́ўка абл.")
        XCTAssertNotNil(group.members.first?.wordId)
        XCTAssertEqual(group.members.last?.spelling, "каса́")
        XCTAssertNil(group.members.last?.wordId)
        let synonyms = CardEditor(deck: "chosen", word: word, synonyms: true)
        XCTAssertEqual(synonyms.meanings.map(\.definition), ["літо́ўка абл."])
        let editor = CardEditor(deck: "chosen", word: word)
        XCTAssertEqual(editor.word, "каса́")
        XCTAssertEqual(editor.meanings.first?.definition, "Ручная прылада для касьбы.")
        XCTAssertEqual(editor.meanings.count, 2)
        editor.meanings[0].definition = "Новае тлумачэнне."
        try await editor.save(using: f.library)
        let saved = try await f.library.fetchCard("c", deck: "chosen")
        XCTAssertEqual(saved.meanings, editor.meanings)
        XCTAssertEqual(try f.library.cachedCard("c", deck: "chosen"), saved)
        await f.server.verify()
    }

    func testMorphologyWithoutDefinitionsLeavesEditableCard() async throws {
        let f = try Fixture([
            .init("GET", "words", 200, try Fixture.dictionary("lookup")),
            .init("GET", "words/019b0000-0000-7000-8000-000000000003", 200, try Fixture.dictionary("detail_morphology"))
        ])
        let page = try await f.library.words("каса", offset: 0)
        let last = try XCTUnwrap(page.items.last)
        XCTAssertNil(last.preview)
        let word = try await f.library.word(last.id)
        XCTAssertTrue(word.senses.isEmpty)
        XCTAssertTrue(word.synonyms.isEmpty)
        XCTAssertEqual(word.forms.first?.spelling, "ка́са")
        let editor = CardEditor(deck: "chosen", word: word)
        XCTAssertEqual(editor.word, "ка́са")
        XCTAssertEqual(editor.meanings.map(\.definition), [""])
        XCTAssertNil(editor.meanings.first?.dictionaryName)
        await f.server.verify()
    }

    func testWordDetailErrorsAndWrongIdentifier() async throws {
        let id = UUID()
        let path = "words/" + id.uuidString.lowercased()
        let f = try Fixture([
            .init("GET", path, 404, #"{"detail":"Word not found"}"#),
            .init("GET", path, 503, #"{"detail":"Dictionary service unavailable"}"#),
            .init("GET", path, 200, try Fixture.dictionary("detail"))
        ])
        for expected in ["Слова не знойдзена", "Слоўнік часова недаступны", "Не атрымалася прачытаць адказ"] {
            do {
                _ = try await f.library.word(id)
                XCTFail("Unexpected detail")
            } catch {
                XCTAssertTrue(error.userMessage.hasPrefix(expected))
            }
        }
        await f.server.verify()
    }

    func testTranslationKeepsExamplesAndSource() async throws {
        let f = try Fixture([.init("GET", "translate", 200, try Fixture.dictionary("translate")) { request in
            XCTAssertEqual(try parameters(request), ["query": "коса", "page": "1"])
        }])
        let translation = try await f.library.translate("коса", page: 1)
        let entry = try XCTUnwrap(translation.items.first)
        XCTAssertEqual(entry.displayGrammar, "ж.")
        let editor = CardEditor(deck: "d", translation: entry)
        XCTAssertEqual(editor.meanings.first?.definition, "каса́")
        XCTAssertEqual(editor.meanings.first?.examples.first?.text, "острая коса — вострая каса")
        XCTAssertEqual(editor.meanings.first?.dictionaryName, "Руска-беларускі слоўнік")
        await f.server.verify()
    }

    func testSharedDeckPreviewAndCloneSurviveRefreshFailure() async throws {
        let id = UUID().uuidString.lowercased()
        let path = "decks/\(id)"
        let f = try Fixture([
            .init("PATCH", path, 200, #"{"id":"\#(id)","name":"Fruit","visibility":"by_link"}"#) { request in
                XCTAssertEqual(try jsonBody(request)["visibility"] as? String, "by_link")
            },
            .init("GET", path + "/shared", 200, #"{"id":"\#(id)","name":"Fruit"}"#),
            .init("GET", path + "/shared/cards/", 200, #"{"items":[{"id":"c","word":"яблык"}],"total":1}"#),
            .init("GET", path + "/shared/cards/c", 200, Fixture.card),
            .init("POST", path + "/clone", 201, #"{"id":"copy","name":"Copy","visibility":"private"}"#) { request in
                XCTAssertEqual(try jsonBody(request)["name"] as? String, "Copy")
            },
            .init("GET", "decks/", 0)
        ])
        let deck = Deck(id: id, name: "Fruit", visibility: "private")
        try await f.library.saveDeck(deck.name, existing: deck, shared: true)
        let url = f.library.sharedLink(for: deck).absoluteString
        XCTAssertEqual(url, "https://example.invalid/api/v1/\(path)/shared")
        XCTAssertThrowsError(try f.library.sharedDeckID(url.replacingOccurrences(of: "example.invalid", with: "other.example")))
        XCTAssertThrowsError(try f.library.sharedDeckID(url.replacingOccurrences(of: id, with: "bad")))
        XCTAssertThrowsError(try f.library.sharedDeckID(url + "/cards/"))
        let preview = try await f.library.previewDeck(url)
        let card = try await f.library.sharedCard(XCTUnwrap(preview.cards?.first), in: preview)
        XCTAssertEqual(card.meanings?.first?.definition, "Плод.")
        try await f.library.clone(preview, name: " Copy ")
        try f.library.restore()
        XCTAssertEqual(f.library.decks.first?.id, "copy")
        XCTAssertEqual(f.library.decks.first?.cardCounts?.new, 1)
        await f.server.verify()
    }
}

extension LibraryTests {
    func testAllCitationsAndSynonymGroupsCanBeEdited() async throws {
        let id = UUID()
        let json = """
        {"id":"\(id)","lemma":"пёс","homonym":null,"part_of_speech":"NOUN","sources":[],"spellings":["пес"],
         "forms":[],"senses":[
           {"number":1,"definitions":[{"source":"demo","locator":"1","text":"Сабака.","number":null,
            "labels":["разм."],"notes":["Ужыванне"],"examples":[{"text":"Пёс брэша.","citation":"Аўтар."},
            {"text":"За плотам пёс.","citation":null}],"reference":null,"reference_number":null}]},
           {"number":2,"definitions":[{"source":"demo","locator":"2","text":"Другое значэнне.","number":"2",
            "labels":[],"notes":[],"examples":[],"reference":null,"reference_number":null}]}],
         "synonyms":[
          {"source":"klyshka","locator":"15","members":[{"spelling":"пёс","label":null,"word_id":"\(id)"},
           {"spelling":"саба́ка","label":null,"word_id":"\(UUID())"},{"spelling":"сабачка","label":"разм.","word_id":null}]},
          {"source":"klyshka","locator":"16","members":[{"spelling":"шчаня","label":null,"word_id":null}]}]}
        """
        let f = try Fixture([.init("GET", "words/" + id.uuidString.lowercased(), 200, json)])
        let word = try await f.library.word(id)
        XCTAssertEqual(word.spellings, ["пес"])
        let card = CardEditor(deck: "d", word: word)
        XCTAssertEqual(card.meanings.map(\.definition), ["Сабака.", "Другое значэнне."])
        XCTAssertEqual(card.meanings.first?.examples.map(\.text), ["Пёс брэша. Аўтар.", "За плотам пёс."])
        let synonyms = CardEditor(deck: "d", word: word, synonyms: true)
        XCTAssertEqual(synonyms.meanings.map(\.definition), ["саба́ка, сабачка разм.", "шчаня"])
        XCTAssertTrue(synonyms.meanings.first?.dictionaryName?.contains("Клышка") == true)
        await f.server.verify()
    }
}
