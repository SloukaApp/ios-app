import SwiftUI

struct AuthenticationView: View {
    private enum Field: Hashable { case email, password, repeated, code }
    private enum Step: Hashable {
        case login, register, confirm, requestReset, reset
        var entry: Self {
            switch self {
            case .confirm: .register
            case .reset: .requestReset
            default: self
            }
        }

        var title: String {
            switch self {
            case .login: "Увайсці"
            case .register: "Стварыць уліковы запіс"
            case .confirm: "Пацвердзіце адрас пошты"
            case .requestReset, .reset: "Скінуць пароль"
            }
        }
    }

    private let panelCornerRadius: CGFloat = 24
    let manager: AccountManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.authDoorProgress) private var doorProgress
    @State private var returningToLogin = false
    @State private var shine: CGFloat = 0
    @State private var signature: CGFloat = 0
    @FocusState private var field: Field?
    @State private var buttonFrames = [Step: CGRect]()
    @State private var origin: CGRect?
    @State private var open = false
    @State private var stamped = false
    @State private var resetFold: CGFloat = 0
    @State private var travel: CGFloat = 0
    @State private var edition = 0
    @State private var scrollRequest = 0
    @State private var invalidAttempt = 0
    @State private var acceptedTokens: Tokens?
    @State private var step = Step.login
    @State private var email = ""
    @State private var password = ""
    @State private var repeated = ""
    @State private var code = ""
    @State private var consent = false
    @State private var notice: String?
    @State private var state = ActionState()

    var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                ZStack {
                    ZStack {
                        form(in: viewport)
                            .id(step)
                            .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                            .zIndex(step == step.entry ? 0 : 1)
                    }
                    .id(step.entry)
                    .transition(stepTransition(in: viewport.frame(in: .global)))
                    .zIndex(step == .login ? 0 : 1)
                }
                .onChange(of: viewport.size.height) { old, new in
                    if new < old, let field { proxy.scrollTo(field, anchor: .center) }
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: field) { _, field in
                    if let field { proxy.scrollTo(field, anchor: .center) }
                }
                .onChange(of: scrollRequest) { _, _ in proxy.scrollTo("stationery", anchor: .top) }
                .disabled(state.busy)
            }
        }
        .onAppear {
            if manager.api.passwordChanged { notice = "Пароль зменены. Увайдзіце з новым паролем." }
        }
    }

    private func stepTransition(in viewport: CGRect) -> AnyTransition {
        guard !reduceMotion, step != .login else { return .opacity }
        if let origin, viewport.width > 0, viewport.height > 0 {
            return .modifier(active: FormOrigin(rect: origin, viewport: viewport, progress: 0),
                             identity: FormOrigin(rect: origin, viewport: viewport, progress: 1))
        }
        return .move(edge: .trailing)
    }

    private func form(in viewport: GeometryProxy) -> some View {
        let panel = UnevenRoundedRectangle(topLeadingRadius: panelCornerRadius, topTrailingRadius: panelCornerRadius)
        let headerTravel = viewport.safeAreaInsets.top + panelCornerRadius
        let doorProgress = self.doorProgress
        let recovery = step == .requestReset || step == .reset
        return VStack(spacing: 0) {
            GeometryReader { area in
                ScrollView {
                    VStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                if step != .login {
                                    Button {
                                        switch step {
                                        case .reset: move(to: .requestReset)
                                        case .confirm: move(to: .register)
                                        default: move(to: .login)
                                        }
                                    } label: {
                                        Image(systemName: "chevron.backward").frame(minWidth: 28, minHeight: 32)
                                    }
                                    .secondaryActionStyle().buttonBorderShape(.circle)
                                    .accessibilityLabel("Назад")
                                }
                            }.frame(minHeight: 44)
                            Text(step.title)
                                .font(.largeTitle.bold())
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityHeading(.h1)
                        }
                        .padding(.horizontal, 16).padding(.bottom, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background {
                            Color(uiColor: .systemBackground)
                                .overlay { AuthHeaderPattern(symbols: recovery ? ["envelope.fill", "lock.rotation", "key.fill"] : ["key.horizontal.fill", "lock.fill", "person.fill"]) }
                                .padding(.bottom, -panelCornerRadius)
                                .ignoresSafeArea(.container, edges: .top)
                        }
                        .visualEffect { header, geometry in
                            header.offset(y: -(geometry.size.height + headerTravel) * doorProgress)
                        }
                        formContents(height: viewport.size.height)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .background(Color(uiColor: .systemGroupedBackground), in: panel)
                            .offset(y: viewport.size.height * doorProgress)
                    }
                    .frame(minHeight: area.size.height, alignment: .top)
                }
                .scrollClipDisabled()
            }
            bottomAction.background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea(.container, edges: .bottom))
                .offset(y: (viewport.size.height + viewport.safeAreaInsets.bottom) * doorProgress)
        }
        .clipped()
    }

    private func formContents(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if step == .login || step == .register {
                Text(step == .login ? "Увайдзіце ў Sloŭka, каб вучыць словы." : "Стварыце ўліковы запіс за два крокі.")
                    .font(.subheadline).padding(.horizontal, 6)
                ClubCard(registration: step == .register, signature: signature, shine: shine, animateArrival: !returningToLogin) {
                    AccountFieldGroup {
                        emailField.frame(minHeight: 48)
                        Divider()
                        passwordField("Пароль", value: $password, new: step == .register, field: .password)
                            .frame(minHeight: 48)
                        if step == .register {
                            Divider()
                            passwordField("Паўтарыце пароль", value: $repeated, new: true, field: .repeated)
                                .frame(minHeight: 48)
                        }
                    }
                    if step == .login {
                        Button("Забылі пароль?") { move(to: .requestReset) }
                            .background { trackButton(.requestReset) }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    } else {
                        Divider()
                        Toggle("Даю згоду на выкарыстанне маёй электроннай пошты для кіравання ўліковым запісам у Sloŭka.", isOn: $consent)
                            .toggleStyle(.switch)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .id("stationery")
                if step == .login {
                    Divider()
                    Button { move(to: .register) } label: {
                        Text("Стварыць уліковы запіс").frame(maxWidth: .infinity)
                    }
                    .secondaryActionStyle().controlSize(.large)
                    .background { trackButton(.register) }
                }
            } else if step == .requestReset {
                Text("Увядзіце адрас пошты, каб атрымаць код для скіду пароля.")
                    .font(.subheadline).padding(.horizontal, 6)
                recoveryCard {
                    Label("Электронная пошта", systemImage: "envelope").font(.headline)
                    AccountFieldGroup { emailField.frame(minHeight: 48) }
                }
                .scaleEffect(x: 1 - resetFold * 0.06, y: 1 - resetFold * 0.55)
                .opacity(1 - resetFold)
                .overlay {
                    EnvelopeFront(openness: 0, pocket: 76)
                        .scaleEffect(y: 0.84 + resetFold * 0.16)
                        .opacity(resetFold)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                .id("stationery")
            } else {
                letter(height: height)
                    .frame(maxWidth: 420)
                    .frame(maxWidth: .infinity)
                    .id("stationery")
                if step == .reset {
                    HStack {
                        Button("Змяніць адрас") { move(to: .requestReset) }
                        Spacer()
                        Button("Запытаць новы код") {
                            Task { await state.perform { try await manager.requestReset(email: email); await replaceLetter() } }
                        }
                    }.font(.subheadline)
                    recoveryCard {
                        AccountFieldGroup {
                            passwordField("Новы пароль", value: $password, new: true, field: .password)
                                .frame(minHeight: 48)
                            Divider()
                            passwordField("Паўтарыце пароль", value: $repeated, new: true, field: .repeated)
                                .frame(minHeight: 48)
                        }
                    }
                }
            }
            if let notice { Text(notice).font(.subheadline).foregroundStyle(.secondary) }
            ActionFeedback(state: state)
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity)
    }

    private func recoveryCard<Fields: View>(@ViewBuilder _ fields: () -> Fields) -> some View {
        VStack(alignment: .leading, spacing: 4, content: fields)
            .textFieldStyle(.plain).padding(14)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private var emailField: some View {
        TextField("Электронная пошта", text: $email)
            .focused($field, equals: .email)
            .submitLabel(step == .requestReset ? .done : .next)
            .onSubmit { field = step == .requestReset ? nil : .password }
            .textContentType(step == .login ? .username : .emailAddress)
            .keyboardType(.emailAddress)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .controlSize(.large)
            .id(Field.email)
    }

    private func passwordField(_ title: String, value: Binding<String>, new: Bool, field slot: Field) -> some View {
        let hasNext = slot == .password && (step == .register || step == .reset)
        return PasswordField(title: title, value: value, newPassword: new)
            .focused($field, equals: slot)
            .submitLabel(hasNext ? .next : .done)
            .onSubmit { field = hasNext ? .repeated : nil }
            .controlSize(.large)
            .id(slot)
    }

    private var bottomAction: some View {
        VStack(spacing: 6) {
            if step != .confirm || state.error != nil {
                Button { Task { await submit() } } label: {
                    Text(step == .requestReset ? "Атрымаць код" : step.title).frame(maxWidth: .infinity)
                }
                .primaryActionStyle().controlSize(.large)
            }
            if step == .confirm && acceptedTokens == nil {
                Button("Запытаць новы код") {
                    Task {
                        await state.perform {
                            try await manager.resend(email: email, password: password)
                            await replaceLetter()
                            notice = "Праверце пошту і ўвядзіце код з апошняга ліста."
                        }
                    }
                }.frame(minHeight: 44)
            }
        }
        .frame(maxWidth: 520).padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background {
            if #unavailable(iOS 26) { Rectangle().fill(.bar) }
        }
    }

    private func letter(height: CGFloat) -> some View {
        RegistrationLetter(email: email, openness: open ? 1 : 0, impression: stamped ? 1 : 0,
                           resettingPassword: step == .reset, reduceMotion: reduceMotion) {
            CodeField(code: $code)
                .focused($field, equals: .code)
                .id(Field.code)
                .onSubmit { field = nil }
                .disabled(acceptedTokens != nil)
                .modifier(InputShake(attempt: reduceMotion ? 0 : CGFloat(invalidAttempt)))
                .sensoryFeedback(.error, trigger: invalidAttempt)
                .onChange(of: code) { _, value in
                    guard step == .confirm, value.range(of: #"^[A-Za-z0-9]{6}$"#, options: .regularExpression) != nil else { return }
                    Task { await submit() }
                }
        }
        .id(edition)
        .compositingGroup()
        .rotationEffect(.degrees(reduceMotion ? 0 : max(0, Double(travel)) * (edition.isMultiple(of: 2) ? 6 : -6)))
        .offset(y: reduceMotion ? 0 : max(0, travel) * (height + 40) - min(0, travel) * 24)
        .opacity(1 - abs(Double(travel)))
    }

    private func animate(_ duration: Double, changes: () -> Void) async {
        let seconds = reduceMotion ? 0.10 : duration
        withAnimation(.easeInOut(duration: seconds), changes)
        try? await Task.sleep(for: .seconds(seconds))
    }

    private func showStationery() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        scrollRequest += 1
    }

    private func replaceLetter() async {
        showStationery()
        code = ""
        await animate(0.33) { travel = 1 }
        open = false
        edition += 1
        await animate(0.34) { travel = 0 }
        await animate(0.30) { open = true }
    }

    private func trackButton(_ destination: Step) -> some View {
        GeometryReader { proxy in
            Color.clear.onChange(of: proxy.frame(in: .global), initial: true) { _, frame in
                if !frame.isEmpty { buttonFrames[destination] = frame }
            }
        }.allowsHitTesting(false)
    }

    private func changeStep(to next: Step) {
        if step == .login { origin = buttonFrames[next] }
        returningToLogin = next == .login
        field = nil
        withAnimation(.easeInOut(duration: reduceMotion ? 0.14 : 0.34)) { step = next }
    }

    private func move(to next: Step) {
        if next == .requestReset || next == .login { resetFold = 0 }
        changeStep(to: next)
        signature = 0
        shine = 0
        open = false
        travel = 0
        stamped = false
        acceptedTokens = nil
        password = ""
        repeated = ""
        code = ""
        consent = false
        notice = nil
        state.error = nil
    }

    private func submit() async {
        await state.perform {
            try PasswordRules.email(email)
            switch step {
            case .login:
                guard password.nonblank != nil else { throw Message("Увядзіце пароль.") }
                try await manager.login(email: email, password: password) {
                    showStationery()
                    if !reduceMotion { await animate(0.42) { shine = 1 } }
                }
            case .register:
                try PasswordRules.newPassword(password, confirmation: repeated)
                guard consent else { throw Message("Каб працягнуць, пацвердзіце сваю згоду.") }
                try await manager.register(email: email, password: password, consent: consent)
                showStationery()
                await animate(0.58) { signature = 1 }
                repeated = ""
                changeStep(to: .confirm)
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 140 : 340))
                await animate(0.34) { open = true }
            case .confirm:
                if acceptedTokens == nil {
                    try PasswordRules.code(code)
                    acceptedTokens = try await manager.confirm(email: email, code: code)
                }
                guard let acceptedTokens else { return }
                showStationery()
                await animate(0.22) { stamped = true }
                if !reduceMotion { try? await Task.sleep(for: .milliseconds(480)) }
                await animate(0.28) { travel = -1 }
                do {
                    try await manager.api.identify(acceptedTokens)
                } catch {
                    travel = 0
                    throw error
                }
            case .requestReset:
                try await manager.requestReset(email: email)
                showStationery()
                await animate(0.30) { resetFold = 1 }
                move(to: .reset)
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 140 : 340))
                await animate(0.32) { open = true }
            case .reset:
                try PasswordRules.code(code)
                try PasswordRules.newPassword(password, confirmation: repeated)
                try await manager.reset(email: email, code: code, password: password)
                showStationery()
                await animate(0.22) { stamped = true }
                if !reduceMotion { try? await Task.sleep(for: .milliseconds(350)) }
                await animate(0.28) { travel = -1 }
                move(to: .login)
                notice = "Пароль зменены. Увайдзіце з новым паролем."
            }
        }
        if state.error != nil {
            withAnimation(.linear(duration: reduceMotion ? 0 : 0.30)) { invalidAttempt += 1 }
        }
    }
}

