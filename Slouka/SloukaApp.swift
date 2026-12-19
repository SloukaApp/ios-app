import SwiftData
import SwiftUI

#if !SLOUKA_QA
@main
struct SloukaApp: App {
    @State private var api = APIClient()
    private let database = Result { try ModelContainer(for: CacheEntry.self) }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-preview-auth") {
                AuthenticationView.preview
            } else {
                root
            }
            #else
            root
            #endif
        }
    }

    @ViewBuilder private var root: some View {
        switch database {
        case .success(let container):
            ContentView(api: api).modelContainer(container)
        case .failure(let error):
            ContentUnavailableView("Не атрымалася адкрыць лакальнае сховішча", systemImage: "externaldrive.badge.exclamationmark",
                                   description: Text(error.userMessage))
        }
    }
}

#endif

struct ContentView: View {
    let api: APIClient
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var restored = false
    @State private var home: Account?
    @State private var showAuth = true
    @State private var doorsOpen = false
    @State private var changingSession = false
    @State private var state = ActionState()

    var body: some View {
        ZStack {
            if !restored {
                VStack {
                    ActionFeedback(state: state)
                    if state.error != nil { Button("Паспрабаваць яшчэ раз") { Task { await restore() } } }
                }
            } else {
                if let home {
                    HomeView(api: api, account: home, cache: LibraryCache(context: context, accountId: home.id))
                        .id(home.sessionId)
                        .accessibilityHidden(showAuth)
                }
                if showAuth {
                    let useFade = reduced || api.passwordChanged
                    AuthenticationView(manager: AccountManager(api: api))
                        .environment(\.authDoorProgress, doorsOpen && !useFade ? 1 : 0)
                        .accessibilityHidden(api.passwordChanged)
                        .overlay {
                            if api.passwordChanged { PasswordReceipt { api.passwordChanged = false } }
                        }
                        .opacity(useFade && doorsOpen ? 0 : 1)
                }
            }
        }
        .allowsHitTesting(!changingSession)
        .task { if !restored { await restore() } }
        .onChange(of: api.account?.sessionId) { old, _ in
            if old != nil { PracticeReminder.cancel() }
        }
        .task(id: api.account?.sessionId) {
            if restored { await updateSession() }
        }
    }

    private func restore() async {
        await state.perform {
            try api.restore()
            home = api.account
            doorsOpen = home != nil
            showAuth = home == nil
            restored = true
        }
    }

    // Both screens stay mounted until the live header and form have finished travelling.
    private func updateSession() async {
        let account = api.account
        if let account {
            home = account
            guard showAuth else { return }
        } else {
            guard home != nil else { return }
            showAuth = true
        }
        changingSession = true
        defer { changingSession = false }
        do {
            try await Task.sleep(for: .milliseconds(20))
            let duration = reduced || api.passwordChanged ? 0.14 : 0.44
            await withCheckedContinuation { finished in
                withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: duration), completionCriteria: .removed) {
                    doorsOpen = account != nil
                } completion: {
                    finished.resume()
                }
            }
            try Task.checkCancellation()
            if account != nil { showAuth = false } else { home = nil }
        } catch {}
    }
}

extension EnvironmentValues {
    @Entry var authDoorProgress: CGFloat = 0
}
