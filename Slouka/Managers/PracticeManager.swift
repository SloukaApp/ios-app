import Foundation
import Observation

@MainActor @Observable
final class PracticeManager {
    let library: LibraryManager
    let deck: String
    let mode: PracticeMode
    private(set) var progress: PracticeProgress?
    private var key: String { "deck/\(deck)/practice/\(mode.rawValue)" }

    init(library: LibraryManager, deck: String, mode: PracticeMode) {
        self.library = library
        self.deck = deck
        self.mode = mode
    }

    func restore() throws { progress = try library.cache.read(key) }

    func open() async throws {
        try restore()
        if let previous = progress, previous.session.finishedAt == nil || !previous.pending.isEmpty {
            do { try await refresh(previous.session.id) }
            catch {
                guard !Task.isCancelled, library.api.account?.sessionId == library.account.sessionId,
                      previous.session.nextCard != nil else { throw error }
                return
            }
            return
        }
        let data = try await library.api.data("POST", "practice/sessions/", owner: library.account.sessionId,
            body: APIClient.body(["deck_id": deck, "mode": mode.rawValue]))
        if data.isEmpty {
            try library.cache.transaction { try library.cache.removeTree(key) }
            progress = nil
            return
        }
        let session: PracticeSession = try library.api.decode(data)
        guard session.deckId == deck, session.mode == mode else { throw URLError(.cannotParseResponse) }
        try persist(PracticeProgress(session: session))
    }

    func rate(_ card: PracticeCard, grade: Grade) async throws {
        guard var value = progress, let cardId = card.cardId else { throw URLError(.cannotParseResponse) }
        let id = value.session.id
        if let pending = value.pending[card.id] {
            guard pending.grade == grade else { throw Message("Адпраўце захаваную ацэнку яшчэ раз.") }
            try await refresh(id)
            guard let current = progress else { throw CancellationError() }
            guard current.pending[card.id] != nil else { return }
            value = current
        }
        guard value.session.cards.contains(where: { $0.id == card.id && $0.grade == nil }) else { return }
        let answer = value.pending[card.id] ?? Answer(sessionCardId: card.id, eventId: UUID().uuidString.lowercased(), grade: grade)
        value.pending[card.id] = answer
        try persist(value)
        let review: Review
        do {
            review = try await library.api.request("POST", "practice/sessions/\(id)/answers/", owner: library.account.sessionId,
                                                   body: APIClient.body(answer))
        } catch let failure as HTTPFailure where failure.status == 409 {
            try await refresh(id)
            guard progress?.session.cards.first(where: { $0.id == card.id })?.grade != nil else { throw failure }
            return
        }
        guard review.eventId.caseInsensitiveCompare(answer.eventId) == .orderedSame, review.sessionCardId == card.id, review.grade == grade,
              let index = value.session.cards.firstIndex(where: { $0.id == card.id }) else { throw URLError(.cannotParseResponse) }
        library.activity.invalidate()
        value.session.cards[index].grade = grade
        value.session.answered += 1
        if grade.successful { value.session.successful += 1 }
        value.pending[card.id] = nil
        if value.session.cards.allSatisfy({ $0.grade != nil || !$0.available }) {
            value.session.finishedAt = review.acceptedAt
            value.session.finishReason = "completed"
        }
        try library.restoreCards(in: deck)
        if var cached = try library.cachedCard(cardId, deck: deck) ?? library.cards[deck]?.first(where: { $0.id == cardId }) {
            cached.apply(review)
            try library.record(cached, deck: deck)
        }
        try persist(value)
    }

    func finish() async throws {
        guard let id = progress?.session.id else { return }
        let remote: PracticeSession = try await library.api.request("POST", "practice/sessions/\(id)/finish", owner: library.account.sessionId)
        try reconcile(remote, expected: id)
    }

    private func refresh(_ id: String) async throws {
        let remote: PracticeSession = try await library.api.request("GET", "practice/sessions/\(id)", owner: library.account.sessionId)
        let pending = progress?.pending ?? [:]
        try reconcile(remote, expected: id)
        for item in remote.cards where pending[item.id] != nil && item.grade != nil {
            if let cardId = item.cardId { _ = try? await library.fetchCard(cardId, deck: deck) }
        }
    }

    private func reconcile(_ session: PracticeSession, expected: String) throws {
        guard session.id == expected, var value = progress else { throw URLError(.cannotParseResponse) }
        if session.answered > value.session.answered { library.activity.invalidate() }
        value.reconcile(session)
        try persist(value)
    }

    private func persist(_ value: PracticeProgress) throws {
        try library.cache.transaction { try library.cache.write(value, to: key) }
        progress = value
    }
}
