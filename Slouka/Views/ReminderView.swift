import SwiftUI
import UserNotifications

@MainActor
enum PracticeReminder {
    private static let identifiers = (1...31).map { "daily-practice-\($0)" }
    private static var revision = UUID()

    static func enabledKey(_ account: Account) -> String { "dailyPractice.\(account.id)" }

    nonisolated static func permissionDenied() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .denied
    }

    static func cancel() {
        revision = UUID()
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    static func reviewed(account: Account) {
        let defaults = UserDefaults.standard
        let now = Date.now
        defaults.set(now, forKey: "lastPractice.\(account.id)")
        guard defaults.bool(forKey: enabledKey(account)) else { return }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: defaults.string(forKey: "practiceZone.\(account.id)") ?? "UTC") ?? .gmt
        let today = identifiers[calendar.component(.day, from: now) - 1]
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [today])
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    static func schedule(_ profile: Profile) async throws {
        let defaults = UserDefaults.standard
        let last = defaults.object(forKey: "lastPractice.\(profile.id)") as? Date
        let dates = try profile.reminderDates(now: .now, lastPractice: last)
        defaults.set(profile.timezone ?? "UTC", forKey: "practiceZone.\(profile.id)")
        let content = UNMutableNotificationContent()
        content.title = "Час для практыкі"
        content.body = "Зазірніце ў Sloŭka і паўтарыце карткі."
        content.sound = .default

        let center = UNUserNotificationCenter.current()
        revision = UUID()
        let current = revision
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        do {
            for components in dates {
                guard current == revision else { throw CancellationError() }
                guard let day = components.day else { continue }
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                let request = UNNotificationRequest(identifier: identifiers[day - 1], content: content, trigger: trigger)
                try await center.add(request)
            }
        } catch {
            if revision == current { cancel() }
            throw error
        }
    }
}

extension AccountManager {
    func syncReminder(_ profile: Profile, account: Account) async {
        guard api.account?.sessionId == account.sessionId, profile.id == account.id,
              UserDefaults.standard.bool(forKey: PracticeReminder.enabledKey(account)) else { return }
        try? await PracticeReminder.schedule(profile)
    }
}

struct ReminderView: View {
    let account: Account
    let manager: AccountManager
    @Environment(\.scenePhase) private var phase
    @AppStorage private var enabled: Bool
    @State private var profile: Profile?
    @State private var timezone = "UTC"
    @State private var minutes = 19 * 60
    @State private var blocked = false
    @State private var state = ActionState()

    init(account: Account, manager: AccountManager) {
        self.account = account
        self.manager = manager
        _enabled = AppStorage(wrappedValue: false, PracticeReminder.enabledKey(account))
    }

    var body: some View {
        Form {
            if profile != nil {
                Section {
                    NavigationLink {
                        TimezoneList(selection: $timezone)
                    } label: {
                        LabeledContent("Часавы пояс", value: timezone)
                    }
                    Button("Як на прыладзе (\(TimeZone.current.identifier))") { timezone = TimeZone.current.identifier }
                        .disabled(timezone == TimeZone.current.identifier)
                } footer: {
                    Text("Часавы пояс вызначае пачатак дня для статыстыкі і напамінаў.")
                }
            }
            Section {
                Toggle("Штодзённы напамін", isOn: Binding(get: { enabled }, set: { value in
                    Task { await setEnabled(value) }
                })).disabled(profile == nil && !enabled)
                if enabled && profile != nil {
                    DatePicker("Час", selection: time, displayedComponents: .hourAndMinute)
                        .environment(\.timeZone, .gmt)
                }
                if blocked, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    Link("Дазволіць апавяшчэнні ў наладах iOS", destination: url)
                }
            } footer: {
                Text("Напаміны ўключаюцца асобна на кожнай прыладзе. Час і часавы пояс захоўваюцца ва ўліковым запісе.")
            }
            if let profile {
                Button("Захаваць змены") { Task { await save(profile) } }
                    .disabled((profile.timezone ?? "UTC") == timezone && profile.reminderMinutes == minutes)
            }
            ActionFeedback(state: state)
            if state.error != nil && profile == nil {
                Button("Паспрабаваць яшчэ раз") { Task { await load() } }
            }
        }
        .navigationTitle("Часавы пояс і напаміны")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(state.busy)
        .task { if profile == nil { await load() } }
        .task(id: phase) {
            if phase == .active {
                blocked = await PracticeReminder.permissionDenied()
            }
        }
    }

    // Keep the picker's wall time independent of the device zone and DST transitions.
    private var time: Binding<Date> {
        Binding(get: { Date(timeIntervalSinceReferenceDate: Double(minutes * 60)) }, set: {
            let parts = Calendar(identifier: .gregorian).dateComponents(in: .gmt, from: $0)
            if let hour = parts.hour, let minute = parts.minute { minutes = hour * 60 + minute }
        })
    }

    private func load() async {
        await state.perform {
            let current = try await manager.profile(account)
            try await apply(current)
        }
    }

    private func save(_ current: Profile) async {
        await state.perform {
            let zone = timezone == (current.timezone ?? "UTC") ? nil : timezone
            let time = minutes == current.reminderMinutes ? nil : minutes
            let saved = try await manager.updateProfile(account, timezone: zone, minutes: time)
            try await apply(saved)
        }
    }

    private func apply(_ current: Profile) async throws {
        profile = current
        timezone = current.timezone ?? "UTC"
        minutes = current.reminderMinutes
        if enabled { try await PracticeReminder.schedule(current) }
    }

    private func setEnabled(_ value: Bool) async {
        await state.perform {
            guard manager.api.account?.sessionId == account.sessionId else { return }
            guard value else {
                enabled = false
                if let profile { minutes = profile.reminderMinutes }
                PracticeReminder.cancel()
                return
            }
            guard let profile else { return }
            let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            blocked = !allowed
            guard allowed, manager.api.account?.sessionId == account.sessionId else { return }
            try await PracticeReminder.schedule(profile)
            enabled = true
        }
    }
}

private struct TimezoneList: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private static let zones = Set(TimeZone.knownTimeZoneIdentifiers + ["UTC"]).sorted()

    var body: some View {
        List(Self.zones.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }, id: \.self) { zone in
            Button {
                selection = zone
                dismiss()
            } label: {
                HStack {
                    Text(zone)
                    Spacer()
                    if zone == selection { Image(systemName: "checkmark") }
                }.contentShape(Rectangle())
            }
        }
        .searchable(text: $query, prompt: "Пошук часавога пояса")
        .navigationTitle("Часавы пояс")
    }
}
