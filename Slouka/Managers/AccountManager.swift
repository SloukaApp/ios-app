import Foundation

extension Notification.Name {
    static let profileTimezoneChanged = Notification.Name("profileTimezoneChanged")
}

@MainActor
struct AccountManager {
    let api: APIClient

    func profile(_ account: Account) async throws -> Profile {
        let result: Profile = try await api.request("GET", "users/me", owner: account.sessionId)
        guard result.id == account.id else { throw URLError(.cannotParseResponse) }
        return result
    }

    func updateProfile(_ account: Account, timezone: String?, minutes: Int?) async throws -> Profile {
        struct Changes: Encodable {
            let timezone: String?
            let reminderTime: String?
        }
        let time = minutes.map { String(format: "%02d:%02d:00", $0 / 60, $0 % 60) }
        let body = try APIClient.body(Changes(timezone: timezone, reminderTime: time))
        let result: Profile = try await api.request("PATCH", "users/me", owner: account.sessionId, body: body)
        guard result.id == account.id else { throw URLError(.cannotParseResponse) }
        if timezone != nil {
            NotificationCenter.default.post(name: .profileTimezoneChanged, object: account.sessionId)
        }
        return result
    }

    func login(email: String, password: String, accepted: () async -> Void = {}) async throws {
        let tokens: Tokens = try await api.anonymous("auth/login", ["email": email.trimmed, "password": password])
        await accepted()
        try await api.identify(tokens)
    }

    func register(email: String, password: String, consent: Bool) async throws {
        struct Registration: Encodable {
            let email: String
            let password: String
            let consent: Bool
            let consentVersion = "1"
        }
        let _: EmptyResponse = try await api.anonymous("auth/register", Registration(email: email.trimmed, password: password, consent: consent))
    }

    func confirm(email: String, code: String) async throws -> Tokens {
        try await api.anonymous("auth/confirm-email", ["email": email.trimmed, "token": code])
    }

    func resend(email: String, password: String) async throws {
        let _: EmptyResponse = try await api.anonymous("auth/confirmations/resend", ["email": email.trimmed, "password": password])
    }

    func requestReset(email: String) async throws {
        let _: EmptyResponse = try await api.anonymous("auth/password-reset/request", ["email": email.trimmed])
    }

    func reset(email: String, code: String, password: String) async throws {
        let _: EmptyResponse = try await api.anonymous("auth/password-reset/confirm", ["email": email.trimmed, "code": code, "new_password": password])
    }

    func devices(_ account: Account) async throws -> [Device] {
        var items = [Device]()
        var offset = 0
        while true {
            let page: Page<Device> = try await api.request("GET", "auth/devices", owner: account.sessionId,
                query: [.init(name: "limit", value: "200"), .init(name: "offset", value: String(offset))])
            items.append(contentsOf: page.items.filter(\.active))
            offset += page.items.count
            if offset >= page.total || page.items.isEmpty { return items }
        }
    }

    func revoke(_ device: Device, account: Account) async throws {
        guard let current = account.tokens.deviceId, current != device.id else { throw Message("Каб выйсці на гэтай прыладзе, націсніце «Выйсці».") }
        do {
            _ = try await api.data("DELETE", "auth/devices/\(device.id)", owner: account.sessionId)
        } catch let failure as HTTPFailure where failure.status == 404 {}
    }

    func logout(_ account: Account, everywhere: Bool) async throws {
        _ = try await api.data("POST", everywhere ? "auth/logout-everywhere" : "auth/logout", owner: account.sessionId)
        try api.clear(account.sessionId)
    }

    func changePassword(_ current: String, new: String, account: Account) async throws {
        _ = try await api.data("POST", "auth/password", owner: account.sessionId,
                               body: APIClient.body(["current_password": current, "new_password": new]))
        try api.clear(account.sessionId)
        api.passwordChanged = true
    }
}
