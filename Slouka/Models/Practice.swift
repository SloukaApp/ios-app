import Foundation

enum PracticeMode: String, Codable, CaseIterable {
    case forward, reverse
    var title: String { self == .forward ? "Word → meaning" : "Meaning → word" }
}

enum Grade: Int, CaseIterable, Codable {
    case forgot = 1, hard = 2, good = 4, easy = 5
    var title: String {
        switch self {
        case .forgot: "Forgot"
        case .hard: "Partly remembered"
        case .good: "Remembered"
        case .easy: "Easy"
        }
    }
    var successful: Bool { self == .good || self == .easy }
}

struct PracticeCard: Codable, Identifiable {
    struct Content: Codable {
        let word: String
        let definitions: [String]
    }
    let id: String
    let cardId: String?
    let position: Int
    var grade: Grade?
    var content: Content?
    var available: Bool { cardId != nil && content != nil }
}

struct PracticeSession: Codable, Identifiable {
    let id: String
    let deckId: String?
    let mode: PracticeMode
    var finishedAt: String?
    var finishReason: String?
    var cards: [PracticeCard]
    var answered: Int
    var successful: Int

    var nextCard: PracticeCard? {
        guard finishedAt == nil else { return nil }
        return cards.sorted { $0.position < $1.position }.first { $0.available && $0.grade == nil }
    }
}

struct Answer: Codable, Equatable {
    let sessionCardId: String
    let eventId: String
    let grade: Grade
}

struct Review: Decodable {
    let sessionCardId: String
    let eventId: String
    let grade: Grade
    let ef: String
    let interval: Int
    let repetitions: Int
    let isNew: Bool
    let nextReviewAt: String?
    let learnedAt: String?
    let acceptedAt: String
}

struct PracticeProgress: Codable {
    var session: PracticeSession
    var pending: [String: Answer] = [:]

    mutating func reconcile(_ remote: PracticeSession) {
        guard remote.id == session.id else {
            self = PracticeProgress(session: remote)
            return
        }
        let old = Dictionary(uniqueKeysWithValues: session.cards.map { ($0.id, $0) })
        session = remote
        for index in session.cards.indices {
            let card = session.cards[index]
            if card.cardId != nil, let previous = old[card.id], previous.cardId == card.cardId {
                session.cards[index].content = card.content ?? previous.content
                session.cards[index].grade = card.grade ?? previous.grade
            }
        }
        session.answered = max(session.answered, session.cards.filter { $0.grade != nil }.count)
        session.successful = max(session.successful, session.cards.filter { $0.grade?.successful == true }.count)
        pending = pending.filter { id, _ in
            session.cards.contains { $0.id == id && $0.cardId != nil && $0.grade == nil }
                && (session.finishedAt == nil || session.finishReason == "interrupted")
        }
    }
}
