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
