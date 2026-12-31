import XCTest

@MainActor
final class SearchTests: XCTestCase {
    private let empty = #"{"query":"до","items":[],"suggestions":["дом"],"total":0,"offset":0,"limit":20}"#

    private func page(_ word: String, offset: Int = 0) -> String {
        """
        {"query":"\(word)","items":[{"id":"\(UUID())","lemma":"\(word)","homonym":null,"part_of_speech":"NOUN",
        "preview":null,"matches":[{"kind":"lemma","spelling":"\(word)"}]}],
        "total":2,"offset":\(offset),"limit":20,"suggestions":[]}
        """
    }

    func testSubmitSkipsPendingDelayAndSendsOnlyOnce() async throws {
        let f = try Fixture([.init("GET", "words", 200, empty)])
        let search = SearchManager(library: f.library)
        search.input = "дом"
        let delay = try XCTUnwrap(search.task)
        search.submit()
        XCTAssertTrue(delay.isCancelled)
        await delay.value
        await search.task?.value
        XCTAssertEqual(search.suggestions, ["дом"])
        await f.server.verify()
    }

    func testSubmitWhileServerIsRespondingKeepsOriginalRequest() async throws {
        let gate = RequestGate()
        let f = try Fixture([.init("GET", "words", 200, empty) { _ in await gate.pause() }])
        let search = SearchManager(library: f.library)
        search.input = "Дом"
        let original = try XCTUnwrap(search.task)
        try await gate.waitForRequest()
        search.resume()
        search.input = " дом "
        search.submit()
        search.submit()
        XCTAssertEqual(search.task, original)
        XCTAssertFalse(original.isCancelled)
        await gate.release()
        await original.value
        XCTAssertFalse(search.busy)
        XCTAssertEqual(search.suggestions, ["дом"])
        await f.server.verify()
    }

    func testShortQueryRequiresSubmitAndClearingCancelsPendingInput() async throws {
        let f = try Fixture([.init("GET", "words", 200, empty)])
        let search = SearchManager(library: f.library)
        search.input = "сад"
        let old = try XCTUnwrap(search.task)
        search.input = ""
        await old.value
        XCTAssertTrue(old.isCancelled)
        XCTAssertFalse(search.busy)
        search.input = "я"
        XCTAssertNotNil(search.message)
        XCTAssertFalse(search.busy)
        search.submit()
        await search.task?.value
        XCTAssertEqual(search.suggestions, ["дом"])
        await f.server.verify()
    }

    func testOldResponseCannotOverwriteNewSearch() async throws {
        let gate = RequestGate()
        let f = try Fixture([
            .init("GET", "words", 200, empty) { _ in await gate.pause() },
            .init("GET", "words", 200, page("сад"))
        ])
        let search = SearchManager(library: f.library)
        search.input = "дом"
        search.submit()
        let old = try XCTUnwrap(search.task)
        try await gate.waitForRequest()
        search.input = "сад"
        search.submit()
        await search.task?.value
        await gate.release()
        await old.value
        XCTAssertEqual(search.words.map(\.lemma), ["сад"])
        XCTAssertTrue(search.suggestions.isEmpty)
        await f.server.verify()
    }

    func testLateDetailCannotOpenEditorAfterReturningToSameQueryAndHomonym() async throws {
        let gate = RequestGate()
        let path = "words/019b0000-0000-7000-8000-000000000002"
        let detail = try Fixture.dictionary("detail")
        let f = try Fixture([
            .init("GET", "words", 200, try Fixture.dictionary("lookup")),
            .init("GET", path, 200, detail) { _ in await gate.pause() },
            .init("GET", path, 200, detail)
        ])
        let search = SearchManager(library: f.library)
        search.input = "каса"
        search.submit()
        await search.task?.value
        let word = try XCTUnwrap(search.words.first { $0.homonym == "II" })
        let first = WordSelection(word: word, synonymsFirst: false, add: true)
        search.selection = first
        let stale = Task { await search.detail(word.id, for: first) }
        try await gate.waitForRequest()

        search.input = ""
        XCTAssertNil(search.selection)
        search.input = "каса"
        let reopened = WordSelection(word: word, synonymsFirst: false, add: true)
        search.selection = reopened
        let current = await search.detail(word.id, for: reopened)
        await gate.release()
        let late = await stale.value
        XCTAssertNil(late)
        XCTAssertEqual(try XCTUnwrap(current).get().title, "каса́ II")
        XCTAssertEqual(search.selection?.id, reopened.id)
        await f.server.verify()
    }

