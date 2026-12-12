import SwiftUI

struct DeckOrigin: Identifiable {
    let id = UUID()
    let frame: CGRect
}

struct DeckButton<Content: View>: View {
    let action: (DeckOrigin) -> Void
    @ViewBuilder let content: () -> Content
    @State private var frame = CGRect.zero

    var body: some View {
        Button { action(DeckOrigin(frame: frame)) } label: { content() }
            .buttonStyle(.plain)
            .background {
                GeometryReader { proxy in
                    Color.clear.onChange(of: proxy.frame(in: .global), initial: true) { _, value in frame = value }
                }
            }
    }
}

// Keep the tab's navigation and scroll state while its content enters.
struct PageArrival: ViewModifier {
    let start: Date?
    let direction: CGFloat
    let reduceMotion: Bool
    let departing: UIView?
    @Environment(\.layoutDirection) private var layoutDirection

    func body(content: Content) -> some View {
        let sign = (layoutDirection == .rightToLeft ? -1.0 : 1.0) * direction
        TimelineView(.animation(paused: start == nil)) { tick in
            let elapsed = start.map { tick.date.timeIntervalSince($0) } ?? 1
            let progress = min(1, max(0, elapsed / (reduceMotion ? 0.14 : 0.34)))
            let remaining = pow(1 - progress, 2)
            content
                .visualEffect { view, geometry in
                    view.offset(x: reduceMotion ? 0 : sign * geometry.size.width * remaining)
                }
                .opacity(reduceMotion ? 1 - remaining : 1)
                .background {
                    if let departing, start != nil {
                        PageSnapshot(snapshot: departing)
                            .visualEffect { view, geometry in
                                view.offset(x: -sign * geometry.size.width * (1 - remaining))
                            }
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .clipped()
        }
    }
}

private struct PageSnapshot: UIViewRepresentable {
    let snapshot: UIView
    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ view: UIView, context: Context) {
        guard snapshot.superview !== view else { return }
        view.subviews.forEach { $0.removeFromSuperview() }
        snapshot.frame = view.bounds
        snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(snapshot)
    }
}

// Animate the native row itself so its word, badge and disclosure stay together.
struct CardArrival: ViewModifier {
    let origin: DeckOrigin?
    let start: Date?
    let index: Int?

    func body(content: Content) -> some View {
        TimelineView(.animation(paused: start == nil || index == nil)) { tick in
            let elapsed = start.map { tick.date.timeIntervalSince($0) } ?? 1
            let delay = Double(index ?? 0) * 0.035
            let progress = min(1, max(0, (elapsed - delay) / 0.62))
            let remaining = index == nil ? 0 : pow(1 - progress, 2)
            let source = origin?.frame ?? .zero
            content.visualEffect { row, proxy in
                let frame = proxy.frame(in: .global)
                let dx = max(0, min(frame.width * 0.3, source.midX - frame.minX))
                let dy = max(-frame.height, min(frame.height, source.midY - frame.midY))
                return row.scaleEffect(1 - 0.18 * remaining, anchor: .leading)
                    .offset(x: dx * remaining, y: dy * remaining)
                    .opacity(1 - remaining)
            }
        }
    }
}
