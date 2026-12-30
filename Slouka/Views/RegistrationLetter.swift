import SwiftUI

// The envelope is folded from the same sheet in every phase. Keeping the input on the
// letter preserves keyboard focus and one-time-code autofill while the flap moves.
struct RegistrationLetter<CodeField: View>: View, Animatable {
    let email: String
    nonisolated var openness: CGFloat
    nonisolated var impression: CGFloat
    let resettingPassword: Bool
    var reduceMotion: Bool
    @ViewBuilder var codeField: () -> CodeField
    @ScaledMetric private var pocket: CGFloat = 100
    @Environment(\.colorScheme) private var scheme
    @Environment(\.self) private var environment

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(openness, impression) }
        set { (openness, impression) = (newValue.first, newValue.second) }
    }

    var body: some View {
        let pocket = self.pocket
        let hiddenFraction = 1 - min(1, max(0, (openness - 0.22) / 0.78))
        VStack(spacing: 10) {
            Text(resettingPassword ? "Скінуць пароль" : "Пацвердзіце адрас пошты")
                .font(.title3.bold())
            Text("Увядзіце код, дасланы на \(email)")
                .font(.subheadline).multilineTextAlignment(.center)
            codeField()
            Text(resettingPassword ? "СКІД ПАРОЛЯ" : "ПОШТА ПАЦВЕРДЖАНА")
                .font(.system(.caption, design: .monospaced, weight: .heavy))
                .padding(5).overlay(RoundedRectangle(cornerRadius: 3).stroke(lineWidth: 2))
                .foregroundStyle(.primary)
                .rotationEffect(.degrees(-8))
                .scaleEffect(reduceMotion ? 1 : 1 + (1 - impression) * 0.48)
                .opacity(Double(impression))
                .accessibilityHidden(impression == 0)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 12).padding(.vertical, 20)
        .frame(maxWidth: .infinity)
        .background(environment.stationery(tint: scheme == .dark ? 0.025 : 0.065), in: RoundedRectangle(cornerRadius: 7))
        .shadow(color: .black.opacity(0.09), radius: 3, y: 1)
        .padding(.horizontal, 12)
        .visualEffect { content, proxy in
            content.offset(y: hiddenFraction * (proxy.size.height + pocket * 0.50))
        }
        .allowsHitTesting(openness > 0.99)
        .accessibilityHidden(openness == 0)
        .padding(.bottom, pocket * 0.8)
        .clipped()
        .background(alignment: .bottom) {
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 10).fill(environment.stationery(tint: scheme == .dark ? 0.10 : 0.52))
                Flap().fill(environment.stationery(tint: scheme == .dark ? 0.16 : 0.40))
                    .frame(height: pocket * 0.65)
                    .rotation3DEffect(.degrees(178 * Double(openness)), axis: (x: 1, y: 0, z: 0), anchor: .top)
            }.frame(height: pocket)
        }
        .overlay(alignment: .bottom) {
            EnvelopeFront(openness: openness, pocket: pocket)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .padding(.vertical, 10)
        .transaction { if reduceMotion { $0.animation = nil } }
        .accessibilityElement(children: .contain)
    }
}

private extension EnvironmentValues {
    func stationery(tint amount: Float) -> Color {
        let base = Color(uiColor: .secondarySystemGroupedBackground).resolve(in: self)
        let tint = Color.accentColor.resolve(in: self)
        return Color(.sRGBLinear, red: Double(base.linearRed + (tint.linearRed - base.linearRed) * amount),
                     green: Double(base.linearGreen + (tint.linearGreen - base.linearGreen) * amount),
                     blue: Double(base.linearBlue + (tint.linearBlue - base.linearBlue) * amount))
    }
}

struct EnvelopeFront: View {
    let openness: CGFloat
    let pocket: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.self) private var environment

    var body: some View {
        ZStack(alignment: .top) {
            EnvelopePocket().fill(LinearGradient(colors: [environment.stationery(tint: scheme == .dark ? 0.26 : 0.35),
                                                           environment.stationery(tint: scheme == .dark ? 0.17 : 0.56)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
            EnvelopePocket().stroke(Color.primary.opacity(0.13), lineWidth: 1)
            Flap().fill(environment.stationery(tint: scheme == .dark ? 0.23 : 0.42))
                .frame(height: pocket * 0.65)
                .rotation3DEffect(.degrees(178 * Double(openness)), axis: (x: 1, y: 0, z: 0), anchor: .top)
                .opacity(openness * 178 < 90 ? 1 : 0)
        }.frame(height: pocket)
    }
}

private struct Flap: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: rect.width, y: 0))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.height))
            path.closeSubpath()
        }
    }
}

private struct EnvelopePocket: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: rect.midX, y: rect.height * 0.58))
            path.addLine(to: CGPoint(x: rect.width, y: 0))
            path.addLine(to: CGPoint(x: rect.width, y: rect.height - 10))
            path.addQuadCurve(to: CGPoint(x: rect.width - 10, y: rect.height), control: CGPoint(x: rect.width, y: rect.height))
            path.addLine(to: CGPoint(x: 10, y: rect.height))
            path.addQuadCurve(to: CGPoint(x: 0, y: rect.height - 10), control: CGPoint(x: 0, y: rect.height))
            path.closeSubpath()
        }
    }
}

struct ClubSignature: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / 128, rect.height / 42)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * scale, y: rect.height - (y + 6) * scale) }
        return Path { path in
            path.move(to: point(4, 2))
            path.addCurve(to: point(26, 17), control1: point(34, 40), control2: point(50, 36))
            path.addCurve(to: point(49, 16), control1: point(4, -1), control2: point(35, -3))
            path.addCurve(to: point(55, 6), control1: point(61, 30), control2: point(67, 19))
            path.addCurve(to: point(73, 14), control1: point(53, 1), control2: point(68, 7))
            path.addCurve(to: point(88, 5), control1: point(84, 27), control2: point(70, -4))
            path.addCurve(to: point(123, 13), control1: point(101, 12), control2: point(108, 16))
        }
    }
}
