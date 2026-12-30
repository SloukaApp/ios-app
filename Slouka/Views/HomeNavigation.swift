import SwiftUI

enum ArcTheme {
    private static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static let violet = adaptive(0x4C445A, 0xB4ACC2)
    static let plum = adaptive(0x5A4459, 0xC2ACC1)
    static let rose = adaptive(0x5A444B, 0xC2ACB3)
    static let paper = adaptive(0xF8F7F9, 0x171519)
    static let surface = adaptive(0xFFFFFF, 0x242126)
    static let ink = adaptive(0xFFFFFF, 0x211B26)
    static let gradient = LinearGradient(colors: [violet, plum, rose],
                                         startPoint: UnitPoint(x: 0.23, y: 0.90),
                                         endPoint: UnitPoint(x: 0.74, y: 0.20))
}

extension View {
    func arcGlass(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .background(ArcTheme.gradient.opacity(0.055), in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.32), lineWidth: 0.7).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.07), radius: 10, y: 4)
    }

    func dashboardCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return self.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .background(ArcTheme.surface, in: shape)
            .overlay(shape.strokeBorder(ArcTheme.plum.opacity(0.08)))
            .shadow(color: .black.opacity(0.035), radius: 8, y: 3)
    }
}

enum HomeTab: Int, CaseIterable {
    case home, decks, cards

    var title: String {
        switch self {
        case .home: "Галоўная"
        case .decks: "Мае калоды"
        case .cards: "Карткі"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .decks: "rectangle.stack"
        case .cards: "rectangle.on.rectangle"
        }
    }
}

struct HomeButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed && !reduced ? 0.96 : 1)
            .animation(.easeOut(duration: configuration.isPressed ? 0.08 : 0.16), value: configuration.isPressed)
    }
}

struct HomeNavigation: View {
    let tab: HomeTab
    let search: () -> Void
    let select: (HomeTab) -> Void
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var indicator

    var body: some View {
        let layout = height == .compact ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 10))
        layout {
            Button(action: search) {
                Color.clear.frame(height: 48).contentShape(Capsule())
                    .anchorPreference(key: SearchOrigin.self, value: .bounds) { $0 }
            }
            .accessibilityLabel("Пошук слоў")
            HStack(spacing: 2) {
                ForEach(HomeTab.allCases, id: \.self) { item in
                    let active = item == tab
                    Button { select(item) } label: {
                        VStack(spacing: 3) {
                            Image(systemName: item.symbol)
                                .symbolVariant(active ? .fill : .none)
                                .font(.title3)
                            Text(item.title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                        }
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(active ? AnyShapeStyle(ArcTheme.gradient) : AnyShapeStyle(.secondary))
                        .background {
                            if active {
                                Capsule().fill(ArcTheme.gradient.opacity(0.12))
                                    .matchedGeometryEffect(id: "tab", in: indicator)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            .padding(5).arcGlass(radius: 30)
            .animation(reduced ? nil : .smooth(duration: 0.26), value: tab)
        }
        .buttonStyle(HomeButtonStyle())
        .frame(maxWidth: height == .compact ? 900 : 540)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
}

struct CreateButton: View {
    let title: String
    let opening: OpeningMatch
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus").font(.title2.weight(.medium))
                .foregroundStyle(ArcTheme.ink).frame(width: 52, height: 52)
                .background(ArcTheme.gradient, in: Circle())
        }
        .accessibilityLabel(title)
        .opensScreen("new", in: opening)
        .shadow(color: .black.opacity(0.14), radius: 7, y: 4)
        .padding(.trailing, 20).padding(.bottom, 8)
    }
}
