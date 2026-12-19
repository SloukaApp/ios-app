import SwiftUI

extension View {
    func primaryActionStyle() -> some View { modifier(ActionButtonStyle(primary: true)) }
    func secondaryActionStyle() -> some View { modifier(ActionButtonStyle(primary: false)) }
}

private struct ActionButtonStyle: ViewModifier {
    let primary: Bool
    #if SLOUKA_QA
    @AppStorage("qa.legacyButtons") private var legacy = false
    #else
    private let legacy = false
    #endif

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *), !legacy {
            if primary { content.buttonStyle(.glassProminent) } else { content.buttonStyle(.glass) }
        } else {
            if primary { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
        }
        #else
        if primary { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
        #endif
    }
}

@MainActor @Observable
final class ActionState {
    private(set) var busy = false
    var error: String?

    func perform(_ action: @MainActor () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do { try await action() }
        catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            self.error = error.userMessage
        }
    }
}

struct ActionFeedback: View {
    let state: ActionState
    var body: some View {
        if state.busy { ProgressView().accessibilityLabel("Загрузка") }
        if let error = state.error {
            Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
        }
    }
}

struct AccountFieldGroup<Fields: View>: View {
    @ViewBuilder var fields: () -> Fields

    var body: some View {
        VStack(spacing: 0, content: fields)
            .textFieldStyle(.plain)
            .padding(.horizontal, 12)
            .background(Color(uiColor: .quaternarySystemFill), in: RoundedRectangle(cornerRadius: 10))
    }
}

extension EnvironmentValues {
    @Entry var libraryRowColor: Color? = nil
}

struct LibraryList<Rows: View>: View {
    @Environment(\.libraryRowColor) private var rowColor
    @ViewBuilder var rows: () -> Rows

    var body: some View {
        List { rows().listRowBackground(rowColor) }
    }
}

struct PasswordField: View {
    let title: String
    @Binding var value: String
    var newPassword = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false

    var body: some View {
        HStack {
            Group {
                if visible { TextField(title, text: $value) }
                else { SecureField(title, text: $value) }
            }
            .textContentType(newPassword ? .newPassword : .password)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            Button { visible.toggle() } label: {
                Image(systemName: "eye")
                    .overlay {
                        EyeSlash().trim(from: 0, to: visible ? 1 : 0)
                            .stroke(style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
                    .overlay {
                        EyeSlash().trim(from: 0, to: visible ? 1 : 0)
                            .stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: visible)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(visible ? "Схаваць пароль" : "Паказаць пароль")
        }
    }
}

private struct EyeSlash: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.width * 0.14, y: 0))
            path.addLine(to: CGPoint(x: rect.width * 0.86, y: rect.height))
        }
    }
}

struct PasswordRules {
    static func email(_ value: String) throws {
        guard value.trimmed.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil else {
            throw Message("Праверце адрас электроннай пошты. Ён мусіць змяшчаць знак @ і назву дамена.")
        }
    }

    static func newPassword(_ password: String, confirmation: String) throws {
        guard password.unicodeScalars.count >= 8, password.nonblank != nil else { throw Message("Пароль мусіць змяшчаць не менш за 8 знакаў.") }
        guard confirmation == password else { throw Message("Паролі не супадаюць.") }
    }

    static func code(_ code: String) throws {
        guard code.range(of: #"^[a-zA-Z0-9]{6}$"#, options: .regularExpression) != nil else {
            throw Message("Увядзіце 6 знакаў з ліста. Выкарыстоўвайце лацінскія літары і лічбы.")
        }
    }
}
