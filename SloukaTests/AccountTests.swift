import XCTest

@MainActor
final class AccountTests: XCTestCase {
    func testRemindersSkipPracticeInProfileZoneAcrossMonthBoundary() throws {
        let profile = Profile(id: "owner", email: "reader@example.org", onboardingCompleted: true,
                              timezone: "Europe/Minsk", reminderTime: "08:05:00")
        let now = try Date.ISO8601FormatStyle().parse("2026-01-31T22:00:00Z")
        let today = try profile.reminderDates(now: now, lastPractice: nil)
        XCTAssertEqual(today.count, 28)
        XCTAssertEqual(Set(today.compactMap(\.day)).count, 28)
        XCTAssertEqual(today.first?.date, try Date.ISO8601FormatStyle().parse("2026-02-01T05:05:00Z"))
        let afterPractice = try profile.reminderDates(now: now, lastPractice: now.addingTimeInterval(-60))
        XCTAssertEqual(afterPractice.count, 27)
        XCTAssertEqual(afterPractice.first?.day, 2)
    }

    func testReminderProfileUsesDefaultsAndRejectsDifferentAccount() async throws {
        let f = try Fixture([
            .init("GET", "users/me", 200, #"{"id":"owner","email":"reader@example.org","reminder_time":null,"timezone":null}"#),
            .init("GET", "users/me", 200, #"{"id":"other","email":"other@example.org"}"#)
        ])
        let manager = AccountManager(api: f.api)
        let profile = try await manager.profile(f.account)
        XCTAssertEqual(profile.reminderMinutes, 19 * 60)
        XCTAssertNil(profile.timezone)
        do {
            _ = try await manager.profile(f.account)
            XCTFail("Unexpected profile for another account")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .cannotParseResponse)
        }
        await f.server.verify()
    }

    func testReminderProfileSendsOnlyChangedFields() async throws {
        let response = #"{"id":"owner","email":"reader@example.org","timezone":"Europe/Minsk","reminder_time":"08:05:00"}"#
        let f = try Fixture([
            .init("PATCH", "users/me", 200, response) { request in
                XCTAssertEqual(try jsonBody(request) as? [String: String], ["timezone": "Europe/Minsk"])
            },
            .init("PATCH", "users/me", 200, response) { request in
                XCTAssertEqual(try jsonBody(request) as? [String: String], ["reminder_time": "08:05:00"])
            }
        ])
        let manager = AccountManager(api: f.api)
        let zone = try await manager.updateProfile(f.account, timezone: "Europe/Minsk", minutes: nil)
        XCTAssertEqual(zone.timezone, "Europe/Minsk")
        let time = try await manager.updateProfile(f.account, timezone: nil, minutes: 485)
        XCTAssertEqual(time.reminderMinutes, 485)
        await f.server.verify()
    }

    func testRegistrationConfirmationAndProfile() async throws {
        let f = try Fixture([
            .init("POST", "auth/register", 201) { request in
                let body = try jsonBody(request)
                XCTAssertEqual(body["consent_version"] as? String, "1")
                XCTAssertEqual(body["consent"] as? Bool, true)
                XCTAssertEqual(body["email"] as? String, "member@example.org")
            },
            .init("POST", "auth/confirmations/resend"),
            .init("POST", "auth/confirm-email", 200, #"{"access_token":"a","refresh_token":"r"}"#) { request in
                XCTAssertEqual(try jsonBody(request)["token"] as? String, "AB12CD")
            },
            .init("GET", "users/me", 200, #"{"id":"b","email":"member@example.org"}"#) { request in
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer a")
            }
        ])
        let manager = AccountManager(api: f.api)
        try await manager.register(email: " member@example.org ", password: "password", consent: true)
        try await manager.resend(email: "member@example.org", password: "password")
        let tokens = try await manager.confirm(email: "member@example.org", code: "AB12CD")
        try await f.api.identify(tokens)
        XCTAssertEqual(f.api.account?.id, "b")
        XCTAssertEqual(f.storage.account?.tokens.refreshToken, "r")
        await f.server.verify()
    }

    func testRefreshRetriesOnceAndPersistsRotation() async throws {
        let f = try Fixture([
            .init("GET", "decks/", 401),
            .init("POST", "auth/refresh", 200, #"{"access_token":"new","refresh_token":"rotated"}"#) { request in
                XCTAssertEqual(try jsonBody(request)["refresh_token"] as? String, "refresh")
            },
            .init("GET", "decks/", 200, #"{"items":[],"total":0}"#) { request in
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer new")
            }
        ])
        try await f.library.refreshDecks()
        XCTAssertEqual(f.storage.account?.tokens.refreshToken, "rotated")
        await f.server.verify()
    }

    func testWrongCurrentPasswordKeepsSessionAndRevokedRefreshClearsIt() async throws {
        let f = try Fixture([.init("POST", "auth/password", 401), .init("GET", "decks/", 401), .init("POST", "auth/refresh", 401)])
        do {
            try await AccountManager(api: f.api).changePassword("wrong", new: "longer-password", account: f.account)
            XCTFail("Expected an error")
        } catch let error as HTTPFailure { XCTAssertEqual(error.status, 401) }
        XCTAssertNotNil(f.api.account)
        do { try await f.library.refreshDecks(); XCTFail("Expected an error") }
        catch let error as HTTPFailure { XCTAssertEqual(error.status, 401) }
        XCTAssertNil(f.storage.account)
        await f.server.verify()
    }

    func testResetAndLogin() async throws {
        let f = try Fixture([.init("POST", "auth/password-reset/request", 202),
                             .init("POST", "auth/password-reset/confirm", 204) { request in
                                 XCTAssertEqual(try jsonBody(request)["new_password"] as? String, "replacement")
                             },
                             .init("POST", "auth/login", 200, #"{"access_token":"a","refresh_token":"r"}"#),
                             .init("GET", "users/me", 200, #"{"id":"b","email":"member@example.org"}"#),
                             .init("POST", "auth/logout", 204)])
        let manager = AccountManager(api: f.api)
        try await manager.requestReset(email: "member@example.org")
        try await manager.reset(email: "member@example.org", code: "A123BC", password: "replacement")
        try await manager.login(email: "member@example.org", password: "replacement")
        try await manager.logout(XCTUnwrap(f.api.account), everywhere: false)
        XCTAssertNil(f.api.account)
        await f.server.verify()
    }

    func testDevicesPaginationAndRevocation() async throws {
        let f = try Fixture([
            .init("GET", "auth/devices", 200, #"{"total":2,"items":[{"id":"other","last_authorized_at":"2026-01-01T10:00:00Z","active":true}]}"#),
            .init("GET", "auth/devices", 200, #"{"total":2,"items":[{"id":"old","last_authorized_at":"2026-01-01T10:00:00Z","active":false}]}"#),
            .init("DELETE", "auth/devices/other", 204),
            .init("POST", "auth/logout-everywhere", 204)
        ])
        let manager = AccountManager(api: f.api)
        var account = f.account
        account.tokens = Tokens(accessToken: "h.eyJkZXZpY2VfaWQiOiJjdXJyZW50In0.s", refreshToken: "r")
        let devices = try await manager.devices(account)
        XCTAssertEqual(devices.map(\.id), ["other"])
        try await manager.revoke(devices[0], account: account)
        try await manager.logout(account, everywhere: true)
        XCTAssertNil(f.storage.account)
        await f.server.verify()
    }
}