    func testChangingWordModesDiscardsLateDetailFailure() async throws {
        let gate = RequestGate()
        let f = try Fixture([
            .init("GET", "words", 200, try Fixture.dictionary("lookup")),
            .init("GET", "words/019b0000-0000-7000-8000-000000000001", 503) { _ in await gate.pause() }
        ])
        let search = SearchManager(library: f.library)
        search.input = "каса"
        search.submit()
        await search.task?.value
        let word = try XCTUnwrap(search.words.first)
        let first = WordSelection(word: word, synonymsFirst: false, add: false)
        search.selection = first
        let stale = Task { await search.detail(word.id, for: first) }
        try await gate.waitForRequest()
        search.mode = .synonyms
        XCTAssertNil(search.selection)
        XCTAssertEqual(search.words.map(\.title), ["каса́ I", "каса́ II", "ка́са"])
        await gate.release()
        let late = await stale.value
        XCTAssertNil(late)
        XCTAssertFalse(search.failed)
        await f.server.verify()
    }

    func testCacheSeparatesModesAndSessionsAndSkipsDelay() async throws {
        let f = try Fixture([
            .init("GET", "words", 200, empty),
            .init("GET", "translate", 200, try Fixture.dictionary("translate"))
        ])
        let search = SearchManager(library: f.library)
        search.input = "дом"
        search.submit()
        await search.task?.value
        search.mode = .translate
        await search.task?.value
        XCTAssertEqual(search.translations.map(\.word), ["коса́"])
        search.mode = .search
        search.input = " ДОМ "
        search.resume()
        XCTAssertFalse(search.busy)
        XCTAssertEqual(search.suggestions, ["дом"])
        XCTAssertTrue(search.words.isEmpty)
        search.input = "дом\n"
        search.submit()
        XCTAssertNotNil(search.message)
        XCTAssertTrue(search.suggestions.isEmpty)
        await f.server.verify()

        let other = try Fixture([.init("GET", "words", 200, page("дом"))])
        let second = SearchManager(library: other.library)
        second.input = "дом"
        second.submit()
        await second.task?.value
        XCTAssertEqual(second.words.map(\.lemma), ["дом"])
        await other.server.verify()
    }

    func testRetryAndCachedPagesPreserveResults() async throws {
        let f = try Fixture([
            .init("GET", "words", 200, page("дом")),
            .init("GET", "words", 503),
            .init("GET", "words", 200, page("домік", offset: 1)) { request in
                XCTAssertTrue(request.url?.query?.contains("offset=1") == true)
            }
        ])
        let search = SearchManager(library: f.library)
        search.input = "дом"
        search.submit()
        await search.task?.value
        search.load()
        await search.task?.value
        XCTAssertTrue(search.failed)
        search.submit()
        await search.task?.value
        XCTAssertEqual(search.words.map(\.lemma), ["дом", "домік"])
        XCTAssertNil(search.next)
        search.submit()
        XCTAssertEqual(search.words.count, 2)
        search.input = ""
        search.input = "дом"
        XCTAssertEqual(search.words.map(\.lemma), ["дом"])
        search.load()
        XCTAssertFalse(search.busy)
        XCTAssertEqual(search.words.map(\.lemma), ["дом", "домік"])
        await f.server.verify()
    }

