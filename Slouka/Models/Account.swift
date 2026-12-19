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
    let onboardingCompleted: Bool?
    let timezone: String?
    let reminderTime: String?

    var reminderMinutes: Int {
        let parts = reminderTime?.split(separator: ":") ?? []
        guard parts.count >= 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0..<24).contains(hour), (0..<60).contains(minute) else { return 19 * 60 }
        return hour * 60 + minute
    }

    // At most 28 days keeps day-of-month IDs unique across month boundaries.
    func reminderDates(now: Date, lastPractice: Date?) throws -> [DateComponents] {
        guard let zone = TimeZone(identifier: timezone ?? "UTC") else {
            throw Message("Абярыце часавы пояс для напамінаў.")
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let reviewed = lastPractice.map { calendar.isDate($0, inSameDayAs: now) } ?? false
        let minutes = reminderMinutes
        return ((reviewed ? 1 : 0)..<28).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: now),
                  let target = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day),
                  target > now else { return nil }
            return calendar.dateComponents([.year, .month, .day, .hour, .minute, .calendar, .timeZone], from: target)
        }
    }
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

extension Error {
    var userMessage: String {
        if let message = self as? Message { return message.text }
        if let failure = self as? HTTPFailure { return failure.localizedDescription }
        if let error = self as? URLError {
            switch error.code {
            case .notConnectedToInternet: return "Няма злучэння з інтэрнэтам."
            case .timedOut: return "Час чакання адказу скончыўся. Паспрабуйце яшчэ раз."
            case .cannotParseResponse: return "Не атрымалася прачытаць адказ сервера."
            default: return "Не атрымалася злучыцца з серверам. Паспрабуйце яшчэ раз."
            }
        }
        if self is DecodingError { return "Не атрымалася прачытаць даныя." }
        if (self as NSError).domain == NSOSStatusErrorDomain { return "Не атрымалася атрымаць доступ да сховішча пароляў." }
        return "Адбылася памылка. Паспрабуйце яшчэ раз."
    }
}