private struct FormOrigin: AnimatableModifier {
    let rect: CGRect
    let viewport: CGRect
    nonisolated var progress: CGFloat
    nonisolated var animatableData: CGFloat { get { progress } set { progress = newValue } }

    func body(content: Content) -> some View {
        let remaining = 1 - progress
        content.scaleEffect(1 - 0.06 * remaining)
            .mask {
                RoundedRectangle(cornerRadius: remaining * 18)
                    .frame(width: viewport.width * progress + rect.width * remaining,
                           height: viewport.height * progress + rect.height * remaining)
            }
            .offset(x: remaining * (rect.midX - viewport.midX), y: remaining * (rect.midY - viewport.midY))
    }
}

private struct CodeField: View {
    @Binding var code: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Код з ліста")
                .font(.subheadline).foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("6 знакаў", text: Binding(get: { code }, set: { value in
                code = String(value.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(6))
            }))
            .textFieldStyle(.plain)
            .textContentType(.oneTimeCode).keyboardType(.asciiCapable)
            .textInputAutocapitalization(.characters).autocorrectionDisabled()
            .font(.body.monospaced()).frame(minHeight: 44)
            .accessibilityLabel("Код з ліста, шэсць знакаў")
            Divider()
        }
    }
}

private struct InputShake: GeometryEffect {
    var attempt: CGFloat
    var animatableData: CGFloat { get { attempt } set { attempt = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 4 * sin(attempt * 6 * .pi), y: 0))
    }
}

#if DEBUG
private struct AuthPreviewTransport: HTTPTransport {
    func response(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}

extension AuthenticationView {
    static var preview: Self {
        Self(manager: AccountManager(api: APIClient(transport: AuthPreviewTransport())))
    }
}

#Preview("Уваход і рэгістрацыя") {
    AuthenticationView.preview
}
#endif
