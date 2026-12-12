import Foundation
import SwiftData

@Model
final class CacheEntry {
    @Attribute(.unique) var key: String
    var payload: Data

    init(key: String, payload: Data) {
        self.key = key
        self.payload = payload
    }
}

// Each value belongs to a server account. Lists, card details and practice runs have independent lifetimes.
@MainActor
struct LibraryCache {
    let context: ModelContext
    let accountId: String

    private func entry(_ name: String) throws -> CacheEntry? {
        let key = "\(accountId)/\(name)"
        var query = FetchDescriptor<CacheEntry>(predicate: #Predicate { $0.key == key })
        query.fetchLimit = 1
        return try context.fetch(query).first
    }

    func read<T: Decodable>(_ name: String, as: T.Type = T.self) throws -> T? {
        guard let entry = try entry(name) else { return nil }
        return try JSONDecoder().decode(T.self, from: entry.payload)
    }

    func write(_ value: some Encodable, to name: String) throws {
        let data = try JSONEncoder().encode(value)
        if let entry = try entry(name) {
            entry.payload = data
        } else {
            context.insert(CacheEntry(key: "\(accountId)/\(name)", payload: data))
        }
    }

    func removeTree(_ name: String) throws {
        let key = "\(accountId)/\(name)"
        let prefix = key + "/"
        let query = FetchDescriptor<CacheEntry>(predicate: #Predicate { $0.key == key || $0.key.starts(with: prefix) })
        for entry in try context.fetch(query) { context.delete(entry) }
    }

    func transaction(_ changes: () throws -> Void) throws {
        try context.transaction { try changes() }
    }
}
