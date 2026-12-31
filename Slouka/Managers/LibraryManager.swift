import Foundation
import Observation

@MainActor @Observable
final class LibraryManager {
    let api: APIClient
    let account: Account
    let cache: LibraryCache
    let activity: ActivityStore
    private(set) var decks: [Deck] = []
    private(set) var cards: [String: [Card]] = [:]
    private var revisions: [String: Int] = [:]

    init(api: APIClient, account: Account, cache: LibraryCache) {
        self.api = api
        self.account = account
        self.cache = cache
        activity = ActivityStore(cache: cache)
    }

    func restore() throws { decks = try cache.read("decks") ?? [] }

    func refreshDecks() async throws {
        let revision = revisions["decks", default: 0]
        let result: [Deck] = try await allPages("decks/")
        guard revision == revisions["decks", default: 0] else { return }
        try storeDecks(result)
    }

    func saveDeck(_ name: String, existing: Deck?, shared: Bool? = nil) async throws {
        var fields = ["name": name.trimmed]
        if let existing, let shared, existing.visibility != "public", shared != (existing.visibility == "by_link") {
            fields["visibility"] = shared ? "by_link" : "private"
        }
        let path = existing.map { "decks/\($0.id)" } ?? "decks/"
        var deck: Deck = try await api.request(existing == nil ? "POST" : "PATCH", path, owner: account.sessionId,
                                               body: APIClient.body(fields))
        deck.cardCounts = decks.first { $0.id == deck.id }?.cardCounts ?? CardCounts()
        var updated = decks
        if let index = updated.firstIndex(where: { $0.id == deck.id }) { updated[index] = deck }
        else { updated.insert(deck, at: 0) }
        try storeDecks(updated)
    }

    func sharedLink(for deck: Deck) -> URL {
        api.baseURL.appending(path: "decks/\(deck.id)/shared")
    }

    func sharedDeckID(_ input: String) throws -> String {
        guard let url = URL(string: input.trimmed),
              let id = UUID(uuidString: url.deletingLastPathComponent().lastPathComponent),
              url == api.baseURL.appending(path: "decks/\(url.deletingLastPathComponent().lastPathComponent)/shared")
        else { throw Message("Устаўце поўную спасылку на калоду Sloŭka.") }
        return id.uuidString.lowercased()
    }

    func previewDeck(_ input: String) async throws -> SharedDeck {
        let id = try sharedDeckID(input)
        let path = "decks/\(id)/shared"
        let deck: SharedDeck = try await api.request("GET", path, owner: account.sessionId)
        guard deck.id == id else { throw URLError(.cannotParseResponse) }
        let cards: [SharedCard] = try await allPages(path + "/cards/")
        return SharedDeck(id: id, name: deck.name, cards: cards)
    }

    func sharedCard(_ card: SharedCard, in deck: SharedDeck) async throws -> SharedCard {
        try await api.request("GET", "decks/\(deck.id)/shared/cards/\(card.id)", owner: account.sessionId)
    }

    func clone(_ deck: SharedDeck, name: String) async throws {
        var copy: Deck = try await api.request("POST", "decks/\(deck.id)/clone", owner: account.sessionId,
                                               body: APIClient.body(["name": name.trimmed]))
        copy.cardCounts = CardCounts(total: deck.cards?.count ?? 0, new: deck.cards?.count ?? 0)
        // The clone is committed. A failed refresh must not prompt a second POST.
        try? storeDecks([copy] + decks.filter { $0.id != copy.id })
        try? await refreshDecks()
    }

    func deleteDeck(_ deck: Deck) async throws {
        try await delete("decks/\(deck.id)")
        let updated = decks.filter { $0.id != deck.id }
        try cache.transaction {
            try cache.removeTree("deck/\(deck.id)")
            try cache.write(updated, to: "decks")
        }
        revisions["decks", default: 0] += 1
        revisions[deck.id, default: 0] += 1
        revisions["deleted/\(deck.id)", default: 0] += 1
        decks = updated
        cards[deck.id] = nil
    }

    func restoreCards(in deck: String) throws {
        if cards[deck] == nil { cards[deck] = try cache.read("deck/\(deck)/cards") ?? [] }
    }

    func refreshCards(in deck: String) async throws {
        let revision = revisions[deck, default: 0]
        let result: [Card] = try await allPages("decks/\(deck)/cards/")
        guard revision == revisions[deck, default: 0] else { return }
        try cache.transaction { try cache.write(result, to: "deck/\(deck)/cards") }
        revisions[deck, default: 0] += 1
        cards[deck] = result
    }

