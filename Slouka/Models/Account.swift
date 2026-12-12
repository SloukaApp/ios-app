import Foundation

struct Tokens: Codable, Equatable, Sendable {
    let accessToken: String
    let refreshToken: String

    var deviceId: String? {
        let parts = accessToken.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return claims["device_id"] as? String
    }
}

struct Account: Codable, Equatable, Sendable {
    let sessionId: UUID
    let id: String
    let email: String
    var tokens: Tokens
}

struct Profile: Decodable {
    let id: String
    let email: String
}

struct Device: Codable, Identifiable {
    let id: String
    let lastAuthorizedAt: String
    let active: Bool
}

struct Page<Item: Codable>: Codable {
    let items: [Item]
    let total: Int
}

struct Message: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nonblank: String? { trimmed.isEmpty ? nil : self }
}
