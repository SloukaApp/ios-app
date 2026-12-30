import SwiftData
import SwiftUI

@main
struct SloukaQAApp: App {
    @State private var api = APIClient(baseURL: URL(string: "http://localhost:18765/api/v1/")!,
                                       storage: KeychainStorage(service: "com.slouka.qa.session"))
    @AppStorage("qa.dark") private var dark = false
    private let database = Result { try ModelContainer(for: CacheEntry.self) }

    var body: some Scene {
        WindowGroup {
            switch database {
            case .success(let container):
                QABench(api: api, dark: $dark)
                    .modelContainer(container)
                    .preferredColorScheme(dark ? .dark : .light)
            case .failure(let error):
                ContentUnavailableView("Не атрымалася адкрыць тэставае сховішча", systemImage: "externaldrive.badge.exclamationmark",
                                       description: Text(error.userMessage))
            }
        }
        .commands {
            CommandMenu("Sloŭka QA") {
                Button("Змяніць тэму") { dark.toggle() }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                Link("Адкрыць тэставую пошту", destination: QABench.inbox)
            }
        }
    }
}

private struct QABench: View {
    static let inbox = URL(string: "http://localhost:18766/")!
    let api: APIClient
    @Binding var dark: Bool
    @AppStorage("qa.legacyButtons") private var legacy = false
    @State private var size = 0

    var body: some View {
        GeometryReader { area in
            let wide = area.size.width >= 610
            let width = wide ? (size == 2 ? max(1, area.size.width - 220) : size == 1 ? 390.0 : 375.0) : area.size.width
            let layout = wide ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: 8))
            layout {
                ContentView(api: api)
                    .environment(\.horizontalSizeClass, width >= 600 ? .regular : .compact)
                    .frame(maxWidth: width,
                           maxHeight: wide && size != 2 ? (size == 1 ? 844 : 667) : .infinity)
                    .background(.background)
                    .clipShape(Rectangle())
                    .overlay { Rectangle().strokeBorder(.separator).allowsHitTesting(false) }
                controls(wide: wide)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private func controls(wide: Bool) -> some View {
        if wide {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Тэма", selection: $dark) {
                    Text("Светлая").tag(false)
                    Text("Цёмная").tag(true)
                }.pickerStyle(.segmented)
                Picker("Памер экрана", selection: $size) {
                    Text("375 × 667").tag(0)
                    Text("390 × 844").tag(1)
                    Text("Акно").tag(2)
                }.pickerStyle(.menu)
                Toggle("Ранейшы стыль кнопак", isOn: $legacy)
                Link("Тэставая пошта", destination: Self.inbox)
            }
            .frame(width: 200)
        } else {
            HStack {
                Button(dark ? "Светлая" : "Цёмная", systemImage: dark ? "sun.max" : "moon") { dark.toggle() }
                Spacer()
                Link("Тэставая пошта", destination: Self.inbox)
            }
            .padding(.horizontal).padding(.bottom, 4)
        }
    }
}