    func testCacheEvictsLeastRecentlyUsedAndExpiresFromInsertion() {
        let now = ContinuousClock.now
        var cache = SearchCache()
        func key(_ n: Int) -> SearchCache.Key { .init(term: "term\(n)", cursor: .words(offset: 0)) }
        let page = SearchPage.words(WordPage(query: "а", items: [], total: 0, limit: 20, offset: 0, suggestions: []))
        for n in 1...50 { cache.insert(page, for: key(n), now: now) }
        XCTAssertNotNil(cache.value(for: key(1), now: now + .seconds(1)))
        cache.insert(page, for: key(51), now: now + .seconds(2))
        XCTAssertNil(cache.value(for: key(2), now: now + .seconds(2)))
        XCTAssertNotNil(cache.value(for: key(1), now: now + .seconds(1799)))
        XCTAssertNil(cache.value(for: key(1), now: now + .seconds(1800)))
    }
}

private actor RequestGate {
    private var response: CheckedContinuation<Void, Never>?

    func pause() async {
        await withCheckedContinuation { response = $0 }
    }

    func waitForRequest() async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while response == nil {
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func release() {
        response?.resume()
        response = nil
    }
}

extension SearchTests {
    func testInflectedQueryPreservesServerOrderAndEveryReading() async throws {
        let dog = """
        {"query":"сабакамі","items":[{"id":"\(UUID())","lemma":"саба́ка","part_of_speech":"NOUN",
         "homonym":null,"preview":"Свойская жывёла.","matches":[{"kind":"form","spelling":"саба́камі",
         "features":{"case":"instrumental","number":"plural"},"tag":"IP"}]}],
         "total":1,"limit":20,"offset":0,"suggestions":[]}
        """
        let dreams = """
        {"query":"мары","items":[
        {"id":"\(UUID())","lemma":"ма́ра","part_of_speech":"NOUN","homonym":null,"preview":null,
         "matches":[{"kind":"form","spelling":"ма́ры","features":{"case":"nominative","number":"plural"}},
                    {"kind":"form","spelling":"ма́ры","features":{"case":"genitive","number":"singular"}}]},
        {"id":"\(UUID())","lemma":"мары́ць","part_of_speech":"VERB","homonym":null,"preview":null,
         "matches":[{"kind":"form","spelling":"мары́","tag":"I2S","features":{"mood":"imperative"}}]},
        {"id":"\(UUID())","lemma":"ма́ры","part_of_speech":"NOUN","homonym":null,"preview":null,
         "matches":[{"kind":"lemma","spelling":"ма́ры"}]}],
         "total":3,"limit":20,"offset":0,"suggestions":[]}
        """
        let f = try Fixture([
            .init("GET", "words", 200, dog) { request in
                XCTAssertEqual(try parameters(request), ["query": "сабакамі", "offset": "0", "limit": "20"])
            },
            .init("GET", "words", 200, dreams)
        ])
        let search = SearchManager(library: f.library)
        search.input = "  САБАКАМІ  "
        search.submit()
        await search.task?.value
        XCTAssertEqual(search.words.map(\.lemma), ["саба́ка"])
        let form = try XCTUnwrap(search.words.first?.matches.first)
        XCTAssertEqual(form.kind, .form)
        XCTAssertEqual(Grammar.describe(form.features, tag: form.tag), "творны склон, множны лік")
        search.input = "мары"
        search.submit()
        await search.task?.value
        XCTAssertEqual(search.words.map(\.lemma), ["ма́ра", "мары́ць", "ма́ры"])
        XCTAssertEqual(search.words.map { $0.matches.count }, [2, 1, 1])
        XCTAssertNil(search.next)
        await f.server.verify()
    }

    func testSuggestionsAndStressMarksStayDistinct() async throws {
        let f = try Fixture([
            .init("GET", "words", 200, try Fixture.dictionary("lookup_empty")),
            .init("GET", "words", 200, page("сне́жань")) { request in
                XCTAssertEqual(try parameters(request)["query"], "сне́жань")
            },
            .init("GET", "words", 200, page("снежань")) { request in
                XCTAssertEqual(try parameters(request)["query"], "снежань")
            }
        ])
        let search = SearchManager(library: f.library)
        search.input = "снеж"
        search.submit()
        await search.task?.value
        XCTAssertTrue(search.isEmpty)
        XCTAssertNil(search.next)
        XCTAssertEqual(search.suggestions, ["сне́жань", "сне́жны"])
        search.input = try XCTUnwrap(search.suggestions.first)
        search.submit()
        await search.task?.value
        XCTAssertEqual(search.words.first?.lemma, "сне́жань")
        search.input = "снежань"
        search.submit()
        await search.task?.value
        XCTAssertEqual(search.words.first?.lemma, "снежань")
        await f.server.verify()
    }

    func testAdjacentWordPagesKeepServerOrderAndStopAtTotal() async throws {
        let ids = (0..<21).map { _ in UUID() }
        func response(offset: Int) -> String {
            let items = ids.indices.dropFirst(offset).prefix(20).map { index in
                """
                {"id":"\(ids[index])","lemma":"каса́","homonym":"\(index + 1)","part_of_speech":"NOUN","preview":null,"matches":[]}
                """
            }
            return """
            {"query":"каса","items":[\(items.joined(separator: ","))],"total":21,"limit":20,"offset":\(offset),"suggestions":[]}
            """
        }
        let f = try Fixture([0, 20].map { offset in
            .init("GET", "words", 200, response(offset: offset)) { request in
                XCTAssertEqual(try parameters(request), ["query": "каса", "limit": "20", "offset": String(offset)])
            }
        })
        let search = SearchManager(library: f.library)
        search.input = "каса"
        search.submit()
        await search.task?.value
        XCTAssertEqual(search.next, .words(offset: 20))
        search.load()
        await search.task?.value
        XCTAssertEqual(search.words.map(\.id), ids)
        XCTAssertNil(search.next)
        await f.server.verify()
    }

    func testPaginationAdvancesByRecordsAndDeduplicatesByUUID() async throws {
        let firstID = UUID()
        func item(_ id: UUID, _ title: String) -> String {
            """
            {"id":"\(id)","lemma":"\(title)","homonym":null,"part_of_speech":null,"preview":null,"matches":[]}
            """
        }
        let a = item(firstID, "а")
        let b = item(UUID(), "б")
        let c = item(UUID(), "в")
        func response(_ items: [String], offset: Int) -> String {
            """
            {"query":"а","items":[\(items.joined(separator: ","))],"total":5,"limit":2,"offset":\(offset),"suggestions":[]}
            """
        }
        let f = try Fixture([
            .init("GET", "words", 200, response([a, b], offset: 0)),
            .init("GET", "words", 200, response([a, c], offset: 2)) { request in
                XCTAssertEqual(try parameters(request), ["query": "а", "limit": "20", "offset": "2"])
            },
            .init("GET", "words", 200, response([item(UUID(), "г")], offset: 4)) { request in
                XCTAssertEqual(try parameters(request)["offset"], "4")
            },
            .init("GET", "words", 200, response([item(UUID(), "д")], offset: 5)) { request in
                XCTAssertEqual(try parameters(request)["offset"], "5")
            }
        ])
        let search = SearchManager(library: f.library)
        search.input = "а"
        search.submit()
        await search.task?.value
        XCTAssertEqual(search.next, .words(offset: 2))
        search.load()
        await search.task?.value
        XCTAssertEqual(search.next, .words(offset: 4))
        search.load()
        await search.task?.value
        XCTAssertEqual(search.words.map(\.lemma), ["а", "б", "в", "г"])
        XCTAssertEqual(search.next, .words(offset: 5))
        search.load()
        await search.task?.value
        XCTAssertEqual(search.words.map(\.lemma), ["а", "б", "в", "г", "д"])
        XCTAssertNil(search.next)
        search.load()
        await f.server.verify()
    }

    func testTranslationUsesOneBasedPagesAndIgnoresCancelledWords() async throws {
        let gate = RequestGate()
        let first = """
        {"query":"собака","items":[{"word":"соба́ка","grammar":"ж.","phrases":[],"alternative_words":[],"homonym":null,
        "source":{"dictionary_id":"rbs10","dictionary_name":"РБС","article_id":"dog"},
        "translations":[{"number":1,"text":"саба́ка","examples":["злая собака — злы сабака"]},
                        {"number":2,"text":"сліма́к","examples":[]}]},
        {"word":"овча́рка","grammar":null,"phrases":[],"alternative_words":[],"homonym":null,
        "source":{"dictionary_id":"rbs10","dictionary_name":"РБС","article_id":"other"},
        "translations":[{"number":null,"text":"аўча́рка","examples":[]}]}],
        "suggestions":["собачка"],"pagination":{"requested_page":1,"upstream_current":1,"upstream_total":2,"upstream_relation":"eq"}}
        """
        let second = first.replacingOccurrences(of: #""article_id":"dog""#, with: #""article_id":"another""#)
            .replacingOccurrences(of: #""requested_page":1"#, with: #""requested_page":2"#)
            .replacingOccurrences(of: #""upstream_current":1"#, with: #""upstream_current":2"#)
        let f = try Fixture([
            .init("GET", "words", 200, empty) { _ in await gate.pause() },
            .init("GET", "translate", 200, first) { request in
                XCTAssertEqual(try parameters(request), ["query": "собака", "page": "1"])
            },
            .init("GET", "translate", 200, second) { request in
                XCTAssertEqual(try parameters(request), ["query": "собака", "page": "2"])
            },
            .init("GET", "words", 200, page("саба́ка")) { request in
                XCTAssertEqual(try parameters(request), ["query": "собака", "offset": "0", "limit": "20"])
            }
        ])
        let search = SearchManager(library: f.library)
        search.input = "собака"
        search.submit()
        let stale = try XCTUnwrap(search.task)
        try await gate.waitForRequest()
        search.mode = .translate
        await search.task?.value
        await gate.release()
        await stale.value
        XCTAssertTrue(search.words.isEmpty)
        XCTAssertEqual(search.suggestions, ["собачка"])
        XCTAssertEqual(search.next, .translate(page: 2))
        let entry = try XCTUnwrap(search.translations.first)
        XCTAssertEqual(search.translations.count, 2)
        XCTAssertEqual(CardEditor(deck: "d", translation: entry).meanings.map(\.definition), ["саба́ка", "сліма́к"])
        search.load()
        await search.task?.value
        XCTAssertEqual(search.translations.count, 3)
        XCTAssertNil(search.next)
        search.mode = .synonyms
        await search.task?.value
        XCTAssertTrue(search.translations.isEmpty)
        XCTAssertEqual(search.words.map(\.lemma), ["саба́ка"])
        await f.server.verify()
    }

    func testFailuresCanRetryWithoutCachingAnEmptyResult() async throws {
        let f = try Fixture([
            .init("GET", "words", 503, #"{"detail":"Dictionary service unavailable"}"#),
            .init("GET", "words", 429, #"{"detail":"Too many requests"}"#),
            .init("GET", "words", 0),
            .init("GET", "words", 200, #"{"items":[]}"#),
            .init("GET", "words", 200, #"{"query":"няма","items":[],"total":0,"limit":20,"offset":0,"suggestions":[]}"#)
        ])
        let search = SearchManager(library: f.library)
        search.input = "няма"
        for prefix in ["Слоўнік часова недаступны", "Зашмат спроб",
                       "Не атрымалася злучыцца", "Не атрымалася прачытаць даныя"] {
            search.submit()
            await search.task?.value
            XCTAssertTrue(search.failed)
            XCTAssertTrue(search.message?.hasPrefix(prefix) == true)
            XCTAssertEqual(search.next, .words(offset: 0))
        }
        search.submit()
        await search.task?.value
        XCTAssertFalse(search.failed)
        XCTAssertNil(search.message)
        XCTAssertTrue(search.isEmpty)
        XCTAssertTrue(search.suggestions.isEmpty)
        XCTAssertNil(search.next)
        await f.server.verify()
    }
}
