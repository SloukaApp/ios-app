import XCTest

@MainActor
final class SearchTests: XCTestCase {
    private let empty = #"{"items":[],"suggestions":["дом"],"pagination":{"upstream_total":0,"upstream_relation":"eq"}}"#

    private func page(_ word: String) -> String {
        """
        {"items":[{"word":"\(word)","source":{"dictionary_id":"d","dictionary_name":"Слоўнік","article_id":"\(word)"},
        "definitions":[]}],"pagination":{"upstream_total":2,"upstream_relation":"eq"}}
        """
    }

    func testSubmitSkipsPendingDelayAndSendsOnlyOnce() async throws {
        let f = try Fixture([.init("GET", "search", 200, empty)])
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
        let f = try Fixture([.init("GET", "search", 200, empty) { _ in await gate.pause() }])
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
        let f = try Fixture([.init("GET", "search", 200, empty)])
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
            .init("GET", "search", 200, empty) { _ in await gate.pause() },
            .init("GET", "search", 200, page("сад"))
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
        XCTAssertEqual(search.items.map(\.word), ["сад"])
        XCTAssertTrue(search.suggestions.isEmpty)
        await f.server.verify()
    }

    func testCacheSeparatesModesAndSessionsAndSkipsDelay() async throws {
        let f = try Fixture([
            .init("GET", "search", 200, empty),
            .init("GET", "translate", 200, page("пераклад"))
        ])
        let search = SearchManager(library: f.library)
        search.input = "дом"
        search.submit()
        await search.task?.value
        search.mode = .translate
        await search.task?.value
        XCTAssertEqual(search.items.map(\.word), ["пераклад"])
        search.mode = .search
        search.input = " ДОМ "
        search.resume()
        XCTAssertFalse(search.busy)
        XCTAssertEqual(search.suggestions, ["дом"])
        XCTAssertTrue(search.items.isEmpty)
        search.input = "дом\n"
        search.submit()
        XCTAssertNotNil(search.message)
        XCTAssertTrue(search.suggestions.isEmpty)
        await f.server.verify()

        let other = try Fixture([.init("GET", "search", 200, page("дом"))])
        let second = SearchManager(library: other.library)
        second.input = "дом"
        second.submit()
        await second.task?.value
        XCTAssertEqual(second.items.map(\.word), ["дом"])
        await other.server.verify()
    }

    func testRetryAndCachedPagesPreserveResults() async throws {
        let f = try Fixture([
            .init("GET", "search", 200, page("дом")),
            .init("GET", "search", 503),
            .init("GET", "search", 200, page("домік")) { request in
                XCTAssertTrue(request.url?.query?.contains("page=2") == true)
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
        XCTAssertEqual(search.items.map(\.word), ["дом", "домік"])
        XCTAssertNil(search.nextPage)
        search.submit()
        XCTAssertEqual(search.items.count, 2)
        search.input = ""
        search.input = "дом"
        XCTAssertEqual(search.items.map(\.word), ["дом"])
        search.load()
        XCTAssertFalse(search.busy)
        XCTAssertEqual(search.items.map(\.word), ["дом", "домік"])
        await f.server.verify()
    }

    func testCacheEvictsLeastRecentlyUsedAndExpiresFromInsertion() {
        let now = ContinuousClock.now
        var cache = SearchCache()
        func key(_ n: Int) -> SearchCache.Key { .init(term: "term\(n)", mode: .search, page: 1) }
        let page = SearchPage(items: [], suggestions: nil, pagination: .init(upstreamTotal: 0, upstreamRelation: "eq"))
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
