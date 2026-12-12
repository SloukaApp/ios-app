import SwiftUI

struct ClubCard<Fields: View>: View {
    let registration: Bool
    let signature: CGFloat
    let shine: CGFloat
    var animateArrival = true
    @ViewBuilder let fields: () -> Fields
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var appeared: Date? = .now

    var body: some View {
        TimelineView(.animation(paused: appeared == nil || reduceMotion)) { tick in
            let elapsed = appeared.map { tick.date.timeIntervalSince($0) } ?? 1
            let remaining = reduceMotion || !animateArrival ? 0 : pow(1 - min(1, max(0, elapsed / 0.48)), 2)
            card.rotation3DEffect(.degrees(registration ? -65 * remaining : 0),
                                  axis: (x: 1, y: 0, z: 0), anchor: .top)
                .offset(x: registration ? 0 : -110 * remaining)
                .opacity(1 - remaining * 0.7)
        }
        .task {
            do {
                try await Task.sleep(for: .milliseconds(480))
                appeared = nil
            } catch {}
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(registration ? "Анкета" : "Клубная картка")
                .font(.subheadline.bold()).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: registration ? .center : .leading)
            fields()
            if registration {
                ClubSignature().trim(from: 0, to: signature)
                    .stroke(.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .frame(width: 102, height: 28)
                    .overlay(alignment: .bottom) { Divider() }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
        .padding(12)
        .opacity(1 - shine)
        .background {
            Color(uiColor: .secondarySystemGroupedBackground)
                .overlay(.black.opacity(colorScheme == .dark ? 0.28 : 0.12))
        }
        .overlay {
            if shine > 0 {
                Label("Клуб Sloŭka", systemImage: "person.crop.circle.fill")
                    .font(.title2.bold()).foregroundStyle(.indigo).opacity(shine)
                    .transition(.opacity)
            }
        }
        .overlay {
            GeometryReader { proxy in
                LinearGradient(colors: [.clear, .indigo.opacity(0.18), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: proxy.size.width * 0.35)
                    .rotationEffect(.degrees(16))
                    .offset(x: (shine * 1.6 - 0.4) * proxy.size.width)
                    .opacity(shine == 0 ? 0 : 1)
            }.allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }
}
