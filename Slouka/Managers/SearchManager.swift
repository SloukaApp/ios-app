import Foundation
import Observation

@MainActor @Observable
final class SearchManager {
    private(set) var items: [Article] = []
    private(set) var nextPage: Int?
    private(set) var busy = false
    private(set) var message: String?
    private(set) var failed = false
    private var task: Task<Void, Never>?
    private(set) var suggestions: [String] = []
    private var mode = DictionaryMode.search
    private var term = ""

    func search(_ input: String, submit: Bool, mode: DictionaryMode = .search, library: LibraryManager) {
        task?.cancel()
        self.mode = mode
        suggestions = []
        items = []
        busy = false
        message = nil
        failed = false
        nextPage = nil
        term = input.trimmed.lowercased()
        guard !term.isEmpty else { return }
        guard term.unicodeScalars.count <= 200, !input.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
            message = "Увядзіце да 200 знакаў у адзін радок."
            return
        }
        guard submit || term.unicodeScalars.count >= 2 else {
            message = "Увядзіце яшчэ адзін знак або націсніце «Пошук»."
            return
        }
        nextPage = 1
        load(library, debounce: !submit)
    }

    func load(_ library: LibraryManager, debounce: Bool = false) {
        guard let page = nextPage, !busy else { return }
        busy = true
        failed = false
        message = nil
        let query = term
        let mode = mode
        task = Task {
            do {
                if debounce { try await Task.sleep(for: .milliseconds(500)) }
                let response = try await library.search(query, page: page, mode: mode)
                try Task.checkCancellation()
                if page == 1 { suggestions = response.suggestions ?? [] }
                var seen = Set(items.map(\.id))
                let added = response.items.filter { seen.insert($0.id).inserted }
                items += added
                if page == 1, let index = items.firstIndex(where: { normalize($0.word) == normalize(query) }) {
                    items.insert(items.remove(at: index), at: 0)
                }
                let articles = Set(items.map { [$0.source.dictionaryId, $0.source.articleId] })
                let complete = response.pagination.upstreamRelation == "eq" && articles.count >= response.pagination.upstreamTotal
                nextPage = added.isEmpty || complete ? nil : page + 1
            } catch {
                guard !Task.isCancelled else { return }
                message = error.userMessage
                failed = true
            }
            busy = false
        }
    }

    private func normalize(_ word: String) -> String {
        word.lowercased().replacingOccurrences(of: "\u{301}", with: "").precomposedStringWithCanonicalMapping
    }
}
