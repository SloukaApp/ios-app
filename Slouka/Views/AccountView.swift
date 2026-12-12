import SwiftUI

enum AccountDestination: String {
    case account, settings

    @MainActor @ViewBuilder func screen(account: Account, manager: AccountManager) -> some View {
        switch self {
        case .account: AccountView(account: account, manager: manager)
        case .settings: AppSettingsView()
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
            menuButton("Manage account", symbol: "person.crop.circle", target: .account)
            menuButton("App settings", symbol: "gearshape", target: .settings)
            Divider()
            Button(role: .destructive) { signOut = true } label: {
                Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            if state.busy || state.error != nil { ActionFeedback(state: state) }
        }
        .buttonStyle(.borderless).padding(12).frame(idealWidth: 280, maxWidth: 320)
        .fixedSize(horizontal: false, vertical: true)
        .disabled(state.busy)
        .confirmationDialog("Sign out on this device?", isPresented: $signOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await state.perform { try await manager.logout(account, everywhere: false) } } }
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
    private var opening = OpeningTransition()

    var body: some View {
        Form {
            Section("Slouka account") { Label(account.email, systemImage: "person.crop.circle.fill") }
            Section("Security") {
                NavigationLink {
                    ChangePasswordView(account: account, manager: manager).openedFrom("password", in: opening.match)
                } label: {
                    Text("Change password").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .opensScreen("password", in: opening.match)
                }
                NavigationLink {
                    DevicesView(account: account, manager: manager).openedFrom("sessions", in: opening.match)
                } label: {
                    Text("Sessions").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .opensScreen("sessions", in: opening.match)
                }
            }
        }
        .navigationTitle("Account")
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
                        PasswordField(title: "Current password", value: $current).frame(minHeight: 48)
                        Divider()
                        PasswordField(title: "New password", value: $password, newPassword: true).frame(minHeight: 48)
                        Divider()
                        PasswordField(title: "Repeat new password", value: $repeatPassword, newPassword: true).frame(minHeight: 48)
                    }
                }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            } footer: { Text("You’ll need to log in again on all your devices.") }
            Button("Change password") {
                Task {
                    await state.perform {
                        guard current.nonblank != nil else { throw Message("Enter your current password.") }
                        try PasswordRules.newPassword(password, confirmation: repeatPassword)
                        try await manager.changePassword(current, new: password, account: account)
                    }
                }
            }
            ActionFeedback(state: state)
        }.disabled(state.busy).navigationTitle("Change password")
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
                    Label(current ? "This device" : "Device \(device.id.prefix(8))",
                          systemImage: current ? "iphone.gen3" : "display")
                    Text("Last authorized \(displayTime(device.lastAuthorizedAt))").font(.caption).foregroundStyle(.secondary)
                }
                .swipeActions {
                    if !current && account.tokens.deviceId != nil { Button("End session", role: .destructive) { revoke = device } }
                }
                .contextMenu {
                    if !current && account.tokens.deviceId != nil { Button("End session", role: .destructive) { revoke = device } }
                }
            }
            if !state.busy && state.error == nil && devices.isEmpty { Text("No active sessions.") }
            Button("Sign out on all devices", role: .destructive) { everywhere = true }
            ActionFeedback(state: state)
            if state.error != nil { Button("Try again") { Task { await load() } } }
        }
        .disabled(state.busy)
        .task { await load() }.refreshable { await load() }
        .navigationTitle("Sessions")
        .alert("End session on this device?", isPresented: Binding(get: { revoke != nil }, set: { if !$0 { revoke = nil } }), presenting: revoke) { device in
            Button("End session", role: .destructive) {
                Task {
                    await state.perform {
                        try await manager.revoke(device, account: account)
                        devices.removeAll { $0.id == device.id }
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Sign out on all devices, including this one?", isPresented: $everywhere, titleVisibility: .visible) {
            Button("Sign out on all devices", role: .destructive) {
                Task { await state.perform { try await manager.logout(account, everywhere: true) } }
            }
        }
    }

    private func load() async { await state.perform { devices = try await manager.devices(account) } }

    private func displayTime(_ string: String) -> String {
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let date = (try? format.parse(string)) ?? (try? Date.ISO8601FormatStyle().parse(string))
        return date?.formatted(date: .abbreviated, time: .shortened) ?? string
    }
}

struct AppSettingsView: View {
    @AppStorage("flameMode") private var mode = "dynamic"
    @AppStorage("flameTransitions") private var transitions = true

    var body: some View {
        Form {
            Section("Streak flame") {
                Picker("Flame mode", selection: $mode) {
                    Text("Off").tag("off")
                    Text("Static").tag("static")
                    Text("Dynamic").tag("dynamic")
                }
                Toggle("One-shot transitions", isOn: $transitions)
            }
        }.navigationTitle("App settings")
    }
}
