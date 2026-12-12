import Foundation
import Observation

struct HTTPFailure: LocalizedError {
    let status: Int
    let detail: String?
    let bearerChallenge: Bool

    var errorDescription: String? {
        if let detail { return detail }
        switch status {
        case 401: return "Check your credentials and try again."
        case 404: return "This item is no longer available."
        case 429: return "Too many attempts. Please try again later."
        default: return "The server could not complete this request (HTTP \(status))."
        }
    }
}

struct EmptyResponse: Decodable {}

@MainActor @Observable
final class APIClient {
    private(set) var account: Account?
    var passwordChanged = false
    private let baseURL: URL
    private let transport: any HTTPTransport
    private let storage: AccountStorage
    private var refreshing: (id: UUID, task: Task<Tokens, Error>)?

    init(baseURL: URL = URL(string: "https://api.slouka.csmmark.me/api/v1/")!,
         transport: any HTTPTransport = URLSession.shared, storage: AccountStorage = KeychainStorage()) {
        self.baseURL = baseURL
        self.transport = transport
        self.storage = storage
    }

    func restore() throws { account = try storage.read() }

    func identify(_ tokens: Tokens) async throws {
        guard !tokens.accessToken.isEmpty, !tokens.refreshToken.isEmpty else { throw URLError(.cannotParseResponse) }
        let profile: Profile = try await decode(exchange("GET", "users/me", bearer: tokens.accessToken))
        let session = Account(sessionId: UUID(), id: profile.id, email: profile.email, tokens: tokens)
        try storage.write(session)
        account = session
    }

    func clear(_ id: UUID) throws {
        guard account?.sessionId == id else { throw CancellationError() }
        try storage.write(nil)
        refreshing?.task.cancel()
        refreshing = nil
        account = nil
    }

    static func body(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return try encoder.encode(value)
    }

    func anonymous<T: Decodable>(_ path: String, _ body: some Encodable) async throws -> T {
        try await decode(exchange("POST", path, body: Self.body(body)))
    }

    func request<T: Decodable>(_ method: String, _ path: String, owner: UUID,
                               body: Data? = nil, query: [URLQueryItem] = []) async throws -> T {
        try await decode(data(method, path, owner: owner, body: body, query: query))
    }

    func data(_ method: String, _ path: String, owner: UUID, body: Data? = nil,
              query: [URLQueryItem] = []) async throws -> Data {
        guard let initial = account, initial.sessionId == owner else { throw CancellationError() }
        let result: Data
        do {
            result = try await exchange(method, path, body: body, query: query, bearer: initial.tokens.accessToken)
        } catch let failure as HTTPFailure where failure.status == 401 && (path != "auth/password" || failure.bearerChallenge) {
            let fresh = try await refresh(initial)
            guard account?.sessionId == owner else { throw CancellationError() }
            result = try await exchange(method, path, body: body, query: query, bearer: fresh.accessToken)
        }
        guard account?.sessionId == owner else { throw CancellationError() }
        return result
    }

    private func refresh(_ initial: Account) async throws -> Tokens {
        guard let current = account, current.sessionId == initial.sessionId else { throw CancellationError() }
        if current.tokens != initial.tokens { return current.tokens }
        if let refreshing, refreshing.id == initial.sessionId {
            return try await refreshing.task.value
        }
        let task = Task<Tokens, Error> {
            defer { if self.refreshing?.id == initial.sessionId { self.refreshing = nil } }
            do {
                let tokens: Tokens = try await anonymous("auth/refresh", ["refresh_token": initial.tokens.refreshToken])
                guard var active = account, active.sessionId == initial.sessionId else { throw CancellationError() }
                guard !tokens.accessToken.isEmpty, !tokens.refreshToken.isEmpty else { throw URLError(.cannotParseResponse) }
                active.tokens = tokens
                try storage.write(active)
                account = active
                return tokens
            } catch let failure as HTTPFailure where failure.status == 401 {
                try clear(initial.sessionId)
                throw failure
            }
        }
        refreshing = (initial.sessionId, task)
        return try await task.value
    }

    private func exchange(_ method: String, _ path: String, body: Data? = nil,
                          query: [URLQueryItem] = [], bearer: String? = nil) async throws -> Data {
        var parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        parts.path += path
        parts.queryItems = query.isEmpty ? nil : query
        guard let url = parts.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        let (data, http) = try await transport.response(for: request)
        guard (200..<300).contains(http.statusCode) else {
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            throw HTTPFailure(status: http.statusCode, detail: json?["detail"] as? String,
                              bearerChallenge: http.value(forHTTPHeaderField: "WWW-Authenticate")?.lowercased().contains("bearer") == true)
        }
        return data
    }

    func decode<T: Decodable>(_ data: Data) throws -> T {
        if T.self == EmptyResponse.self {
            return try JSONDecoder().decode(T.self, from: Data("{}".utf8))
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }
}
