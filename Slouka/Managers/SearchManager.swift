import Foundation
import Observation

struct SearchCache {
    struct Key: Equatable {
        let term: String
        let mode: DictionaryMode
        let page: Int
    }

    private struct Entry {
        let key: Key
        let response: SearchPage
        let expires: ContinuousClock.Instant
    }

    // Least recently used first. Bound memory by pages, including empty responses.
    private var entries: [Entry] = []

    mutating func value(for key: Key, now: ContinuousClock.Instant = .now) -> SearchPage? {
        guard let index = entries.firstIndex(where: { $0.key == key }) else { return nil }
        let entry = entries.remove(at: index)
        guard entry.expires > now else { return nil }
        entries.append(entry)
        return entry.response
    }

    mutating func insert(_ response: SearchPage, for key: Key, now: ContinuousClock.Instant = .now) {
        entries.removeAll { $0.key == key || $0.expires <= now }
        entries.append(Entry(key: key, response: response, expires: now + .seconds(1800)))
        if entries.count > 50 { entries.removeFirst() }
    }
}

@MainActor @Observable
final class SearchManager {
    let library: LibraryManager
    var input = "" {
        didSet { if input != oldValue { search(submit: false) } }
    }
    var mode = DictionaryMode.search {
        didSet { if mode != oldValue { submit() } }
    }
    private(set) var items: [Article] = []
    private(set) var suggestions: [String] = []
    private(set) var nextPage: Int?
    private(set) var message: String?
    private(set) var failed = false
    private(set) var task: Task<Void, Never>?
    var busy: Bool { task != nil }
    @ObservationIgnored private var cache = SearchCache()
    @ObservationIgnored var visibleArticle: String?
    private var current: SearchCache.Key?
    private var waitingForInput = false

    init(library: LibraryManager) {
        self.library = library
    }

    func resume() {
        guard !busy, !failed, let current, cache.value(for: current) == nil else { return }
        search(submit: true)
    }

    func submit() { search(submit: true) }

    private func search(submit: Bool) {
        let term = input.trimmed.lowercased()
        let key = SearchCache.Key(term: term, mode: mode, page: 1)
        let valid = term.unicodeScalars.count <= 200 && !input.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
        if valid, current == key {
            if busy {
                // Enter can skip the delay, but must never cancel an active request.
                guard submit && waitingForInput else { return }
            } else if failed {
                if submit { load() }
                return
            } else if cache.value(for: key) != nil {
                return
            }
        }

        task?.cancel()
        task = nil
        current = nil
        visibleArticle = nil
        suggestions = []
        items = []
        message = nil
        failed = false
        nextPage = nil
        guard !term.isEmpty else { return }
        guard valid else {
            message = "Увядзіце да 200 знакаў у адзін радок."
            return
        }
        guard submit || term.unicodeScalars.count >= 2 else {
            message = "Увядзіце яшчэ адзін знак або націсніце «Пошук»."
            return
        }
        current = key
        nextPage = 1
        load(debounce: !submit)
    }

    func load(debounce: Bool = false) {
        guard let current, let page = nextPage, !busy else { return }
        let key = SearchCache.Key(term: current.term, mode: current.mode, page: page)
        failed = false
        message = nil
        if let response = cache.value(for: key) {
            apply(response, for: key)
            return
        }
        waitingForInput = debounce
        task = Task {
            do {
                if debounce { try await Task.sleep(for: .milliseconds(500)) }
                try Task.checkCancellation()
                waitingForInput = false
                let response = try await library.search(key.term, page: page, mode: key.mode)
                try Task.checkCancellation()
                cache.insert(response, for: key)
                apply(response, for: key)
            } catch {
                guard !Task.isCancelled else { return }
                message = error.userMessage
                failed = true
            }
            task = nil
        }
    }

    private func apply(_ response: SearchPage, for key: SearchCache.Key) {
        if key.page == 1 { suggestions = response.suggestions ?? [] }
        var seen = Set(items.map(\.id))
        let added = response.items.filter { seen.insert($0.id).inserted }
        items += added
        if key.page == 1, let index = items.firstIndex(where: { normalize($0.word) == normalize(key.term) }) {
            items.insert(items.remove(at: index), at: 0)
        }
        let articles = Set(items.map { [$0.source.dictionaryId, $0.source.articleId] })
        let complete = response.pagination.upstreamRelation == "eq" && articles.count >= response.pagination.upstreamTotal
        nextPage = added.isEmpty || complete ? nil : key.page + 1
    }

    private func normalize(_ word: String) -> String {
        word.lowercased().replacingOccurrences(of: "\u{301}", with: "").precomposedStringWithCanonicalMapping
    }
}
