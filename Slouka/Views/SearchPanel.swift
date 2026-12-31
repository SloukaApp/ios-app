import SwiftUI

// The home button owns the tap target. Its bounds stay put while the keyboard moves.
struct SearchOrigin: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

struct SearchPanel<Results: View>: View {
    let search: SearchManager
    @Binding var presented: Bool
    let source: Anchor<CGRect>
    @ViewBuilder let results: () -> Results
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState(resetTransaction: Transaction(animation: .smooth(duration: 0.3)))
    private var drag: CGFloat = 0

    private let headerHeight: CGFloat = 56
    private let fieldHeight: CGFloat = 48

    var body: some View {
        GeometryReader { geometry in
            let origin = geometry[source]
            let width = min(geometry.size.width, 640)
            let height = geometry.size.height + geometry.safeAreaInsets.bottom
            let inset: CGFloat = geometry.safeAreaInsets.top == 0 ? 0 : 10
            let motion: Animation = reduced ? .easeOut(duration: 0.13) : .smooth(duration: 0.38)

            let restingY = origin.midY - headerHeight - fieldHeight / 2
            let panelY = presented ? min(restingY, inset + drag) : restingY

            ZStack(alignment: .top) {
                Color.black.opacity(presented ? 0.32 * max(0, 1 - Double(drag / max(1, height))) : 0)
                    .ignoresSafeArea()
                    .onTapGesture { presented = false }
                    .allowsHitTesting(presented)
                    .accessibilityHidden(true)
                    .animation(motion, value: presented)

                // Keep both layers mounted so a reversal starts from the current position.
                ZStack(alignment: .top) {
                    VStack(spacing: 0) {
                        header
                            .frame(height: headerHeight)
                            .padding(.bottom, fieldHeight + 6)
                            .contentShape(Rectangle())
                            .gesture(pullDown(height: height))
                        results()
                    }
                    .frame(width: width, height: max(0, geometry.size.height - inset), alignment: .top)
                    .padding(.bottom, geometry.safeAreaInsets.bottom)
                    .background(Color(uiColor: .systemGroupedBackground))
                    .mask(alignment: .top) {
                        UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                            .frame(width: presented ? width : origin.width,
                                   height: presented ? height : fieldHeight)
                            .offset(y: presented ? 0 : headerHeight)
                    }
                    .animation(reduced ? motion : (presented ? .easeOut(duration: 0.15) : .easeIn(duration: 0.28))) {
                        $0.opacity(presented ? 1 : 0)
                    }
                    .allowsHitTesting(presented)
                    .disabled(!presented)

                    SearchField(search: search, active: presented)
                        .frame(width: presented ? max(0, width - 32) : origin.width, height: fieldHeight)
                        .padding(.top, headerHeight)
                        .offset(x: presented ? 0 : origin.midX - geometry.size.width / 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .geometryGroup()
                .offset(y: panelY)
                .animation(reduced ? nil : motion, value: presented)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
        }
        .onChange(of: presented) { if presented { search.resume() } }
        .accessibilityHidden(!presented)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { presented = false }
    }

    private var header: some View {
        VStack(spacing: 0) {
            Capsule().fill(.tertiary).frame(width: 36, height: 5).padding(.top, 6)
            ZStack(alignment: .trailing) {
                Text("Слоўнік").font(.headline).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity)
                Button("Гатова") { presented = false }
                    .frame(minHeight: 44)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
        }
    }

    private func pullDown(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($drag) { value, offset, _ in
                offset = max(0, value.translation.height)
            }
            .onEnded { value in
                let distance = value.translation.height
                if distance > height * 0.25 || (distance > 30 && value.predictedEndTranslation.height > height * 0.45) {
                    presented = false
                }
            }
    }
}

private struct SearchField: View {
    @Bindable var search: SearchManager
    let active: Bool
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var editing: Bool { active || focused }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("", text: editing ? $search.input : .constant(""))
                .accessibilityLabel("Пошук слоў")
                .background(alignment: .leading) {
                    if !editing || search.input.isEmpty {
                        Text("Пошук слоў").foregroundStyle(.secondary).lineLimit(1)
                            .accessibilityHidden(true)
                    }
                }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($focused).submitLabel(.search)
                .onSubmit { search.submit() }
            if active && !search.input.isEmpty {
                Button { search.input = ""; focused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width: 36, height: 44)
                }.accessibilityLabel("Ачысціць пошук")
            }
        }
        .padding(.horizontal, 18).frame(minHeight: 48)
        .arcGlass(radius: 24)
        .allowsHitTesting(editing)
        .task(id: active) {
            // Don't bounce the keyboard if the user immediately reverses a dismissal.
            if !active && focused && !reduced {
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            }
            focused = active
        }
    }
}
