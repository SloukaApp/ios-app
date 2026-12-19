import XCTest

@MainActor
final class OnboardingTests: XCTestCase {
    private let incomplete = #"{"id":"owner","email":"reader@example.org","onboarding_completed":false}"#
    private let complete = #"{"id":"owner","email":"reader@example.org","onboarding_completed":true}"#

    func testWalkthroughCompletesOnceAndReplayIsLocal() async throws {
        let f = try Fixture([
            .init("GET", "users/me", 200, incomplete),
            .init("POST", "users/me/onboarding", 200, complete) { request in
                XCTAssertNil(request.httpBody)
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer old")
            }
        ])
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tour = OnboardingManager(api: f.api, account: f.account, defaults: defaults)
        let profile = try await AccountManager(api: f.api).profile(f.account)
        await tour.resume(profile)
        for step in OnboardingManager.Step.allCases {
            XCTAssertEqual(tour.step, step)
            await tour.advance()
        }
        XCTAssertNil(tour.step)
        tour.replay()
        XCTAssertEqual(tour.step, .welcome)
        tour.visit(.dictionary)
        XCTAssertEqual(tour.step, .dictionary)
        await tour.finish()
        XCTAssertNil(tour.step)
        await f.server.verify()
    }

    func testOfflineSkipRetriesOnResumeWithoutShowingAgain() async throws {
        let f = try Fixture([
            .init("POST", "users/me/onboarding", 0),
            .init("POST", "users/me/onboarding", 200, complete)
        ])
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let profile: Profile = try f.api.decode(Data(incomplete.utf8))
        let tour = OnboardingManager(api: f.api, account: f.account, defaults: defaults)
        await tour.resume(profile)
        await tour.finish()
        XCTAssertNil(tour.step)
        let restored = OnboardingManager(api: f.api, account: f.account, defaults: defaults)
        await restored.resume(profile)
        XCTAssertNil(restored.step)
        await f.server.verify()
    }

    func testCompletedOrExpiredSessionDoesNotStartTour() async throws {
        let f = try Fixture([])
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tour = OnboardingManager(api: f.api, account: f.account, defaults: defaults)
        await tour.resume(try f.api.decode(Data(complete.utf8)))
        XCTAssertNil(tour.step)
        try f.api.clear(f.account.sessionId)
        await tour.resume(try f.api.decode(Data(incomplete.utf8)))
        XCTAssertNil(tour.step)
        await f.server.verify()
    }
}
