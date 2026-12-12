import SwiftUI

struct PasswordTicket<Fields: View>: View {
    var torn = false
    @ViewBuilder var fields: () -> Fields
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Label(torn ? "Password changed" : "Change password", systemImage: torn ? "checkmark.seal.fill" : "key.fill")
                    .font(.headline)
                fields()
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.12))
            GeometryReader { geometry in
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 0.5))
                    path.addLine(to: CGPoint(x: geometry.size.width, y: 0.5))
                }
                .stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
                .foregroundStyle(.secondary)
            }
            .frame(height: 1)
            .accessibilityHidden(true)
            Text("Slouka Club").font(.system(.callout, design: .serif))
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.09))
                .rotationEffect(.degrees(torn && !reduceMotion ? 7 : 0), anchor: .topTrailing)
                .offset(y: torn && !reduceMotion ? 45 : 0)
                .opacity(torn ? 0 : 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct PasswordReceipt: View {
    let finish: () -> Void
    @State private var torn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 12) {
            PasswordTicket(torn: torn) { EmptyView() }
            Button("Log in", action: finish)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .task {
            withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .smooth(duration: 0.45)) { torn = true }
            do {
                try await Task.sleep(for: .milliseconds(reduceMotion ? 350 : 1150))
                finish()
            } catch {}
        }
    }
}
