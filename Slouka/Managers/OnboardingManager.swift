import Foundation
import Observation

@MainActor @Observable
final class OnboardingManager {
    enum Step: Int, CaseIterable {
        case welcome, decks, dictionary, practice, streak
    }

    private(set) var step: Step?
    private let api: APIClient
    private let account: Account
    private let defaults: UserDefaults
    private var pendingKey: String { "onboarding.pending.\(account.id)" }
    private var replaying = false
    private var syncing = false

    init(api: APIClient, account: Account, defaults: UserDefaults = .standard) {
        self.api = api
        self.account = account
        self.defaults = defaults
    }

    func resume(_ profile: Profile) async {
        guard api.account?.sessionId == account.sessionId, profile.id == account.id else { return }
        if profile.onboardingCompleted == true {
            defaults.removeObject(forKey: pendingKey)
        } else if defaults.bool(forKey: pendingKey) {
            await sync()
        } else if profile.onboardingCompleted == false, step == nil, !replaying {
            step = .welcome
        }
    }

    func replay() {
        if step == nil { replaying = true }
        step = .welcome
    }

    func visit(_ target: Step) {
        if step != nil { step = target }
    }

    func advance() async {
        guard let current = step else { return }
        if let next = Step(rawValue: current.rawValue + 1) {
            step = next
        } else {
            await finish()
        }
    }

    func finish() async {
        guard step != nil else { return }
        step = nil
        guard !replaying, api.account?.sessionId == account.sessionId else { return }
        // Dismiss immediately, even offline. Retry on the next foreground profile refresh.
        defaults.set(true, forKey: pendingKey)
        await sync()
    }

    private func sync() async {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        if let profile: Profile = try? await api.request("POST", "users/me/onboarding", owner: account.sessionId),
           profile.id == account.id, profile.onboardingCompleted == true {
            defaults.removeObject(forKey: pendingKey)
        }
    }
}
