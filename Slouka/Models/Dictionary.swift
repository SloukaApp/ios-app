import Foundation

enum DictionaryMode: CaseIterable {
    case search, translate, synonyms

    var title: String {
        switch self {
        case .search: "Тлумачэнні"
        case .translate: "Пераклад"
        case .synonyms: "Сінонімы"
        }
    }
}

struct WordPage: Decodable {
    let query: String
    let items: [WordSummary]
    let total: Int
    let limit: Int
    let offset: Int
    let suggestions: [String]

    var nextOffset: Int? {
        let end = offset + items.count
        return !items.isEmpty && end < total ? end : nil
    }
}

struct WordSummary: Decodable, Identifiable {
    let id: UUID
    let lemma: String
    let homonym: String?
    let partOfSpeech: String?
    let preview: String?
    let matches: [Reading]

    var title: String { [lemma, homonym?.nonblank].compactMap { $0 }.joined(separator: " ") }
}

struct Reading: Decodable {
    enum Kind: String, Decodable {
        case lemma, variant, form, synonym

        var title: String {
            switch self {
            case .lemma: "Пачатковая форма"
            case .variant: "Варыянт"
            case .form: "Словаформа"
            case .synonym: "Сінонім"
            }
        }
    }

    let kind: Kind
    let spelling: String
    let tag: String?
    let features: [String: String]?
}

struct WordDetail: Decodable, Identifiable {
    struct Source: Decodable {
        let source: String
        let version: String
        let attribution: String
        let locator: String
        let lemma: String
        let homonym: String?
        let grammar: String?
        let partOfSpeech: String?
        let tag: String?
        let features: [String: String]
        let labels: [String]
        let phrases: [String]
        let related: [String]
    }

    struct Form: Decodable {
        let spelling: String
        let tag: String
        let variant: String
        let kind: String?
        let features: [String: String]
        let locator: String
    }

    struct Sense: Decodable {
        let number: Int
        let definitions: [Definition]
    }

    struct Definition: Decodable {
        struct Sample: Decodable {
            let text: String
            let citation: String?

            var fullText: String { [text, citation?.nonblank].compactMap { $0 }.joined(separator: " ") }
        }

        let source: String
        let locator: String
        let text: String
        let number: String?
        let labels: [String]
        let notes: [String]
        let examples: [Sample]
        let reference: String?
        let referenceNumber: String?
    }

    struct SynonymGroup: Decodable {
        struct Member: Decodable {
            let spelling: String
            let label: String?
            let wordId: UUID?

            var title: String { [spelling, label?.nonblank].compactMap { $0 }.joined(separator: " ") }
        }

        let source: String
        let locator: String
        let members: [Member]
    }

    let id: UUID
    let lemma: String
    let homonym: String?
    let partOfSpeech: String?
    let sources: [Source]
    let spellings: [String]
    let forms: [Form]
    let senses: [Sense]
    let synonyms: [SynonymGroup]

    var title: String { [lemma, homonym?.nonblank].compactMap { $0 }.joined(separator: " ") }

    func attribution(source: String, locator: String) -> String {
        // A reverse synonym match can refer to a record outside this word's own sources.
        if let record = sources.first(where: { $0.source == source && $0.locator == locator })
            ?? sources.first(where: { $0.source == source }) {
            return record.attribution.nonblank ?? source
        }
        return source == "klyshka" ? "М. Клышка. Слоўнік сінонімаў і блізказначных слоў" : source
    }
}

struct TranslationPage: Decodable {
    struct Pagination: Decodable {
        let requestedPage: Int
        let upstreamCurrent: Int
        let upstreamTotal: Int
        let upstreamRelation: String
    }
    let query: String
    let items: [TranslationEntry]
    let suggestions: [String]
    let pagination: Pagination
}

struct TranslationEntry: Decodable, Identifiable {
    struct Source: Decodable {
        let dictionaryId: String
        let dictionaryName: String
        let articleId: String
    }
    struct Translation: Decodable {
        let number: Int?
        let text: String
        let examples: [String]
    }
    let word: String
    let grammar: String?
    let homonym: String?
    let alternativeWords: [String]
    let phrases: [String]
    let source: Source
    let translations: [Translation]

    var id: String { "\(source.dictionaryId)/\(source.articleId)/\(word)/\(homonym ?? "")" }
    var displayGrammar: String? {
        guard let grammar else { return nil }
        return String(grammar.drop(while: { $0 == "," || $0.isWhitespace })).nonblank
    }
    var title: String { [word, homonym?.nonblank].compactMap { $0 }.joined(separator: " ") }
}
