import Foundation
import XCTest

private actor ConcurrentServer: HTTPTransport {
    private(set) var rotations = 0

    func response(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url)
        let status: Int
        let json: String
        if url.lastPathComponent == "refresh" {
            rotations += 1
            try await Task.sleep(for: .milliseconds(30))
            status = 200
            json = #"{"access_token":"fresh","refresh_token":"rotated"}"#
        } else if request.value(forHTTPHeaderField: "Authorization") == "Bearer fresh" {
            status = 204
            json = ""
        } else {
            status = 401
            json = ""
        }
        return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

@MainActor
final class TokenRefreshTests: XCTestCase {
    func testConcurrentUnauthorizedResponsesShareOneRotation() async throws {
        let storage = MemoryStorage()
        let id = UUID()
        storage.account = Account(sessionId: id, id: "reader", email: "reader@example.org",
                                  tokens: Tokens(accessToken: "old", refreshToken: "refresh"))
        let server = ConcurrentServer()
        let api = APIClient(baseURL: URL(string: "https://example.invalid/api/v1/")!, transport: server, storage: storage)
        try api.restore()
        async let first = api.data("GET", "users/me", owner: id)
        async let second = api.data("GET", "decks/", owner: id)
        _ = try await (first, second)
        let count = await server.rotations
        XCTAssertEqual(count, 1)
        XCTAssertEqual(storage.account?.tokens.refreshToken, "rotated")
    }
}
