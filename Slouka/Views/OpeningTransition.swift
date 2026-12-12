import SwiftUI

// Each presenting screen owns its sources. Repeated row IDs in another tab or
// in a presented dictionary therefore cannot become the origin of this screen.
@MainActor
struct OpeningTransition: DynamicProperty {
    @Namespace var namespace
    @State private var sources = OpeningSources()
    var match: OpeningMatch { OpeningMatch(namespace: namespace, sources: sources) }
}

struct OpeningMatch {
    let namespace: Namespace.ID
    let sources: OpeningSources
}

@MainActor
final class OpeningSources {
    private let views = NSMapTable<NSString, UIView>.strongToWeakObjects()

    func register(_ view: UIView, id: String) {
        views.setObject(view, forKey: id as NSString)
    }

    func frame(for id: String, in window: UIWindow) -> CGRect? {
        guard let source = views.object(forKey: id as NSString), let sourceWindow = source.window,
              sourceWindow.windowScene === window.windowScene else { return nil }
        let rect = window.convert(source.convert(source.bounds, to: sourceWindow), from: sourceWindow)
        return !rect.isEmpty && rect.intersects(window.bounds) ? rect : nil
    }

    func snapshot(for id: String) -> UIView? {
        guard let window = views.object(forKey: id as NSString)?.window,
              let rect = frame(for: id, in: window) else { return nil }
        return window.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero)
    }
}

private struct OpeningMarker: UIViewRepresentable {
    let id: String
    let sources: OpeningSources
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { sources.register(view, id: id) }
}

extension View {
    func openingMarker(_ id: String, in transition: OpeningMatch) -> some View {
        background { OpeningMarker(id: id, sources: transition.sources).allowsHitTesting(false) }
    }

    @ViewBuilder func opensScreen(_ id: String, in transition: OpeningMatch) -> some View {
        if #available(iOS 18, *) {
            matchedTransitionSource(id: id, in: transition.namespace)
        } else {
            openingMarker(id, in: transition)
        }
    }

    func openedFrom(_ id: String, in transition: OpeningMatch) -> some View {
        modifier(OpeningDestination(id: id, namespace: transition.namespace, sources: transition.sources))
    }
}

private struct OpeningDestination: ViewModifier {
    let id: String
    let namespace: Namespace.ID
    let sources: OpeningSources
    @Environment(\.accessibilityReduceMotion) private var reduced

    @ViewBuilder func body(content: Content) -> some View {
        if reduced {
            content
        } else if #available(iOS 18, *) {
            content.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            content.background {
                LegacyOpening(id: id, sources: sources).allowsHitTesting(false)
            }
        }
    }
}

// On iOS 17 the presentation controller still owns its sheet detents, keyboard
// avoidance and dismissal. Animate a snapshot of its laid-out destination in
// window coordinates so even a toolbar button outside the sheet can be its origin.
private struct LegacyOpening: UIViewRepresentable {
    let id: String
    let sources: OpeningSources

    func makeUIView(context: Context) -> Marker {
        let view = Marker()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: Marker, context: Context) {
        view.sourceFrame = { sources.frame(for: id, in: $0) }
        view.setNeedsLayout()
    }

    final class Marker: UIView {
        var sourceFrame: ((UIWindow) -> CGRect?)?
        private var scheduled = false
        private var animator: UIViewPropertyAnimator?

        override func layoutSubviews() {
            super.layoutSubviews()
            guard !scheduled, window != nil, bounds.width > 0, bounds.height > 0 else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in self?.open() }
        }

        private func open() {
            guard let window, let source = sourceFrame?(window), !UIAccessibility.isReduceMotionEnabled else { return }
            var responder: UIResponder? = next
            while responder != nil && !(responder is UIViewController) { responder = responder?.next }
            guard let owner = responder as? UIViewController else { return }
            let destination = owner.transitionCoordinator?.viewController(forKey: .to) ?? owner
            guard let view = destination.viewIfLoaded, view.window === window, isDescendant(of: view),
                  let snapshot = view.snapshotView(afterScreenUpdates: true) else { return }
            let target = view.convert(view.bounds, to: window)
            guard !target.isEmpty else { return }
            snapshot.frame = target
            snapshot.isUserInteractionEnabled = false
            snapshot.accessibilityElementsHidden = true
            snapshot.layer.cornerRadius = 12
            snapshot.layer.masksToBounds = true
            snapshot.transform = CGAffineTransform(scaleX: source.width / target.width, y: source.height / target.height)
            snapshot.center = CGPoint(x: source.midX, y: source.midY)
            window.addSubview(snapshot)
            let alpha = view.alpha
            view.alpha = 0
            let move = UIViewPropertyAnimator(duration: 0.36, dampingRatio: 0.9) {
                snapshot.transform = .identity
                snapshot.center = CGPoint(x: target.midX, y: target.midY)
            }
            move.addCompletion { [weak self, weak view] _ in
                view?.alpha = alpha
                snapshot.removeFromSuperview()
                self?.animator = nil
            }
            animator = move
            move.startAnimation()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil, let animator, animator.state == .active {
                animator.stopAnimation(false)
                animator.finishAnimation(at: .current)
            }
        }
    }
}

private enum DialogFlag: Int, Identifiable {
    case shown
    var id: Self { self }
}

extension View {
    func adaptiveSheet<Item: Identifiable, Screen: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
                                                         @ViewBuilder content: @escaping (Item) -> Screen) -> some View {
        modifier(AdaptiveDialog(item: item, onDismiss: onDismiss, screen: content))
    }

    func adaptiveSheet<Screen: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                                     @ViewBuilder content: @escaping () -> Screen) -> some View {
        adaptiveSheet(item: Binding<DialogFlag?>(get: { isPresented.wrappedValue ? .shown : nil },
                                                 set: { isPresented.wrappedValue = $0 != nil }),
                      onDismiss: onDismiss) { _ in content() }
    }
}

private struct AdaptiveDialog<Item: Identifiable, Screen: View>: ViewModifier {
    @Binding var item: Item?
    var onDismiss: (() -> Void)?
    @ViewBuilder var screen: (Item) -> Screen
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass
    @State private var compact: Item?
    @State private var regular: Item?

    func body(content: Content) -> some View {
        content
            .overlay {
                Color.black.opacity(item == nil ? 0 : 0.18)
                    .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            }
            .fullScreenCover(item: $compact, onDismiss: finish) { item in
                screen(item)
            }
            .sheet(item: $regular, onDismiss: finish) { item in
                screen(item).presentationBackgroundInteraction(.disabled)
            }
            .onChange(of: item?.id, initial: true) { _, _ in
                if item == nil { compact = nil; regular = nil }
                else if regular != nil || (compact == nil && widthClass == .regular && heightClass != .compact) { regular = item }
                else { compact = item }
            }
    }

    private func finish() {
        item = nil
        onDismiss?()
    }
}