    private func allPages<T: Codable & Identifiable>(_ path: String) async throws -> [T] {
        var result = [T]()
        var seen = Set<T.ID>()
        var offset = 0
        while true {
            let page: Page<T> = try await api.request("GET", path, owner: account.sessionId,
                query: [.init(name: "limit", value: "50"), .init(name: "offset", value: String(offset))])
            let fresh = page.items.filter { seen.insert($0.id).inserted }
            result.append(contentsOf: fresh)
            offset += page.items.count
            if fresh.isEmpty || offset >= page.total { return result }
        }
    }

    private func storeDecks(_ result: [Deck]) throws {
        try cache.transaction { try cache.write(result, to: "decks") }
        revisions["decks", default: 0] += 1
        decks = result
    }

    func cachedCard(_ id: String, deck: String) throws -> Card? { try cache.read("deck/\(deck)/card/\(id)") }

    func fetchCard(_ id: String, deck: String) async throws -> Card {
        let revision = revisions["card/\(deck)/\(id)", default: 0]
        let deletion = revisions["deleted/\(deck)", default: 0]
        let card: Card = try await api.request("GET", "decks/\(deck)/cards/\(id)", owner: account.sessionId)
        guard deletion == revisions["deleted/\(deck)", default: 0] else { throw CancellationError() }
        if revision != revisions["card/\(deck)/\(id)", default: 0] {
            guard let newer = try cachedCard(id, deck: deck) else { throw CancellationError() }
            return newer
        }
        try record(card, deck: deck)
        return card
    }

    func createCard(_ request: NewCard, deck: String) async throws -> Card {
        try await api.request("POST", "decks/\(deck)/cards/", owner: account.sessionId, body: APIClient.body(request))
    }

    func record(_ card: Card, deck: String, created: Bool = false) throws {
        try restoreCards(in: deck)
        var list = cards[deck] ?? []
        var updatedDecks = decks
        if let index = list.firstIndex(where: { $0.id == card.id }) { list[index] = card }
        else { list.insert(card, at: 0) }
        if created, let index = updatedDecks.firstIndex(where: { $0.id == deck }) {
            updatedDecks[index].cardCounts?.total += 1
            if card.isNew { updatedDecks[index].cardCounts?.new += 1 }
        }
        try cache.transaction {
            try cache.write(list, to: "deck/\(deck)/cards")
            if card.meanings != nil { try cache.write(card, to: "deck/\(deck)/card/\(card.id)") }
            if created { try cache.write(updatedDecks, to: "decks") }
        }
        revisions[deck, default: 0] += 1
        revisions["card/\(deck)/\(card.id)", default: 0] += 1
        cards[deck] = list
        if created {
            revisions["decks", default: 0] += 1
            decks = updatedDecks
        }
    }

    func deleteCard(_ card: Card, deck: String) async throws {
        try await delete("decks/\(deck)/cards/\(card.id)")
        try restoreCards(in: deck)
        let remaining = (cards[deck] ?? []).filter { $0.id != card.id }
        try cache.transaction {
            try cache.write(remaining, to: "deck/\(deck)/cards")
            try cache.removeTree("deck/\(deck)/card/\(card.id)")
        }
        revisions[deck, default: 0] += 1
        revisions["card/\(deck)/\(card.id)", default: 0] += 1
        cards[deck] = remaining
        var updated = decks
        if let i = updated.firstIndex(where: { $0.id == deck }), var counts = updated[i].cardCounts {
            counts.total = max(0, counts.total - 1)
            if card.isNew { counts.new = max(0, counts.new - 1) }
            updated[i].cardCounts = counts
            try storeDecks(updated)
        }
        // The deletion is already committed. Refresh the server's due count when connected.
        try? await refreshDecks()
    }

    func delete(_ path: String) async throws {
        do { _ = try await api.data("DELETE", path, owner: account.sessionId) }
        catch let failure as HTTPFailure where failure.status == 404 {}
    }

    func words(_ term: String, offset: Int) async throws -> WordPage {
        let page: WordPage = try await api.request("GET", "words", owner: account.sessionId, query: [
            .init(name: "query", value: term), .init(name: "limit", value: "20"), .init(name: "offset", value: String(offset))
        ])
        guard page.offset == offset, page.limit > 0, page.items.count <= page.limit, page.total >= 0 else {
            throw URLError(.cannotParseResponse)
        }
        return page
    }

    func word(_ id: UUID) async throws -> WordDetail {
        let detail: WordDetail = try await api.request("GET", "words/\(id.uuidString.lowercased())", owner: account.sessionId)
        guard detail.id == id else { throw URLError(.cannotParseResponse) }
        return detail
    }

    func translate(_ term: String, page: Int) async throws -> TranslationPage {
        try await api.request("GET", "translate", owner: account.sessionId,
                              query: [.init(name: "query", value: term), .init(name: "page", value: String(page))])
    }
}
