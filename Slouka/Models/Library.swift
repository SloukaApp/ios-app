import Foundation

struct CardCounts: Codable, Equatable {
    var total = 0
    var new = 0
    var due = 0
}

struct Deck: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    let visibility: String
    var cardCounts: CardCounts?
}

struct SharedDeck: Decodable {
    let id: String
    let name: String
    let cards: [SharedCard]?
}

struct SharedCard: Codable, Identifiable {
    let id: String
    let word: String
    let meanings: [Meaning]?
}

struct Example: Codable, Identifiable, Equatable {
    let id: String
    var text: String
}

struct Meaning: Codable, Identifiable, Equatable {
    let id: String
    var definition: String
    var dictionaryName: String?
    var examples: [Example]
}

// Both card lists and detail responses include the schedule. Only details include meanings.
struct Card: Codable, Identifiable, Equatable {
    let id: String
    let word: String
    var isNew: Bool
    var ef: String?
    var interval: Int?
    var repetitions: Int?
    var nextReviewAt: String?
    var learnedAt: String?
    var meanings: [Meaning]?
    var note: String?

    mutating func apply(_ review: Review) {
        isNew = review.isNew
        ef = review.ef
        interval = review.interval
        repetitions = review.repetitions
        nextReviewAt = review.nextReviewAt
        learnedAt = review.learnedAt
    }
}

struct Article: Codable, Identifiable, Equatable {
    struct Source: Codable, Equatable {
        let dictionaryId: String
        let dictionaryName: String
        let articleId: String
    }
    struct Definition: Codable, Equatable {
        struct Sample: Codable, Equatable { let text: String }
        let text: String
        let examples: [Sample]
    }
    let word: String
    let grammar: String?
    let homonym: String?
    let source: Source
    let definitions: [Definition]
    var id: String { "\(source.dictionaryId)/\(source.articleId)/\(word)/\(homonym ?? "")" }
    var displayGrammar: String? {
        guard let grammar else { return nil }
        return String(grammar.drop(while: { $0 == "," || $0.isWhitespace })).nonblank
    }
    var title: String { [word, homonym?.nonblank].compactMap { $0 }.joined(separator: " ") }
}

struct SearchPage: Decodable {
    struct Pagination: Decodable {
        let upstreamTotal: Int
        let upstreamRelation: String
    }
    let items: [Article]
    let pagination: Pagination
}

struct NewMeaning: Encodable {
    let definition: String
    let dictionaryName: String?
    let examples: [String]
}

struct NewCard: Encodable {
    let word: String
    let meanings: [NewMeaning]
}
