import Foundation
import Observation

enum SearchCursor: Equatable {
    case words(offset: Int)
    case translate(page: Int)
}

enum SearchPage {
    case words(WordPage)
    case translations(TranslationPage)
}

struct SearchCache {
    struct Key: Equatable {
        let term: String
        let cursor: SearchCursor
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
        didSet {
            guard mode != oldValue else { return }
            current = nil
            submit()
        }
    }
    private(set) var words: [WordSummary] = []
    private(set) var translations: [TranslationEntry] = []
    var isEmpty: Bool { words.isEmpty && translations.isEmpty }
    private(set) var suggestions: [String] = []
    private(set) var next: SearchCursor?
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
        let key = SearchCache.Key(term: term, cursor: mode == .translate ? .translate(page: 1) : .words(offset: 0))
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
        words = []
        translations = []
        message = nil
        failed = false
        next = nil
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
        next = key.cursor
        load(debounce: !submit)
    }

    func load(debounce: Bool = false) {
        guard let current, let next, !busy else { return }
        let key = SearchCache.Key(term: current.term, cursor: next)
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
                let response: SearchPage
                switch next {
                case .words(let offset):
                    response = .words(try await library.words(key.term, offset: offset))
                case .translate(let page):
                    response = .translations(try await library.translate(key.term, page: page))
                }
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
        switch response {
        case .words(let page):
            if page.offset == 0 { suggestions = page.suggestions }
            var seen = Set(words.map(\.id))
            // Keep backend rank and advance by consumed records even for overlapping pages.
            words += page.items.filter { seen.insert($0.id).inserted }
            next = page.nextOffset.map { .words(offset: $0) }

        case .translations(let page):
            guard case .translate(let number) = key.cursor else { return }
            if number == 1 { suggestions = page.suggestions }
            var seen = Set(translations.map(\.id))
            let added = page.items.filter { seen.insert($0.id).inserted }
            translations += added
            if number == 1, let index = translations.firstIndex(where: { normalize($0.word) == normalize(key.term) }) {
                translations.insert(translations.remove(at: index), at: 0)
            }
            let articles = Set(translations.map { [$0.source.dictionaryId, $0.source.articleId] })
            let complete = page.pagination.upstreamRelation == "eq" && articles.count >= page.pagination.upstreamTotal
            next = added.isEmpty || complete ? nil : .translate(page: number + 1)
        }
    }

    private func normalize(_ word: String) -> String {
        word.lowercased().replacingOccurrences(of: "\u{301}", with: "").precomposedStringWithCanonicalMapping
    }
}
