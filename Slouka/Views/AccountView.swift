import SwiftUI

enum AccountDestination: String {
    case account, settings

    @MainActor @ViewBuilder func screen(account: Account, manager: AccountManager) -> some View {
        switch self {
        case .account: AccountView(account: account, manager: manager)
        case .settings: AppSettingsView(account: account, manager: manager)
        }
    }
}

struct AccountMenu: View {
    let account: Account
    let manager: AccountManager
    let select: (AccountDestination) -> Void
    @State private var signOut = false
    @State private var state = ActionState()

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(account.email, systemImage: "person.crop.circle.fill")
                .font(.subheadline.weight(.semibold)).padding(.vertical, 6)
            Divider()
            menuButton("Кіраванне ўліковым запісам", symbol: "person.crop.circle", target: .account)
            menuButton("Налады", symbol: "gearshape", target: .settings)
            Divider()
            Button(role: .destructive) { signOut = true } label: {
                Label("Выйсці", systemImage: "rectangle.portrait.and.arrow.right")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            if state.busy || state.error != nil { ActionFeedback(state: state) }
        }
        .buttonStyle(.borderless).padding(12).frame(idealWidth: 280, maxWidth: 320)
        .fixedSize(horizontal: false, vertical: true)
        .disabled(state.busy)
        .confirmationDialog("Выйсці на гэтай прыладзе?", isPresented: $signOut, titleVisibility: .visible) {
            Button("Скасаваць", role: .cancel) {}
            Button("Выйсці", role: .destructive) { Task { await state.perform { try await manager.logout(account, everywhere: false) } } }
        }
    }

    private func menuButton(_ title: String, symbol: String, target: AccountDestination) -> some View {
        Button { select(target) } label: {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
    }
}

private struct AccountView: View {
    let account: Account
    let manager: AccountManager
    var opening = OpeningTransition()

    var body: some View {
        Form {
            Section("Уліковы запіс Sloŭka") { Label(account.email, systemImage: "person.crop.circle.fill") }
            Section("Бяспека") {
                NavigationLink {
                    ChangePasswordView(account: account, manager: manager).openedFrom("password", in: opening.match)
                } label: {
                    Text("Змяніць пароль").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .opensScreen("password", in: opening.match)
                }
                NavigationLink {
                    DevicesView(account: account, manager: manager).openedFrom("sessions", in: opening.match)
                } label: {
                    Text("Сеансы").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .opensScreen("sessions", in: opening.match)
                }
            }
        }
        .navigationTitle("Уліковы запіс")
    }
}

private struct ChangePasswordView: View {
    let account: Account
    let manager: AccountManager
    @State private var current = ""
    @State private var password = ""
    @State private var repeatPassword = ""
    @State private var state = ActionState()

    var body: some View {
        Form {
            Section {
                PasswordTicket {
                    AccountFieldGroup {
                        PasswordField(title: "Бягучы пароль", value: $current).frame(minHeight: 48)
                        Divider()
                        PasswordField(title: "Новы пароль", value: $password, newPassword: true).frame(minHeight: 48)
                        Divider()
                        PasswordField(title: "Паўтарыце новы пароль", value: $repeatPassword, newPassword: true).frame(minHeight: 48)
                    }
                }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            } footer: { Text("Пасля змены пароля ўвайдзіце зноў на ўсіх прыладах.") }
            Button("Змяніць пароль") {
                Task {
                    await state.perform {
                        guard current.nonblank != nil else { throw Message("Увядзіце бягучы пароль.") }
                        try PasswordRules.newPassword(password, confirmation: repeatPassword)
                        do {
                            try await manager.changePassword(current, new: password, account: account)
                        } catch let failure as HTTPFailure where failure.detail == "Invalid credentials" {
                            throw Message("Няслушны бягучы пароль.")
                        }
                    }
                }
            }
            ActionFeedback(state: state)
        }.disabled(state.busy).navigationTitle("Змяніць пароль")
    }
}

private struct DevicesView: View {
    let account: Account
    let manager: AccountManager
    @State private var devices = [Device]()
    @State private var revoke: Device?
    @State private var everywhere = false
    @State private var state = ActionState()

    var body: some View {
        List {
            ForEach(devices) { device in
                let current = device.id == account.tokens.deviceId
                VStack(alignment: .leading, spacing: 4) {
                    Label(current ? "Гэтая прылада" : "Прылада \(device.id.prefix(8))",
                          systemImage: current ? "iphone.gen3" : "display")
                    Text("Апошні ўваход — \(displayTime(device.lastAuthorizedAt))").font(.caption).foregroundStyle(.secondary)
                }
                .swipeActions {
                    if !current && account.tokens.deviceId != nil { Button("Скончыць сеанс", role: .destructive) { revoke = device } }
                }
                .contextMenu {
                    if !current && account.tokens.deviceId != nil { Button("Скончыць сеанс", role: .destructive) { revoke = device } }
                }
            }
            if !state.busy && state.error == nil && devices.isEmpty { Text("Няма актыўных сеансаў.") }
            Button("Выйсці на ўсіх прыладах", role: .destructive) { everywhere = true }
            ActionFeedback(state: state)
            if state.error != nil { Button("Паспрабаваць яшчэ раз") { Task { await load() } } }
        }
        .disabled(state.busy)
        .task { await load() }.refreshable { await load() }
        .navigationTitle("Сеансы")
        .alert("Скончыць сеанс на гэтай прыладзе?", isPresented: Binding(get: { revoke != nil }, set: { if !$0 { revoke = nil } }), presenting: revoke) { device in
            Button("Скончыць сеанс", role: .destructive) {
                Task {
                    await state.perform {
                        try await manager.revoke(device, account: account)
                        devices.removeAll { $0.id == device.id }
                    }
                }
            }
            Button("Скасаваць", role: .cancel) {}
        }
        .confirmationDialog("Выйсці на ўсіх прыладах, у тым ліку на гэтай?", isPresented: $everywhere, titleVisibility: .visible) {
            Button("Скасаваць", role: .cancel) {}
            Button("Выйсці на ўсіх прыладах", role: .destructive) {
                Task { await state.perform { try await manager.logout(account, everywhere: true) } }
            }
        }
    }

    private func load() async { await state.perform { devices = try await manager.devices(account) } }

    private func displayTime(_ string: String) -> String {
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let date = (try? format.parse(string)) ?? (try? Date.ISO8601FormatStyle().parse(string))
        return date?.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(Locale(identifier: "be_BY"))) ?? string
    }
}

struct AppSettingsView: View {
    @Environment(\.replayOnboarding) private var replayOnboarding
    let account: Account
    let manager: AccountManager
    @AppStorage("flameMode") private var mode = "dynamic"
    @AppStorage("flameTransitions") private var transitions = true

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    ReminderView(account: account, manager: manager)
                } label: {
                    Label("Часавы пояс і напаміны", systemImage: "bell")
                }
            }
            Section("Агеньчык серыі") {
                Picker("Рэжым агеньчыка", selection: $mode) {
                    Text("Выключаны").tag("off")
                    Text("Статычны").tag("static")
                    Text("Дынамічны").tag("dynamic")
                }
                Toggle("Аднаразовыя пераходы", isOn: $transitions)
            }
            if let replayOnboarding {
                Button(action: replayOnboarding) {
                    Label("Паўтарыць знаёмства з праграмай", systemImage: "arrow.counterclockwise")
                }
            }
        }.navigationTitle("Налады")
    }
}
