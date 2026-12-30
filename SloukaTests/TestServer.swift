import Foundation
import SwiftData
import XCTest

actor TestServer: HTTPTransport {
    struct Reply: Sendable {
        let method: String
        let path: String
        let status: Int
        let json: String
        let check: @Sendable (URLRequest) async throws -> Void

        init(_ method: String, _ path: String, _ status: Int = 200, _ json: String = "",
             check: @escaping @Sendable (URLRequest) async throws -> Void = { _ in }) {
            self.method = method
            self.path = path
            self.status = status
            self.json = json
            self.check = check
        }
    }

    private var replies: [Reply]
    init(_ replies: [Reply]) { self.replies = replies }

    func response(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard !replies.isEmpty else { XCTFail("Unexpected request"); throw URLError(.badURL) }
        let next = replies.removeFirst()
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(request.httpMethod, next.method)
        XCTAssertEqual(url.path(percentEncoded: false), "/api/v1/" + next.path)
        try await next.check(request)
        if next.status == 0 { throw URLError(.networkConnectionLost) }
        return (Data(next.json.utf8), HTTPURLResponse(url: url, statusCode: next.status, httpVersion: nil, headerFields: nil)!)
    }

    func verify() { XCTAssertTrue(replies.isEmpty, "Unsent requests: \(replies.map(\.path))") }
}

final class MemoryStorage: AccountStorage {
    var account: Account?
    func read() -> Account? { account }
    func write(_ account: Account?) { self.account = account }
}

@MainActor
struct Fixture {
    let account = Account(sessionId: UUID(), id: "owner", email: "reader@example.org",
                          tokens: Tokens(accessToken: "old", refreshToken: "refresh"))
    let server: TestServer
    let storage = MemoryStorage()
    let api: APIClient
    let container: ModelContainer
    let library: LibraryManager

    init(_ replies: [TestServer.Reply]) throws {
        server = TestServer(replies)
        storage.account = account
        api = APIClient(baseURL: URL(string: "https://example.invalid/api/v1/")!, transport: server, storage: storage)
        try api.restore()
        container = try ModelContainer(for: CacheEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = LibraryManager(api: api, account: account, cache: LibraryCache(context: container.mainContext, accountId: account.id))
    }

    static let card = #"{"id":"c","word":"я́блык","is_new":true,"meanings":[{"id":"m","definition":"Плод.","dictionary_name":"Слоўнік","examples":[{"id":"e","text":"Спелы яблык."}]}],"note":null}"#
    static let session = #"{"id":"s","deck_id":"d","mode":"forward","finished_at":null,"cards":[{"id":"sc","card_id":"c","position":1,"grade":null,"content":{"word":"я́блык","definitions":["Плод."]}}],"answered":0,"successful":0}"#
}

func jsonBody(_ request: URLRequest) throws -> [String: Any] {
    try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
}

extension Fixture {
    // Synthetic API contracts shared with SloukaApp/backend tests/fixtures/words.
    static func dictionary(_ name: String) throws -> String {
        let url = try XCTUnwrap(Bundle(for: SearchTests.self).url(forResource: name, withExtension: "json", subdirectory: "Words"))
        return try String(contentsOf: url, encoding: .utf8)
    }
}

func parameters(_ request: URLRequest) throws -> [String: String] {
    let url = try XCTUnwrap(request.url)
    let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
}
