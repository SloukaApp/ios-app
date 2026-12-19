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

    func testSearchSuppliesCardAndPagingMetadata() async throws {
        let f = try Fixture([.init("GET", "search", 200, """
            {"items":[{"word":"я́блык","source":{"dictionary_id":"dic","dictionary_name":"Слоўнік","article_id":"a"},
            "grammar":",  м., род. адз.","definitions":[{"text":"Плод.","examples":[{"text":"Спелы яблык."}]}]}],
            "pagination":{"upstream_total":1,"upstream_relation":"eq"}}
            """) { request in
                let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
                XCTAssertEqual(query?.first { $0.name == "query" }?.value, "яблык")
                XCTAssertEqual(query?.first { $0.name == "page" }?.value, "1")
            }])
        let page = try await f.library.search("яблык", page: 1)
        let editor = CardEditor(deck: "d", article: try XCTUnwrap(page.items.first))
        XCTAssertEqual(page.items.first?.displayGrammar, "м., род. адз.")
        XCTAssertEqual(editor.meanings.first?.dictionaryName, "Слоўнік")
        XCTAssertEqual(editor.meanings.first?.examples.first?.text, "Спелы яблык.")
        await f.server.verify()
    }
}

extension LibraryTests {
    func testTranslationsSynonymsAndSuggestions() async throws {
        let source = #"{"dictionary_id":"d","dictionary_name":"Слоўнік","article_id":"a"}"#
        let pagination = #"{"upstream_total":1,"upstream_relation":"eq"}"#
        let f = try Fixture([
            .init("GET", "translate", 200, """
                {"items":[{"word":"яблоко","source":\(source),"translations":[{"text":"яблык","examples":["Яблычны сок"]}]}],
                "suggestions":["яблоня"],"pagination":\(pagination)}
                """),
            .init("GET", "synonyms", 200, """
                {"items":[{"word":"хуткі","source":\(source),"synonyms":"імклівы"}],"pagination":\(pagination)}
                """)
        ])
        let translation = try await f.library.search("яблоко", page: 1, mode: .translate)
        XCTAssertEqual(translation.suggestions, ["яблоня"])
        let editor = CardEditor(deck: "d", article: try XCTUnwrap(translation.items.first))
        XCTAssertEqual(editor.meanings.first?.definition, "яблык")
        XCTAssertEqual(editor.meanings.first?.examples.first?.text, "Яблычны сок")
        let synonyms = try await f.library.search("хуткі", page: 1, mode: .synonyms)
        XCTAssertEqual(synonyms.items.first?.definitions.first?.text, "імклівы")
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
