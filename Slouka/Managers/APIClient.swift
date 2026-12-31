import Foundation
import Observation

struct HTTPFailure: LocalizedError {
    let status: Int
    let detail: String?
    let bearerChallenge: Bool

    var errorDescription: String? {
        switch detail {
        case "Invalid credentials": return "Няслушны адрас электроннай пошты або пароль."
        case "Invalid password": return "Пароль мусіць змяшчаць не менш за 8 знакаў."
        case "Email already registered": return "Гэты адрас пошты ўжо зарэгістраваны."
        case "Account unavailable": return "Уліковы запіс недаступны."
        case "Invalid or missing access token", "Invalid refresh token": return "Увайдзіце яшчэ раз."
        case "Invalid email confirmation", "Invalid password reset code":
            return "Няслушны або пратэрмінаваны код. Увядзіце код з апошняга ліста ці запытайце новы."
        case "Password reset temporarily unavailable": return "Скід пароля часова недаступны."
        case "Email confirmation required": return "Пацвердзіце адрас электроннай пошты."
        case "Active device limit reached": return "Зашмат актыўных прылад. Выйдзіце з уліковага запісу на адной з іх."
        case "Device not found": return "Прылада не знойдзена."
        case "Confirmation cannot be resent yet or email is already confirmed":
            return "Магчыма, адрас ужо пацверджаны. Паспрабуйце ўвайсці або запытайце новы код пазней."
        case "Confirmation saved but email could not be queued; request a new confirmation after the cooldown":
            return "Не атрымалася адправіць ліст. Запытайце новы код крыху пазней."
        case "Authorization conflict; retry the operation": return "Памылка аўтарызацыі. Паспрабуйце яшчэ раз."
        case "Word not found": return "Слова не знойдзена. Паспрабуйце выканаць пошук нанова."
        case "Dictionary service unavailable", "Search cache unavailable":
            return "Слоўнік часова недаступны. Паспрабуйце пазней."
        case "Invalid dictionary response":
            return "Не атрымалася выканаць пошук. Паспрабуйце пазней."
        case "Session or card not found": return "Не атрымалася знайсці сеанс практыкі або картку."
        case "Conflicting review": return "Не атрымалася захаваць ацэнку. Магчыма, вы ўжо ацанілі гэтую картку."
        case "Deck not found": return "Калода не знойдзена."
        case "A deck with this name already exists": return "Калода з такой назвай ужо ёсць. Абярыце іншую назву."
        case "Invalid deck name": return "Праверце назву калоды. У ёй мусіць быць ад 1 да 100 знакаў."
        case "Card content not found": return "Змесціва карткі не знойдзена."
        case "A card with this word already exists": return "Гэтае слова ўжо ёсць у абранай калодзе."
        case "Invalid card content": return "Праверце змесціва карткі."
        default: break
        }
        switch status {
        case 401: return "Праверце звесткі для ўваходу і паспрабуйце яшчэ раз."
        case 404: return "Гэты элемент больш недаступны."
        case 422: return "Праверце ўведзеныя звесткі."
        case 429: return "Зашмат спроб. Паспрабуйце пазней."
        default: return "Сервер не змог выканаць запыт (HTTP \(status))."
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
        // Form-style query parsers interpret a literal plus as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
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
